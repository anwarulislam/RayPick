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
  }
  required init?(coder: NSCoder) { fatalError() }
  override var backgroundStyle: NSView.BackgroundStyle {
    didSet { label.textColor = backgroundStyle == .emphasized ? .white : .labelColor }
  }
  func configure(_ title: String, _ image: NSImage?, reserveSpace: Bool) {
    label.stringValue = title
    icon.image = image
    icon.isHidden = image == nil
    let left: CGFloat = reserveSpace ? 37 : 8
    label.frame = NSRect(x: left, y: 5, width: 318 - left - 8, height: 18)
  }
}

final class Picker: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
  override var canBecomeKey: Bool { true }
  private let search = NSSearchField(frame: NSRect(x: 7, y: 282, width: 318, height: 30))
  private let scroll = NSScrollView(frame: NSRect(x: 7, y: 7, width: 318, height: 270))
  private let table = ResultsTable()
  private let empty = NSTextField(labelWithString: "Loading…")
  private var rows: [Clip] = []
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
  var selected: Int { table.selectedRow }
  var visibleRows: Int { Int(scroll.contentView.bounds.height / Self.rowHeight) }

  static func capacity(requested: Int, height: CGFloat, menu: Bool) -> Int {
    max(1, min(requested, Int((height - (menu ? 91 : 49)) / rowHeight)))
  }
  init(at p: NSPoint, menu: Bool, requested: Int) {
    let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main
    let b = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 332, height: 319)
    let capacity = Self.capacity(requested: requested, height: b.height, menu: menu)
    let footer: CGFloat = menu ? 42 : 0
    let height = Self.rowHeight * CGFloat(capacity) + 49 + footer
    let x = menu ? p.x - 12 : (p.x + 338 <= b.maxX ? p.x + 6 : p.x - 338)
    let y = menu ? b.maxY - height : (p.y - height - 6 >= b.minY ? p.y - height - 6 : p.y + 6)
    let rect = NSRect(
      x: max(b.minX, min(x, b.maxX - 332)), y: max(b.minY, min(y, b.maxY - height)), width: 332,
      height: height)
    super.init(
      contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
      defer: false)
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
    if menu { addFooter(to: background) }
    scroll.frame = NSRect(
      x: 7, y: 7 + footer, width: 318, height: CGFloat(capacity) * Self.rowHeight)
    search.frame = NSRect(x: 7, y: height - 37, width: 318, height: 30)
    search.placeholderString = "Search clipboard"
    search.focusRingType = .none
    search.sendsSearchStringImmediately = true
    search.delegate = self
    search.font = .systemFont(ofSize: 13)
    background.addSubview(search)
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
    table.hover = { [weak self] row in self?.select(row, scrollIntoView: false) }
    table.choose = { [weak self] row in self?.choose(row) }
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

  private func addFooter(to view: NSView) {
    let separator = NSBox(frame: NSRect(x: 10, y: 41, width: 312, height: 1))
    separator.boxType = .separator
    view.addSubview(separator)
    func action(_ name: String, _ icon: String, _ x: CGFloat, _ width: CGFloat, _ value: MenuChoice)
    {
      let button = NSButton(title: name, target: self, action: #selector(menuAction(_:)))
      button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
      button.imagePosition = .imageLeading
      button.bezelStyle = .inline
      button.controlSize = .regular
      button.isBordered = false
      button.frame = NSRect(x: x, y: 6, width: width, height: 30)
      button.tag = Int(value.rawValue)
      view.addSubview(button)
    }
    action("Settings…", "gearshape", 7, 108, .settings)
    action("Quit", "power", 256, 67, .quit)
    let conflict = UserDefaults.standard.string(forKey: "setupStatus") == "conflict"
    let label = NSTextField(labelWithString: conflict ? "Shortcut in use" : Shortcut.current.label)
    label.textColor = .secondaryLabelColor
    label.alignment = .center
    label.font = .systemFont(ofSize: 12)
    label.frame = NSRect(x: 118, y: 12, width: 113, height: 18)
    view.addSubview(label)
  }
  @objc private func menuAction(_ sender: NSButton) {
    if let choice = MenuChoice(rawValue: Int32(sender.tag)) { onMenu?(choice) }
  }
  func unavailable(needsPermission: Bool) {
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
      case 125: self.select(min(self.selected + 1, self.rows.count - 1))
      case 126: self.select(max(0, self.selected - 1))
      default: return event
      }
      return nil
    }
    makeKeyAndOrderFront(nil)
    makeFirstResponder(search)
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
  func setRows(_ clips: [Clip], reset: Bool) {
    refreshing = true
    let old = selected
    let oldTop = scroll.contentView.bounds.minY
    rows = clips
    loadingEdge = false
    if reset {
      initialPrefetch = false
      thumbnails.removeAll()
      table.reloadData()
    } else {
      table.noteNumberOfRowsChanged()
    }
    empty.stringValue = "No matches"
    empty.isHidden = !rows.isEmpty
    let newTop = reset ? 0 : oldTop
    scroll.contentView.scroll(to: NSPoint(x: 0, y: newTop))
    scroll.reflectScrolledClipView(scroll.contentView)
    previousTop = scroll.contentView.bounds.minY
    if reset { lastPreviewRow = -1 }
    if !rows.isEmpty { select(reset ? 0 : max(0, min(old, rows.count - 1)), scrollIntoView: false) }
    refreshing = false
    if reset { fillIfNeeded() }
  }
  func fillIfNeeded() {
    let end = Int(ceil(scroll.contentView.bounds.maxY / Self.rowHeight))
    if !rows.isEmpty && rows.count <= end + 2 { requestPage(1) }
  }
  func endPage() { loadingEdge = false }
  private func requestPage(_ direction: Int) {
    guard !loadingEdge, !refreshing, !rows.isEmpty else { return }
    loadingEdge = true
    if direction == 1 { initialPrefetch = true }
    onPage?(direction)
  }
  func setImage(_ image: CGImage, for url: URL, at index: Int) {
    guard rows.indices.contains(index), rows[index].image == url else { return }
    let thumb = NSImage(cgImage: image, size: .zero)
    thumbnails[url] = thumb
    (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ResultCell)?
      .configure(rows[index].label, thumb, reserveSpace: true)
  }
  func select(_ row: Int, scrollIntoView: Bool = true) {
    guard rows.indices.contains(row) else { return }
    if row != selected {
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
    guard row != lastPreviewRow else { return }
    lastPreviewRow = row
    let offset = 42 + table.rect(ofRow: row).midY - scroll.contentView.bounds.minY
    onFocus?(row, offset)
    // Prefetch on the eighth item (or earlier in a compact list).
    if !initialPrefetch && row >= min(7, max(1, visibleRows - 3)) { requestPage(1) }
  }
  private func choose(_ row: Int) {
    guard rows.indices.contains(row) else { return }
    onPick?(row)
  }
  @objc private func scrolled() {
    guard !refreshing, !rows.isEmpty else { return }
    let bounds = scroll.contentView.bounds
    let movement = bounds.minY - previousTop
    previousTop = bounds.minY
    let first = Int(ceil(bounds.minY / Self.rowHeight))
    let last = Int(floor(bounds.maxY / Self.rowHeight)) - 1
    if selected < first || selected > last {
      select(max(first, min(last, selected)), scrollIntoView: false)
    }
    guard !loadingEdge, rows.count >= visibleRows else { return }
    let margin = max(3, min(8, (rows.count - visibleRows) / 3))
    if movement > 0 && last >= rows.count - 1 - margin { requestPage(1) }

  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    Highlight()
  }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("entry")
    let cell =
      tableView.makeView(withIdentifier: id, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
    cell.identifier = id
    let clip = rows[row]
    cell.configure(
      clip.label, clip.image.flatMap { thumbnails[$0] }, reserveSpace: clip.image != nil)
    return cell
  }
}
