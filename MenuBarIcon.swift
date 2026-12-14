import Cocoa

// A one-color version of the clipboard and pointer for light and dark menu bars.
enum MenuBarIcon {
  static var image: NSImage {
    let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
      NSColor.black.set()
      let board = NSBezierPath(
        roundedRect: NSRect(x: 1.8, y: 2.7, width: 12.1, height: 13.5), xRadius: 2, yRadius: 2)
      board.lineWidth = 1.5
      board.stroke()
      NSBezierPath(
        roundedRect: NSRect(x: 5, y: 0.7, width: 5.8, height: 3.6), xRadius: 1.2, yRadius: 1.2
      ).fill()
      for y in [6.6, 9.7] {
        NSBezierPath(
          roundedRect: NSRect(x: 4.2, y: y, width: 6.8, height: 1.4), xRadius: 0.7, yRadius: 0.7
        ).fill()
      }
      let pointer = NSBezierPath()
      pointer.move(to: NSPoint(x: 9.7, y: 8.7))
      for (x, y) in [
        (17.4, 12.0), (14.4, 13.0), (16.9, 16.4), (15.0, 17.7), (12.6, 14.1), (10.6, 16.5),
      ] {
        pointer.line(to: NSPoint(x: x, y: y))
      }
      pointer.close()
      pointer.lineJoinStyle = .round
      pointer.lineWidth = 2.2
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current?.compositingOperation = .clear
      pointer.stroke()
      NSGraphicsContext.restoreGraphicsState()
      pointer.fill()
      return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "RayPick"
    return icon
  }
}
