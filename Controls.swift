import Cocoa

// A single drawing baseline for icon, shortcut and text in both toolbars.
final class ToolbarButton: NSButton {
  var symbol: String? { didSet { needsDisplay = true } }
  var accent = false { didSet { needsDisplay = true } }
  var showsBackground = false
  private var area: NSTrackingArea?
  private var hovered = false { didSet { needsDisplay = true } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    isBordered = false
    font = .systemFont(ofSize: 12, weight: .medium)
    focusRingType = .none
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    let tracking = NSTrackingArea(
      rect: .zero,
      options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
    addTrackingArea(tracking)
    area = tracking
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
  override func resetCursorRects() {
    if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
  }
  override func draw(_ dirtyRect: NSRect) {
    let hot = isEnabled && (hovered || isHighlighted)
    let tint: NSColor = accent ? .controlAccentColor : .labelColor
    if showsBackground || hot {
      tint.withAlphaComponent(isHighlighted ? 0.22 : hot ? 0.14 : accent ? 0.12 : 0.065).setFill()
      NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
    let attributes: [NSAttributedString.Key: Any] = [.font: font!, .foregroundColor: tint]
    let text = title as NSString
    let size = text.size(withAttributes: attributes)
    let icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    let space: CGFloat = icon == nil ? 0 : 18
    let x = floor((bounds.width - size.width - space) / 2)
    if let icon {
      let rect = NSRect(x: x, y: bounds.midY - 7, width: 14, height: 14)
      let image = icon.withSymbolConfiguration(.init(paletteColors: [tint])) ?? icon
      let scale = min(14 / image.size.width, 14 / image.size.height)
      let w = image.size.width * scale
      let h = image.size.height * scale
      image.draw(
        in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h),
        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    text.draw(
      at: NSPoint(x: x + space, y: floor((bounds.height - size.height) / 2)),
      withAttributes: attributes)
  }
}
