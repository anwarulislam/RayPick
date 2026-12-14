import Carbon
import Cocoa

// Draw the first frame here, then let a short-lived process own the full
// picker, live Accessibility session and decoded clipboard images.
final class Launcher: NSObject, NSApplicationDelegate {
  private var item: NSStatusItem!
  private var shortcut: EventHotKeyRef?
  private var session: Process?
  private var cancelPipe: Pipe?
  private var snapshot = Data()
  private var opening: OpeningPanel?
  private var earlyChoice: MenuChoice?
  private var ready: DispatchSourceRead?
  private var permissionTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = MenuBarIcon.image
    item.button?.target = self
    item.button?.action = #selector(menu)
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        launcher.toggle()
        return noErr
      }, 1, &spec, nil, nil)
    update()
    if !AXIsProcessTrusted() { requestAccess() }
  }
  private func update() {
    let trusted = AXIsProcessTrusted()
    if !trusted { snapshot.removeAll() }
    if trusted && shortcut == nil {
      shortcut = Shortcut.current.register()
    }
    let state = !trusted ? "permission" : shortcut == nil ? "conflict" : "ready"
    if UserDefaults.standard.string(forKey: "setupStatus") != state {
      UserDefaults.standard.set(state, forKey: "setupStatus")
    }
    item.isVisible = Preferences.showInMenuBar || state != "ready"
    if state == "ready" {
      permissionTimer?.invalidate()
      permissionTimer = nil
    } else if permissionTimer == nil {
      permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
        self?.update()
      }
    }
  }
  private func requestAccess() {
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
  }
  @objc func toggle() {
    if session?.isRunning == true {
      cancel()
      return
    }
    guard AXIsProcessTrusted() else {
      update()
      requestAccess()
      return
    }
    showPicker(at: NSEvent.mouseLocation, menu: false, trusted: true)
  }
  @objc private func menu() {
    if let session, session.isRunning && session.arguments?.first == "--settings" {
      NSRunningApplication(processIdentifier: session.processIdentifier)?.activate(options: [])
      return
    }
    if session?.isRunning == true {
      cancel()
      return
    }
    guard let button = item.button, let window = button.window else { return }
    let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
    showPicker(
      at: NSPoint(x: frame.minX, y: frame.minY - 4), menu: true, trusted: AXIsProcessTrusted())
  }

  private func cancel(_ choice: MenuChoice = .dismiss) {
    if opening != nil {
      earlyChoice = choice
      opening?.dismiss()
      opening = nil
    }
    cancelPipe?.fileHandleForWriting.closeFile()
  }

  private func showPicker(at point: NSPoint, menu: Bool, trusted: Bool) {
    let anchor = NSPoint(x: point.x.rounded(), y: point.y.rounded())
    if trusted {
      let saved =
        snapshot.isEmpty ? nil : try? PropertyListDecoder().decode(Snapshot.self, from: snapshot)
      let panel = OpeningPanel(at: anchor, menu: menu, snapshot: saved)
      panel.onClose = { [weak self] choice in self?.cancel(choice) }
      opening = panel
      panel.show()
    } else {
      snapshot.removeAll()
    }
    run([menu ? "--menu" : "--picker", String(Double(anchor.x)), String(Double(anchor.y))])
  }
  private func watchReady(_ pipe: Pipe, child: Process) {
    let handle = pipe.fileHandleForReading
    let source = DispatchSource.makeReadSource(fileDescriptor: handle.fileDescriptor, queue: .main)
    source.setEventHandler { [weak self, weak child] in
      guard let self, let child, self.session === child else { return }
      self.ready?.cancel()
      self.ready = nil
      if handle.readData(ofLength: 1) == OpeningInput.ready, child.isRunning,
        let writer = self.cancelPipe?.fileHandleForWriting
      {
        self.opening?.handOff(to: writer)
        self.opening = nil
      }
    }
    ready = source
    source.resume()
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    guard !Preferences.showInMenuBar else { return false }
    if let session, session.isRunning {
      NSRunningApplication(processIdentifier: session.processIdentifier)?.activate(options: [])
    } else {
      openSettings()
    }
    return false
  }
  private func openSettings() {
    permissionTimer?.invalidate()
    permissionTimer = nil
    if let shortcut { UnregisterEventHotKey(shortcut) }
    shortcut = nil
    run(["--settings"])
  }
  private func run(_ arguments: [String]) {
    guard let url = Bundle.main.executableURL else { return }
    let child = Process()
    child.executableURL = url
    child.arguments = arguments
    let pipe = Pipe()
    child.standardInput = pipe
    let reply = arguments.first == "--settings" ? nil : Pipe()
    if let reply {
      child.standardOutput = reply
      var environment = ProcessInfo.processInfo.environment
      environment[Snapshot.sizeKey] = String(snapshot.count)
      environment[OpeningInput.flag] = opening == nil ? nil : "1"
      child.environment = environment
      pipe.fileHandleForWriting.write(snapshot)
    }
    child.terminationHandler = { [weak self] process in
      DispatchQueue.main.async { [weak self] in
        guard let self, self.session === process else { return }
        self.ready?.cancel()
        self.ready = nil
        self.opening?.dismiss()
        self.opening = nil
        let choiceOverride = self.earlyChoice
        self.earlyChoice = nil
        let received = reply?.fileHandleForReading.readDataToEndOfFile()
        self.session = nil
        self.cancelPipe = nil
        // Return unused drawing allocations once AppKit has released the
        // opening panel. Keep this work off the next shortcut's critical path.
        DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        if let received, !received.isEmpty, received.count <= Snapshot.limit,
          received != OpeningInput.ready
        {
          self.snapshot = received
        }
        if arguments.first == "--settings" {
          UserDefaults.standard.synchronize()
          self.update()
          return
        }
        guard process.terminationReason == .exit,
          let choice = MenuChoice(rawValue: process.terminationStatus)
        else { return }
        switch choiceOverride ?? choice {
        case .settings: self.openSettings()
        case .quit: app.terminate(nil)
        case .allow:
          self.update()
          self.requestAccess()
        case .dismiss: break
        }
      }
    }
    do {
      try child.run()
      session = child
      cancelPipe = pipe
      if let reply, opening != nil { watchReady(reply, child: child) }
    } catch {
      opening?.dismiss()
      opening = nil
      update()
      NSSound.beep()
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    cancelPipe?.fileHandleForWriting.closeFile()
  }
}

enum MenuChoice: Int32 {
  case dismiss = 0
  case settings = 10
  case quit = 11
  case allow = 12
}
