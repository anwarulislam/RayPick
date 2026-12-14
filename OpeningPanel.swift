import Cocoa

struct OpeningInput: Codable {
  static let flag = "RAYPICK_OPENING"
  static let ready = Data([1])
  static var expected: Bool { ProcessInfo.processInfo.environment[flag] == "1" }
  var query = ""
  var selected: Int?
  var revealPins = false
  var choose = false
}

// Paint the cached list in the existing menu-bar process while the full
// picker starts. Only this panel's own input is carried over to that picker.
final class OpeningPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  private var input = OpeningInput()
  private let rows: OpeningRows
  private var monitor: Any?
  var onClose: ((MenuChoice) -> Void)?

  init(at point: NSPoint, menu: Bool, snapshot: Snapshot?) {
    let rect = Picker.placement(at: point, menu: menu, requested: Preferences.rows)
    rows = OpeningRows(snapshot: snapshot, menu: menu, size: rect.size)
    super.init(
      contentRect: rect, styleMask: [.nonactivatingPanel, .borderless],
      backing: .buffered, defer: false)
    animationBehavior = .none
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    isOpaque = false
    backgroundColor = .clear
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    contentView = rows
    if menu { Picker.addFooter(to: rows, target: self, selector: #selector(footer(_:))) }
  }

  @objc private func footer(_ sender: NSButton) {
    if let choice = MenuChoice(rawValue: Int32(sender.tag)) { onClose?(choice) }
  }
  func show() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.isKeyWindow else { return event }
      self.handleKey(event)
      return nil
    }
    makeKeyAndOrderFront(nil)
    displayIfNeeded()
    CATransaction.flush()
  }
  func dismiss() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    close()
    contentView = nil
  }
  func handOff(to pipe: FileHandle) {
    // A single bounded message for the child. Only send the resulting
    // search and selection, never replay system input events.
    if let data = try? PropertyListEncoder().encode(input) {
      try? pipe.write(contentsOf: data)
    }
    dismiss()
  }
  private func handleKey(_ event: NSEvent) {
    if event.keyCode == 53 {
      onClose?(.dismiss)
      return
    }
    guard !input.choose else { return }
    if event.modifierFlags.contains(.command) && ![125, 126].contains(event.keyCode) {
      switch event.charactersIgnoringModifiers {
      case ",": onClose?(.settings)
      case "q": onClose?(.quit)
      case "v": updateQuery(input.query + (NSPasteboard.general.string(forType: .string) ?? ""))
      default: break
      }
      return
    }
    switch event.keyCode {
    case 125, 126:
      if event.keyCode == 126 && rows.selected == 0 && !rows.pinFrame.isEmpty {
        input.revealPins = true
      } else if input.query.isEmpty {
        rows.move(event.keyCode == 125 ? 1 : -1)
        input.selected = rows.selected
        input.revealPins = false
      }
    case 36, 76:
      if input.query.isEmpty && !input.revealPins {
        input.choose = true
        input.selected = rows.selected
      }
    case 51: updateQuery(String(input.query.dropLast()))
    default:
      if let text = event.characters, !text.isEmpty, !event.modifierFlags.contains(.control),
        !text.unicodeScalars.contains(where: {
          CharacterSet.controlCharacters.contains($0) || (0xF700...0xF8FF).contains($0.value)
        })
      {
        updateQuery(input.query + text)
      }
    }
  }
  private func updateQuery(_ query: String) {
    input = OpeningInput(query: String(query.unicodeScalars.prefix(512)))
    rows.query = input.query
  }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown && !input.choose && input.query.isEmpty {
      let point = event.locationInWindow
      if rows.pinFrame.contains(point) {
        input.revealPins.toggle()
        return
      }
      if let index = rows.row(at: point) {
        input = OpeningInput(selected: index, choose: true)
        rows.move(index - rows.selected)
        return
      }
    }
    super.sendEvent(event)
  }
}

private final class OpeningRows: NSView {
  private let snapshot: Snapshot?
  private let count: Int
  private(set) var selected = 0
  var query = "" { didSet { needsDisplay = true } }
  let pinFrame: NSRect
  init(snapshot: Snapshot?, menu: Bool, size: NSSize) {
    self.snapshot = snapshot
    count = min(snapshot?.items.count ?? 0, Int((size.height - (menu ? 91 : 49)) / 27))
    let pins = snapshot?.pinCount ?? 0
    let width: CGFloat = pins < 100 ? 54 : 70
    pinFrame =
      pins == 0 ? .zero : NSRect(x: 325 - width, y: size.height - 34, width: width, height: 24)
    super.init(frame: NSRect(origin: .zero, size: size))
    if pins > 0 {
      let pin = ToolbarButton(frame: pinFrame)
      pin.title = String(pins)
      pin.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      pin.symbol = "pin"
      pin.showsBackground = true
      addSubview(pin)
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  func row(at point: NSPoint) -> Int? {
    let index = Int(floor((bounds.height - 42 - point.y) / 27))
    return (0..<count).contains(index) ? index : nil
  }
  func move(_ delta: Int) {
    selected = max(0, min(count - 1, selected + delta))
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let backdrop = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13)
    let alpha =
      NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
      ? 1 : 0.5 + CGFloat(Preferences.opacity) / 200
    NSColor.windowBackgroundColor.withAlphaComponent(alpha).setFill()
    backdrop.fill()
    NSColor.separatorColor.setStroke()
    backdrop.stroke()
    let search = NSRect(
      x: 7, y: bounds.height - 34, width: pinFrame.isEmpty ? 318 : pinFrame.minX - 13, height: 24)
    NSColor.textBackgroundColor.withAlphaComponent(0.7).setFill()
    let outline = NSBezierPath(roundedRect: search, xRadius: 12, yRadius: 12)
    outline.fill()
    NSColor.separatorColor.setStroke()
    outline.stroke()
    let magnifier = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
    magnifier?.draw(
      in: NSRect(x: 14, y: search.minY + 5, width: 14, height: 14), from: .zero,
      operation: .sourceOver, fraction: 0.7)
    ((query.isEmpty ? "Search clipboard" : query) as NSString).draw(
      in: NSRect(x: 31, y: search.minY + 4, width: search.width - 30, height: 17),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 13),
        .foregroundColor: query.isEmpty ? NSColor.secondaryLabelColor : NSColor.labelColor,
      ])
    guard let snapshot, count > 0, query.isEmpty else {
      let text = (query.isEmpty ? "Loading…" : "Searching…") as NSString
      text.draw(
        at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.height - 67),
        withAttributes: [
          .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 13),
        ])
      return
    }
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    for index in 0..<count {
      let item = snapshot.items[index]
      let y = bounds.height - 42 - CGFloat(index + 1) * 27
      if index == selected {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(
          roundedRect: NSRect(x: 7, y: y + 0.5, width: 318, height: 26), xRadius: 6, yRadius: 6
        ).fill()
      }
      if item.image != nil {
        NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.draw(
          in: NSRect(x: 17, y: y + 5, width: 17, height: 17), from: .zero, operation: .sourceOver,
          fraction: 0.8)
      }
      let x: CGFloat = item.image == nil ? 17 : 46
      (item.label as NSString).draw(
        in: NSRect(x: x, y: y + 5, width: 315 - x, height: 17),
        withAttributes: [
          .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style,
          .foregroundColor: index == selected ? NSColor.white : NSColor.labelColor,
        ])
    }
  }
}
