import Cocoa

private final class ResultsTable: NSTableView {
  var hover: ((Int) -> Void)?
  var choose: ((Int) -> Void)?
  private var tracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    tracking = area
  }
  override func mouseMoved(with event: NSEvent) {
    hover?(row(at: convert(event.locationInWindow, from: nil)))
  }
  override func mouseDown(with event: NSEvent) {
    choose?(row(at: convert(event.locationInWindow, from: nil)))
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class Highlight: NSTableRowView {
  var startsRecents = false
  override func drawBackground(in dirtyRect: NSRect) {
    super.drawBackground(in: dirtyRect)
    if startsRecents {
      NSColor.separatorColor.setFill()
      NSRect(x: 7, y: 0, width: bounds.width - 14, height: 1).fill()
    }
  }
  override func drawSelection(in dirtyRect: NSRect) {
    NSColor.controlAccentColor.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 0.5), xRadius: 6, yRadius: 6).fill()
  }
  override var interiorBackgroundStyle: NSView.BackgroundStyle {
    isSelected ? .emphasized : .normal
  }
}

private final class ResultCell: NSTableCellView {
  let label = NSTextField(labelWithString: "")
  let icon = NSImageView()
  private let pin = NSImageView()
  override init(frame: NSRect) {
    super.init(frame: frame)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.font = .systemFont(ofSize: 13)
    label.isSelectable = false
    label.drawsBackground = false
    addSubview(label)
    textField = label
    icon.frame = NSRect(x: 7, y: 2, width: 23, height: 23)
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.wantsLayer = true
    icon.layer?.cornerRadius = 4
    icon.layer?.masksToBounds = true
    addSubview(icon)
    imageView = icon
    pin.frame = NSRect(x: 293, y: 7, width: 13, height: 13)
    pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")
    addSubview(pin)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var backgroundStyle: NSView.BackgroundStyle {
    didSet {
      label.textColor = backgroundStyle == .emphasized ? .white : .labelColor
      pin.contentTintColor = backgroundStyle == .emphasized ? .white : .secondaryLabelColor
    }
  }
  func configure(_ clip: PickerRow, _ image: NSImage?) {
    label.stringValue = clip.label
    pin.isHidden = !clip.pinned
    icon.image = image
    icon.isHidden = image == nil
    let left: CGFloat = clip.image != nil ? 37 : 8
    label.frame = NSRect(x: left, y: 5, width: (pin.isHidden ? 310 : 286) - left, height: 18)
  }
}

final class Picker: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
  override var canBecomeKey: Bool { true }
  private let search = NSSearchField(frame: NSRect(x: 7, y: 282, width: 318, height: 30))
  private let scroll = NSScrollView(frame: NSRect(x: 7, y: 7, width: 318, height: 270))
  private let table = ResultsTable()
  private let pins = ToolbarButton(frame: .zero)
  private var snapshot: Snapshot?
  private var pendingPick: PickerRow?
  private enum Reveal { case first, nearest }
  private var pendingPins: Reveal?
  private var navigated = false
  var query: String { search.stringValue }
  var isRefreshingSnapshot: Bool { snapshot != nil }
  private var pinnedCount = 0
  private(set) var expanded = false
  // All callbacks use Raycast indices. Only the table omits collapsed rows.
  private var firstIndex: Int { expanded ? 0 : pinnedCount }
  private let empty = NSTextField(labelWithString: "Loading…")
  private var rows: [PickerRow] = []
  private var thumbnails: [URL: NSImage] = [:]
  private var refreshing = false
  private var monitor: Any?
  private var loadingEdge = false
  private var initialPrefetch = false
  private var previousTop: CGFloat = 0
  private var lastPreviewRow = -1
  private static let rowHeight: CGFloat = 27
  var onMenu: ((MenuChoice) -> Void)?
  var onSearch: ((String) -> Void)?
  var onFocus: ((Int, CGFloat) -> Void)?
  var onPick: ((Int) -> Void)?
  var onPage: ((Int) -> Void)?
  var onDismiss: (() -> Void)?
  var selected: Int { table.selectedRow < 0 ? -1 : firstIndex + table.selectedRow }
  var visibleRows: Int { Int(scroll.contentView.bounds.height / Self.rowHeight) }

  static func capacity(requested: Int, height: CGFloat, menu: Bool) -> Int {
    max(1, min(requested, Int((height - (menu ? 91 : 49)) / rowHeight)))
  }
  static func placement(at p: NSPoint, menu: Bool, requested: Int) -> NSRect {
    let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main
    let b = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 332, height: 319)
    let capacity = Self.capacity(requested: requested, height: b.height, menu: menu)
    let footer: CGFloat = menu ? 42 : 0
    let height = Self.rowHeight * CGFloat(capacity) + 49 + footer
    let x = menu ? p.x - 12 : (p.x + 338 <= b.maxX ? p.x + 6 : p.x - 338)
    let y = menu ? b.maxY - height : (p.y - height - 6 >= b.minY ? p.y - height - 6 : p.y + 6)
    return NSRect(
      x: max(b.minX, min(x, b.maxX - 332)), y: max(b.minY, min(y, b.maxY - height)), width: 332,
      height: height)
  }
  init(at p: NSPoint, menu: Bool, requested: Int) {
    let rect = Self.placement(at: p, menu: menu, requested: requested)
    let height = rect.height
    let footer: CGFloat = menu ? 42 : 0
    super.init(
      contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
      defer: false)
    animationBehavior = .none
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isReleasedWhenClosed = false
    acceptsMouseMovedEvents = true
    let background = glass(rect.size)
    contentView = background
    if menu { Self.addFooter(to: background, target: self, selector: #selector(menuAction(_:))) }
    scroll.frame = NSRect(
      x: 7, y: 7 + footer, width: 318, height: height - 49 - footer)
    let inputHeight = ceil(search.cell?.cellSize.height ?? 22)
    search.frame = NSRect(x: 7, y: height - 22 - inputHeight / 2, width: 318, height: inputHeight)
    search.placeholderString = "Search clipboard"
    search.focusRingType = .none
    search.sendsSearchStringImmediately = true
    search.delegate = self
    search.font = .systemFont(ofSize: 13)
    background.addSubview(search)
    pins.frame = NSRect(x: 271, y: search.frame.minY, width: 54, height: search.frame.height)
    pins.showsBackground = true
    pins.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    pins.target = self
    pins.action = #selector(togglePins)
    pins.isHidden = true
    background.addSubview(pins)
    let column = NSTableColumn(identifier: .init("clip"))
    column.width = 318
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.style = .plain
    table.backgroundColor = .clear
    table.headerView = nil
    table.rowHeight = Self.rowHeight
    table.intercellSpacing = .zero
    table.allowsColumnResizing = false
    table.allowsMultipleSelection = false
    table.focusRingType = .none
    table.dataSource = self
    table.delegate = self
    table.hover = { [weak self] row in
      guard let self, row >= 0 else { return }
      self.select(self.firstIndex + row, scrollIntoView: false)
    }
    table.choose = { [weak self] row in
      guard let self, row >= 0 else { return }
      self.choose(self.firstIndex + row)
    }
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.verticalScrollElasticity = .none
    scroll.documentView = table
    background.addSubview(scroll)
    empty.frame = NSRect(x: 8, y: height - 70, width: 316, height: 20)
    empty.textColor = .secondaryLabelColor
    empty.alignment = .center
    background.addSubview(empty)
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(scrolled),
      name: NSView.boundsDidChangeNotification, object: scroll.contentView)
  }

  static func addFooter(to view: NSView, target: AnyObject, selector: Selector) {
    let separator = NSBox(frame: NSRect(x: 10, y: 41, width: 312, height: 1))
    separator.boxType = .separator
    view.addSubview(separator)
    func action(
      _ name: String, _ icon: String?, _ x: CGFloat, _ width: CGFloat,
      _ value: MenuChoice, tip: String
    ) {
      let button = ToolbarButton(frame: NSRect(x: x, y: 7, width: width, height: 28))
      button.title = name
      button.symbol = icon
      button.target = target
      button.action = selector
      button.tag = Int(value.rawValue)
      button.toolTip = tip
      view.addSubview(button)
    }
    action("Settings…", "gearshape", 7, 98, .settings, tip: "Open Settings (⌘,)")
    let conflict = UserDefaults.standard.string(forKey: "setupStatus") == "conflict"
    action(
      conflict ? "Shortcut in use" : Shortcut.current.label, nil, 108, 116, .settings,
      tip: "Change keyboard shortcut")
    action("Quit", "power", 260, 65, .quit, tip: "Quit RayPick (⌘Q)")
  }
  @objc private func menuAction(_ sender: NSButton) {
    if let choice = MenuChoice(rawValue: Int32(sender.tag)) { onMenu?(choice) }
  }
  func unavailable(needsPermission: Bool) {
    setRows([], reset: true)
    search.isEnabled = false
    empty.stringValue =
      needsPermission
      ? "Accessibility access is required." : "Raycast Clipboard History is unavailable."
    if needsPermission {
      let allow = NSButton(
        title: "Allow Accessibility…", target: self, action: #selector(menuAction(_:)))
      allow.tag = Int(MenuChoice.allow.rawValue)
      allow.frame = NSRect(x: 64, y: empty.frame.minY - 36, width: 204, height: 32)
      contentView?.addSubview(allow)
    }
  }
  func present() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.isKeyWindow,
        (self.search.currentEditor() as? NSTextView)?.hasMarkedText() != true
      else { return event }
      if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        && self.onMenu != nil
      {
        if event.charactersIgnoringModifiers == "," {
          self.onMenu?(.settings)
          return nil
        }
        if event.charactersIgnoringModifiers == "q" {
          self.onMenu?(.quit)
          return nil
        }
      }
      if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
        let editor = self.search.currentEditor()
      {
        switch event.charactersIgnoringModifiers {
        case "a": editor.selectAll(nil)
        case "v": editor.paste(nil)
        case "x": editor.cut(nil)
        case "c": editor.copy(nil)
        default: return event
        }
        return nil
      }
      switch event.keyCode {
      case 53: self.onDismiss?()
      case 36, 76: self.choose(self.selected)
      case 125: self.select(self.selected + 1)
      case 126: self.moveUp()
      default: return event
      }
      return nil
    }
    focusSearch()
  }
  func continueOpening(_ input: OpeningInput) {
    if !input.query.isEmpty {
      search.stringValue = input.query + query
      search.currentEditor()?.selectedRange = NSRange(location: query.utf16.count, length: 0)
      controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    } else if !query.isEmpty {
      return
    } else if input.revealPins {
      moveUp()
    } else if let row = input.selected, snapshot != nil {
      select(row)
      if input.choose { choose(row) }
    }
  }
  func focusSearch() {
    if !isKeyWindow { makeKeyAndOrderFront(nil) }
    if search.currentEditor() == nil { makeFirstResponder(search) }
  }
  func dismiss() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    delegate = nil
    orderOut(nil)
  }
  func controlTextDidChange(_ obj: Notification) {
    setRows([], reset: true)
    empty.stringValue = "Searching…"
    onSearch?(search.stringValue)
  }
  func moveUp() {
    if let snapshot, snapshot.pinCount > 0, !expanded, selected == 0 {
      pendingPins = .nearest
      pins.accent = true
    } else if !expanded && pinnedCount > 0 && selected == pinnedCount {
      showPins(true, selecting: pinnedCount - 1)
    } else {
      select(selected - 1)
    }
  }
  @objc func togglePins() {
    if snapshot != nil {
      pendingPins = pendingPins == nil ? .first : nil
      pins.accent = pendingPins != nil
      return
    }
    guard pinnedCount > 0, pinnedCount < rows.count else { return }
    showPins(!expanded, selecting: expanded ? pinnedCount : 0)
  }
  private func showPins(_ show: Bool, selecting index: Int) {
    refreshing = true
    expanded = show
    updatePins()
    table.reloadData()
    // Show as much of the pinned section as fits above the first recent item.
    let top = max(0, index - firstIndex + 1 - visibleRows)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(top) * Self.rowHeight))
    scroll.reflectScrolledClipView(scroll.contentView)
    previousTop = scroll.contentView.bounds.minY
    lastPreviewRow = -1
    select(index)
    refreshing = false
    makeFirstResponder(search)
  }
  private func updatePins() {
    let count = snapshot?.pinCount ?? pinnedCount
    pins.isHidden = count == 0
    let width: CGFloat = count < 100 ? 54 : 70
    pins.frame = NSRect(
      x: 325 - width, y: search.frame.minY, width: width, height: search.frame.height)
    search.frame.size.width = pins.isHidden ? 318 : 318 - width - 6
    guard !pins.isHidden else { return }
    pins.title = String(count)
    pins.symbol = expanded ? "pin.fill" : "pin"
    pins.accent = expanded
    pins.isEnabled = !expanded || pinnedCount < rows.count
    pins.setAccessibilityLabel("Pinned (\(count))")
    pins.toolTip =
      expanded ? "Collapse pinned items" : "Show pinned items (↑ from the first recent item)"
  }
  func showSnapshot(_ saved: Snapshot) {
    guard !saved.items.isEmpty else { return }
    refreshing = true
    snapshot = saved
    rows = saved.items
    expanded = rows.first?.pinned == true
    pinnedCount = expanded ? rows.count : 0
    updatePins()
    empty.isHidden = true
    table.reloadData()
    select(0)
    refreshing = false
  }
  func setRows(_ clips: [Clip], reset: Bool) {
    refreshing = true
    let old = selected
    let oldTop = scroll.contentView.bounds.minY
    let cached = snapshot
    let pick = pendingPick
    let reveal = pendingPins
    snapshot = nil
    pendingPick = nil
    pendingPins = nil
    loadingEdge = false
    var target = old
    if reset {
      pinnedCount = clips.prefix { $0.isPinned == true }.count
      expanded = pinnedCount > 0 && (pinnedCount == clips.count || reveal != nil)
      updatePins()
      initialPrefetch = false
      lastPreviewRow = -1
      target = reveal == .nearest && expanded ? pinnedCount - 1 : firstIndex
      if let cached, navigated, reveal == nil, cached.items.indices.contains(old),
        let match = cached.items[old].uniqueMatch(in: clips), match >= firstIndex
      {
        target = match
      }
      navigated = false
      if cached == nil { thumbnails.removeAll() }
    }
    rows = clips.map { PickerRow($0) }
    if reset, let cached, !expanded, !cached.items[0].pinned, !rows.isEmpty {
      // Keep the table, selection and unchanged cells in place. Crossfade
      // just the labels that changed as the fresh page arrived.
      table.noteNumberOfRowsChanged()
      for i in 0..<min(cached.items.count, rows.count - firstIndex) {
        let item = rows[firstIndex + i]
        guard cached.items[i] != PickerRow(clips[firstIndex + i], compact: true),
          let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false) as? ResultCell
        else { continue }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
          cell.wantsLayer = true
          let fade = CATransition()
          fade.type = .fade
          fade.duration = 0.105
          cell.layer?.add(fade, forKey: "refresh")
        }
        cell.configure(item, item.image.flatMap { thumbnails[$0] })
      }
    } else if reset {
      table.reloadData()
    } else {
      table.noteNumberOfRowsChanged()
    }
    empty.stringValue = "No matches"
    empty.isHidden = !rows.isEmpty
    let newTop = reset && cached == nil ? 0 : oldTop
    scroll.contentView.scroll(to: NSPoint(x: 0, y: newTop))
    scroll.reflectScrolledClipView(scroll.contentView)
    previousTop = scroll.contentView.bounds.minY
    if !rows.isEmpty {
      select(max(firstIndex, min(target, rows.count - 1)), scrollIntoView: cached != nil)
    }
    refreshing = false
    if let pick, !clips.isEmpty {
      if let match = pick.uniqueMatch(in: clips) {
        onPick?(match)
        return
      }
      NSSound.beep()
    }
    if reset {
      fillIfNeeded()
      if cached != nil { prefetchIfNeeded(selected) }
    }
  }
  func fillIfNeeded() {
    let end = Int(ceil(scroll.contentView.bounds.maxY / Self.rowHeight))
    if !rows.isEmpty && rows.count - firstIndex <= end + 2 { requestPage(1) }
  }
  func endPage() { loadingEdge = false }
  private func requestPage(_ direction: Int) {
    guard snapshot == nil, !loadingEdge, !refreshing, !rows.isEmpty else { return }
    loadingEdge = true
    if direction == 1 { initialPrefetch = true }
    onPage?(direction)
  }
  func setImage(_ image: CGImage, for url: URL, at index: Int) {
    guard rows.indices.contains(index), rows[index].image == url else { return }
    let thumb = NSImage(cgImage: image, size: .zero)
    thumbnails[url] = thumb
    guard index >= firstIndex else { return }
    (table.view(atColumn: 0, row: index - firstIndex, makeIfNecessary: false) as? ResultCell)?
      .configure(rows[index], thumb)
  }
  func select(_ index: Int, scrollIntoView: Bool = true) {
    guard index >= firstIndex, rows.indices.contains(index) else { return }
    let row = index - firstIndex
    if index != selected {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
    // AppKit animates scrollRowToVisible during key events. Intermediate
    // bounds would clamp the selection back to the previous row.
    if scrollIntoView {
      let bounds = scroll.contentView.bounds
      let rect = table.rect(ofRow: row)
      let top = min(rect.minY, max(bounds.minY, rect.maxY - bounds.height))
      if top != bounds.minY {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
      }
    }
    if snapshot != nil {
      if !refreshing {
        navigated = true
        pendingPins = nil
        pins.accent = expanded
      }
      return
    }
    guard index != lastPreviewRow else { return }
    lastPreviewRow = index
    let offset = 42 + table.rect(ofRow: row).midY - scroll.contentView.bounds.minY
    onFocus?(index, offset)
    prefetchIfNeeded(index)
  }
  private func prefetchIfNeeded(_ index: Int) {
    // Prefetch on the eighth item (or earlier in a compact list).
    if !initialPrefetch && index - pinnedCount >= min(7, max(1, visibleRows - 3)) { requestPage(1) }
  }
  func choose(_ row: Int) {
    guard rows.indices.contains(row) else { return }
    if snapshot != nil {
      // A queued disclosure has no live pinned row to confirm yet.
      guard pendingPins == nil else { return }
      pendingPick = rows[row]
      return
    }
    onPick?(row)
  }
  @objc private func scrolled() {
    guard !refreshing, !rows.isEmpty else { return }
    let bounds = scroll.contentView.bounds
    let movement = bounds.minY - previousTop
    previousTop = bounds.minY
    let first = firstIndex + Int(ceil(bounds.minY / Self.rowHeight))
    let last = firstIndex + Int(floor(bounds.maxY / Self.rowHeight)) - 1
    if selected < first || selected > last {
      select(max(first, min(last, selected)), scrollIntoView: false)
    }
    guard !loadingEdge, rows.count - firstIndex >= visibleRows else { return }
    let margin = max(3, min(8, (rows.count - firstIndex - visibleRows) / 3))
    if movement > 0 && last >= rows.count - 1 - margin { requestPage(1) }

  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count - firstIndex }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let view = Highlight()
    view.startsRecents = expanded && row == pinnedCount
    return view
  }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("entry")
    let cell =
      tableView.makeView(withIdentifier: id, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
    cell.identifier = id
    let clip = rows[firstIndex + row]
    cell.configure(clip, clip.image.flatMap { thumbnails[$0] })
    return cell
  }
}
