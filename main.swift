import Cocoa

let testing = CommandLine.arguments.contains("--test")
let isPicker = CommandLine.arguments.contains("--picker")
let app = NSApplication.shared
let launcher = Launcher()
let fromMenu = CommandLine.arguments.contains("--menu")
let settings: Settings? = CommandLine.arguments.contains("--settings") ? Settings() : nil
let controller = Controller()

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private var panel: Picker?
  private var target: NSRunningApplication?
  private var history: History?
  private var results = Results()
  private var clips: [Clip] { results.clips }
  private lazy var preview = Preview()
  private var previewTimer: Timer?
  private var previewToken = 0
  private var observer: AXObserver?
  private var createdWindow: AXUIElement?
  private let imageQueue = DispatchQueue(label: "RayPick.images", qos: .userInitiated)
  private let reader = DispatchQueue(label: "RayPick.results", qos: .userInitiated)
  private var generation = 0
  private var pageGoal: Int?
  private var seekingRecent = false
  private var picking = false
  private var closing = false
  private var pending: Timer?
  private var deadline = Date()
  private var pointer = NSPoint.zero
  private var cancellation: DispatchSourceRead?
  private var nextSnapshot: Snapshot?
  private var waitingToOpen = false
  private var opening = false
  private var deferredDismiss: MenuChoice?

  func applicationDidFinishLaunching(_ notification: Notification) {
    pointer = NSEvent.mouseLocation
    if testing {
      testPicker()
      return
    }
    if CommandLine.arguments.count == 4,
      let x = Double(CommandLine.arguments[2]), let y = Double(CommandLine.arguments[3])
    {
      pointer = NSPoint(x: x, y: y)
    }
    target = NSWorkspace.shared.frontmostApplication
    let snapshot = Snapshot.read()
    let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
    source.setEventHandler { [weak self] in
      guard let self else { return }
      if self.waitingToOpen,
        let input = try? PropertyListDecoder().decode(
          OpeningInput.self, from: FileHandle.standardInput.availableData)
      {
        self.panel?.continueOpening(input)
        self.later(0.085, self.openHistory)
      } else {
        self.finish()
      }
    }
    source.resume()
    cancellation = source
    guard AXIsProcessTrusted(), target != nil,
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.raycast.macos") != nil
    else {
      fail()
      return
    }
    if Snapshot.inputSize != nil {
      var state = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
      if poll(&state, 1, 0) > 0 && state.revents & Int16(POLLHUP) != 0 {
        finish()
        return
      }
    }
    waitingToOpen = true
    present(snapshot: snapshot)
    panel?.displayIfNeeded()
    CATransaction.flush()
    // Wait for the launcher's selection and search text before opening
    // Raycast. An early dismissal closes the pipe and cancels the deep link.
    if OpeningInput.expected {
      do { try FileHandle.standardOutput.write(contentsOf: OpeningInput.ready) } catch { finish() }
    } else {
      later(0.085, openHistory)
    }
  }
  private func openHistory() {
    guard waitingToOpen, !closing else { return }
    waitingToOpen = false
    opening = true
    deadline = Date().addingTimeInterval(3)
    observeRaycast()
    NSWorkspace.shared.open(
      URL(string: "raycast://extensions/raycast/clipboard-history/clipboard-history")!)
    later(0.004, waitForHistory)
  }
  func later(_ seconds: Double, _ block: @escaping () -> Void) {
    pending?.invalidate()
    pending = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in block() }
  }
  func observeRaycast() {
    guard
      let ray = NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos")
        .first
    else { return }
    let pid = ray.processIdentifier
    let callback: AXObserverCallback = { _, window, _, _ in
      if controller.target != nil && controller.history == nil {
        controller.createdWindow = window
        controller.waitForHistory()
      }
    }
    guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
    AXObserverAddNotification(
      observer, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString, nil)
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
  }
  func stopObserving() {
    if let observer {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    observer = nil
    createdWindow = nil
  }
  func waitForHistory() {
    guard !closing, opening, history == nil else { return }
    if let ready = History(window: createdWindow) {
      stopObserving()
      history = ready
      if let choice = deferredDismiss {
        opening = false
        finish(choice)
        return
      }
      panel?.focusSearch()
      later(0.045) {
        self.opening = false
        self.panel?.focusSearch()
        let query = self.panel?.query ?? ""
        if query.isEmpty, ready.field.get("AXValue") == "" {
          // The unfiltered list is often already populated. Avoid a second
          // round trip through Raycast's search debounce on every open.
          self.render(reset: true, retryEmpty: true)
        } else {
          self.search(query)
        }
      }
    } else if Date() < deadline {
      later(0.004, waitForHistory)
    } else {
      opening = false
      if let choice = deferredDismiss { finish(choice) } else { fail() }
    }
  }
  func present(unavailable: Bool = false, snapshot: Snapshot? = nil) {
    guard !closing else { return }
    let picker = Picker(at: pointer, menu: fromMenu, requested: testing ? 10 : Preferences.rows)
    // Hovering a sample row would restart the timer in the preview test.
    if testing { picker.ignoresMouseEvents = true }
    picker.onMenu = { [weak self] choice in self?.finish(choice) }
    panel = picker
    picker.delegate = self
    picker.onDismiss = { [weak self] in self?.finish() }
    picker.onPick = { [weak self] index in self?.pick(index) }
    picker.onSearch = { [weak self] query in self?.search(query) }
    picker.onFocus = { [weak self] index, offset in self?.focusClip(index, offset: offset) }
    picker.onPage = { [weak self] direction in self?.page(direction) }
    if let snapshot {
      picker.showSnapshot(snapshot)
      for (index, item) in snapshot.items.enumerated() {
        guard let file = item.image, ClipImage.localFile(file) == file else { continue }
        imageQueue.async {
          guard let image = ClipImage.decode(file, pixels: 64) else { return }
          DispatchQueue.main.async {
            if picker.isRefreshingSnapshot { picker.setImage(image, for: file, at: index) }
          }
        }
      }
    }
    picker.present()
    if unavailable {
      picker.unavailable(needsPermission: !AXIsProcessTrusted())
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    guard !picking, !testing, !closing else { return }
    // Raycast can briefly take key focus even after AXHidden succeeds.
    if !waitingToOpen,
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.raycast.macos",
      opening || panel?.isRefreshingSnapshot == true
    {
      if !opening { panel?.focusSearch() }
    } else if !opening {
      finish()
    }
  }
  func finish(_ choice: MenuChoice = .dismiss) {
    guard !closing else { return }
    // If dismissal wins the race with the deep link, still hide and
    // restore the pending Raycast window before exiting.
    if opening && history == nil {
      deferredDismiss = choice
      panel?.dismiss()
      cancellation?.cancel()
      return
    }
    closing = true
    cancellation?.cancel()
    if Snapshot.inputSize != nil, let data = nextSnapshot?.encoded() {
      try? FileHandle.standardOutput.write(contentsOf: data)
    }
    stopObserving()
    cancelPreview()
    pending?.invalidate()
    panel?.dismiss()
    history?.restore()
    history = nil
    if choice != .dismiss { exit(choice.rawValue) }
    app.terminate(nil)
  }
  func fail() {
    if fromMenu && !picking {
      stopObserving()
      pending?.invalidate()
      if panel == nil {
        present(unavailable: true)
        if OpeningInput.expected {
          try? FileHandle.standardOutput.write(contentsOf: OpeningInput.ready)
        }
      } else {
        panel?.unavailable(needsPermission: !AXIsProcessTrusted())
      }
    } else {
      NSSound.beep()
      finish()
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    history?.restore()
  }
  func search(_ query: String) {
    guard !waitingToOpen && !opening else { return }  // Read the latest field value once Raycast is ready.
    cancelPreview()
    pageGoal = nil
    seekingRecent = false
    results.reset([])
    generation += 1
    later(query.isEmpty ? 0.001 : 0.055) {
      guard self.history?.field.setText(query) == true else {
        self.fail()
        return
      }
      self.later(0.17) { self.render(reset: true) }
    }
  }
  func page(_ direction: Int) {
    guard !picking, !clips.isEmpty else { return }
    pageGoal = clips.count
    let moved = results.scroll(toward: clips.count)
    later(moved ? 0.14 : 0.01) { self.render(reset: false) }
  }
  func render(reset: Bool, retryEmpty: Bool = false) {
    guard let history else { return }
    let ticket = generation
    reader.async {
      let rows = history.rows()
      DispatchQueue.main.async {
        guard !self.picking, !self.closing, self.generation == ticket else { return }
        guard let rows else {
          self.fail()
          return
        }
        if retryEmpty && rows.isEmpty {
          self.later(0.15) { self.render(reset: true) }
        } else {
          self.apply(rows, reset: reset)
        }
      }
    }
  }
  func apply(_ rows: [Clip], reset: Bool) {
    let count = clips.count
    let lastEnd = results.live.upperBound
    if reset {
      cancelPreview()
      results.reset(rows)
    } else if !results.merge(rows) {
      if seekingRecent {
        showResults(reset: true)
      } else {
        panel?.endPage()
      }
      return
    }
    if !reset, let goal = pageGoal, results.live.upperBound <= goal,
      results.live.upperBound > lastEnd
    {
      // Scrolling back to preview a previous row may have moved the source.
      page(1)
      return
    }
    // Raycast may use the whole first page for pins. Keep looking for
    // the newest recent until we find it or the source stops advancing.
    if reset || seekingRecent, !clips.isEmpty, results.pinnedCount == clips.count,
      reset || clips.count > count
    {
      seekingRecent = true
      page(1)
      return
    }
    let initial = reset || seekingRecent
    showResults(reset: initial)
    if !initial && clips.count > count { panel?.fillIfNeeded() }
  }
  private func showResults(reset: Bool) {
    pageGoal = nil
    seekingRecent = false
    generation += 1
    if panel?.query.isEmpty == true && (reset || (nextSnapshot?.items.count ?? 0) < 10) {
      nextSnapshot = Snapshot(clips)
    }
    panel?.setRows(clips, reset: reset)
    let current = generation
    for index in reset ? clips.indices : results.live {
      guard let file = clips[index].image else { continue }
      imageQueue.async {
        guard let image = ClipImage.decode(file, pixels: 64) else { return }
        DispatchQueue.main.async {
          guard self.generation == current else { return }
          self.panel?.setImage(image, for: file, at: index)
        }
      }
    }
  }
  // A row may have left the underlying WebKit list while the user was
  // browsing cached results. Bring it back before previewing or pasting.
  func resolve(_ index: Int, token: Int, remaining: Int, then: @escaping (Clip?) -> Void) {
    guard previewToken == token, !closing, clips.indices.contains(index) else { return }
    let clip = clips[index]
    if clip.row.clipLabel == clip.label {
      then(clip)
      return
    }
    guard remaining > 0, let history else {
      then(nil)
      return
    }
    let scrolled = results.scroll(toward: index)
    reader.asyncAfter(deadline: .now() + (scrolled ? 0.12 : 0.01)) {
      let page = history.rows()
      DispatchQueue.main.async {
        guard self.previewToken == token, !self.closing else { return }
        guard let page, self.results.merge(page) else {
          then(nil)
          return
        }
        self.resolve(index, token: token, remaining: remaining - 1, then: then)
      }
    }
  }
  func cancelPreview() {
    previewTimer?.invalidate()
    previewTimer = nil
    previewToken += 1
    preview.hide()
  }
  func focusClip(_ index: Int, offset: CGFloat) {
    guard clips.indices.contains(index), let panel else { return }
    cancelPreview()
    let token = previewToken
    let clip = clips[index]
    previewTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in
      guard self.previewToken == token, !self.picking, self.panel === panel, panel.selected == index
      else { return }
      if let file = clip.image {
        self.imageQueue.async {
          let image = ClipImage.decode(file, pixels: 1024)
          DispatchQueue.main.async {
            guard self.previewToken == token else { return }
            if let image {
              self.preview.show(image: image, beside: panel, offset: offset)
            } else {
              self.preview.show(text: clip.label, beside: panel, offset: offset)
            }
          }
        }
        return
      }
      if testing {
        self.preview.show(text: clip.label, beside: panel, offset: offset)
        return
      }
      self.resolve(
        index, token: token, remaining: 2 + abs(self.results.live.lowerBound - index) / 10
      ) { selected in
        guard let selected, selected.row.press() else { return }
        self.readDetail(selected, token: token, offset: offset, attempt: 0)
      }
    }
  }
  func readDetail(_ clip: Clip, token: Int, offset: CGFloat, attempt: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) {
      guard self.previewToken == token, let panel = self.panel else { return }
      let full = self.history?.fullText()
      let head =
        full?.prefix(512).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") ?? ""
      let prefix = clip.label.prefix(12)
      if !head.hasPrefix(prefix) && attempt < 2 {
        self.readDetail(clip, token: token, offset: offset, attempt: attempt + 1)
        return
      }
      let text = head.hasPrefix(prefix) ? (full ?? clip.label) : clip.label
      self.preview.show(text: text, beside: panel, offset: offset)
    }
  }
  func pick(_ index: Int) {
    guard !picking, clips.indices.contains(index) else { return }
    cancelPreview()
    pending?.invalidate()
    picking = true
    panel?.orderOut(nil)
    resolve(index, token: previewToken, remaining: 2 + abs(results.live.lowerBound - index) / 10) {
      [self] clip in
      guard let clip, clip.row.press() else {
        fail()
        return
      }
      paste(clip)
    }
  }
  private func paste(_ clip: Clip) {
    later(0.1) {
      guard let dest = self.target, !dest.isTerminated,
        NSWorkspace.shared.frontmostApplication?.processIdentifier == dest.processIdentifier,
        clip.row.clipLabel == clip.label, self.history?.paste() == true
      else {
        self.fail()
        return
      }
      self.later(0.2) { self.finish() }
    }
  }
  func testPicker() {
    present()
    pending?.invalidate()
    let sampleGlass = glass(NSSize(width: 100, height: 100), opacity: 0.42)
    let expectedAlpha: CGFloat =
      NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.42
    precondition(abs(sampleGlass.subviews[0].alphaValue - expectedAlpha) < 0.001)
    let dummy = AXUIElementCreateApplication(getpid())
    let sample = (1...55).map { Clip(row: dummy, label: "Sample item \($0)", image: nil) }
    var pinned = sample
    for index in 0..<28 { pinned[index].isPinned = true }
    pinned[28].isPinned = false
    testSnapshot(pinned)
    results.reset(Array(pinned.prefix(24)))
    var next = Array(sample[12...])
    next[28 - 12].isPinned = false
    precondition(results.merge(next) && results.pinnedCount == 28)
    let menu = Picker(at: pointer, menu: true, requested: 10)
    var requests = 0
    menu.onPage = { _ in requests += 1 }
    menu.setRows(clips, reset: true)
    precondition(!menu.expanded && menu.selected == 28 && menu.visibleRows == 10)
    menu.moveUp()
    precondition(menu.expanded && menu.selected == 27)
    for _ in 0..<30 { menu.moveUp() }
    precondition(menu.selected == 0)
    menu.select(28)
    menu.togglePins()
    precondition(!menu.expanded && menu.selected == 28)
    menu.select(34)
    precondition(requests == 0)
    menu.select(35)
    precondition(requests == 1)
    menu.setRows(clips, reset: false)
    precondition(menu.selected == 35 && !menu.expanded)
    menu.togglePins()
    precondition(menu.expanded && menu.selected == 0)
    menu.setRows(Array(pinned.prefix(3)), reset: true)
    precondition(menu.expanded && menu.selected == 0)
    menu.setRows([], reset: true)
    precondition(!menu.expanded && menu.selected == -1)
    menu.setRows(sample, reset: true)
    menu.moveUp()
    precondition(!menu.expanded && menu.selected == 0)
    results.reset(Array(sample.prefix(24)))
    precondition(results.merge(Array(sample[12..<45])))
    precondition(results.merge(Array(sample[18...])))
    precondition(results.merge(Array(sample.prefix(30))))
    precondition(clips.map(\.label) == sample.map(\.label))
    let picker = panel!
    var pages = [Int]()
    picker.onPage = { pages.append($0) }
    picker.setRows(clips, reset: true)
    precondition(picker.visibleRows == 10 && picker.selected == 0)
    picker.select(6)
    precondition(pages.isEmpty)
    picker.select(7)
    precondition(pages == [1])
    precondition(Picker.capacity(requested: 30, height: 1100, menu: true) == 30)
    precondition(Picker.capacity(requested: 80, height: 1100, menu: false) == 38)
    precondition(Picker.capacity(requested: 20, height: 800, menu: false) == 20)
    picker.select(12)
    precondition(picker.selected == 12)
    pending?.invalidate()
    later(0.45) {
      picker.select(11)
      self.later(0.7) {
        precondition(!self.preview.window.isVisible)
        self.later(0.5) {
          precondition(self.preview.window.isVisible)
          picker.select(13)
          precondition(!self.preview.window.isVisible)
          self.preview.show(
            text: String(repeating: "Long sample\n", count: 100), beside: picker, offset: 70)
          let scroll = self.preview.window.contentView!.subviews.compactMap { $0 as? NSScrollView }
            .first!
          precondition(scroll.documentView!.frame.height > scroll.bounds.height)
          precondition(!self.preview.window.canBecomeKey)
          print(
            "Passed snapshot refresh, pinned sections, pagination, sizing, row-eight prefetch, keyboard selection and preview checks"
          )
          self.finish()
        }
      }
    }
  }

  private func testSnapshot(_ pinned: [Clip]) {
    let saved = Snapshot(pinned)
    precondition(saved.items.count == 10 && saved.pinCount == 28)
    let data = saved.encoded()!
    precondition((try? PropertyListDecoder().decode(Snapshot.self, from: data)) == saved)
    let menu = Picker(at: pointer, menu: true, requested: 10)
    var chosen: Int?
    menu.onPick = { chosen = $0 }
    menu.showSnapshot(saved)
    precondition(menu.isRefreshingSnapshot && menu.selected == 0)
    menu.continueOpening(OpeningInput(selected: 3, choose: true))
    precondition(chosen == nil)
    var updated = pinned
    updated.insert(Clip(row: pinned[0].row, label: "New recent item", image: nil), at: 28)
    menu.setRows(updated, reset: true)
    precondition(!menu.isRefreshingSnapshot && menu.selected == 32 && chosen == 32)
    chosen = nil
    menu.showSnapshot(saved)
    menu.setRows(updated, reset: true)
    precondition(menu.selected == 28)
    menu.showSnapshot(saved)
    menu.continueOpening(OpeningInput(revealPins: true))
    menu.setRows(updated, reset: true)
    precondition(menu.expanded && menu.selected == 27)
    precondition(saved.items[0].uniqueMatch(in: [pinned[28], pinned[28]]) == nil)
    precondition(saved.items[0].uniqueMatch(in: [pinned[29]]) == nil)
    let long = String(repeating: "abc", count: 3000)
    let a = Clip(row: pinned[0].row, label: long + "a", image: nil)
    let b = Clip(row: pinned[0].row, label: long + "b", image: nil)
    let compact = Snapshot(Array(repeating: a, count: 10))
    precondition(compact.encoded() != nil && compact.items[0].uniqueMatch(in: [b, a]) == 1)
  }
}
app.setActivationPolicy(.accessory)
if let settings {
  app.delegate = settings
} else if testing || isPicker || fromMenu {
  app.delegate = controller
} else {
  app.delegate = launcher
}
app.run()
