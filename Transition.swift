import Cocoa
import QuartzCore

extension Picker {
  // The picker stays still and usable. Animate a light glass outline behind
  // it as Raycast disappears, without sampling or recording the desktop.
  func animateHandoff() {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let screen else { return }
    let area = screen.visibleFrame
    let width = min(area.width * 0.78, 750)
    let height = min(area.height * 0.68, 474)
    let start = NSRect(
      x: area.midX - width / 2, y: area.midY - height / 2,
      width: width, height: height)
    let end = frame.insetBy(dx: 5, dy: 5)
    let bounds = start.union(end).insetBy(dx: -2, dy: -2)
    let overlay = NSPanel(
      contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    overlay.backgroundColor = .clear
    overlay.isOpaque = false
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true
    overlay.animationBehavior = .none
    overlay.isReleasedWhenClosed = false
    overlay.collectionBehavior = [
      .transient, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllSpaces,
    ]
    overlay.level = level
    let canvas = NSView(frame: NSRect(origin: .zero, size: bounds.size))
    canvas.wantsLayer = true
    overlay.contentView = canvas
    let shape = CALayer()
    shape.cornerRadius = 12
    shape.cornerCurve = .continuous
    shape.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.19).cgColor
    shape.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
    shape.borderWidth = 1
    shape.frame = end.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    shape.opacity = 0
    canvas.layer?.addSublayer(shape)
    overlay.order(.below, relativeTo: windowNumber)
    let duration = 0.17
    func animate(_ key: String, from: Any, to: Any) -> CABasicAnimation {
      let change = CABasicAnimation(keyPath: key)
      change.fromValue = from
      change.toValue = to
      change.duration = duration
      return change
    }
    let motion = CAAnimationGroup()
    motion.duration = duration
    motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.72, 0.25, 1)
    motion.animations = [
      animate(
        "position", from: NSPoint(x: start.midX - bounds.minX, y: start.midY - bounds.minY),
        to: shape.position),
      animate("bounds.size", from: start.size, to: end.size),
      animate("cornerRadius", from: 18, to: 12),
      animate("opacity", from: 1, to: 0),
    ]
    CATransaction.begin()
    CATransaction.setCompletionBlock { overlay.orderOut(nil) }
    shape.add(motion, forKey: "handoff")
    CATransaction.commit()
  }
}
