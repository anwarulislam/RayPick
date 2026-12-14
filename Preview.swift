import Cocoa
import ImageIO

func glass(_ size: NSSize, opacity: CGFloat = CGFloat(Preferences.opacity) / 100) -> NSView {
  let container = NSView(frame: NSRect(origin: .zero, size: size))
  container.wantsLayer = true
  let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
  background.material = .menu
  background.blendingMode = .behindWindow
  background.state = .active
  background.wantsLayer = true
  background.layer?.cornerRadius = 13
  background.layer?.cornerCurve = .continuous
  background.layer?.masksToBounds = true
  background.layer?.borderWidth = 0.75
  background.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
  background.alphaValue =
    NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : opacity
  container.addSubview(background)
  return container
}

enum ClipImage {
  static let directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/com.raycast.macos/clipboard")
    .resolvingSymlinksInPath()

  // Decode only the local file Raycast names in the item's image URL.
  // Never open arbitrary URLs from clipboard text or load remote favicons.
  static func localFile(_ source: URL) -> URL? {
    let file: URL
    if source.isFileURL {
      file = source
    } else {
      guard source.scheme == "ipc", source.host == "file-preview",
        let path = URLComponents(url: source, resolvingAgainstBaseURL: false)?
          .queryItems?.first(where: { $0.name == "path" })?.value
      else { return nil }
      file = URL(fileURLWithPath: path)
    }
    let resolved = file.standardizedFileURL.resolvingSymlinksInPath()
    guard resolved.deletingLastPathComponent().path == directory.path,
      resolved.lastPathComponent.hasPrefix("file-"),
      ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "gif", "bmp", "avif"].contains(
        resolved.pathExtension.lowercased())
    else { return nil }
    return resolved
  }
  static func decode(_ file: URL, pixels: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
      ] as CFDictionary)
  }

}

private final class DetailPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class Preview {
  let window: NSPanel = DetailPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  init() {
    window.level = .popUpMenu
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    window.hidesOnDeactivate = false
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.becomesKeyOnlyIfNeeded = true
    window.isReleasedWhenClosed = false
  }
  func hide() {
    window.orderOut(nil)
    window.contentView = nil
  }
  func present(
    _ content: NSView, size: NSSize, beside panel: NSWindow, offset: CGFloat,
    opacity: CGFloat = CGFloat(Preferences.opacity) / 100
  ) {
    let frame = panel.frame
    guard let bounds = panel.screen?.visibleFrame.insetBy(dx: 5, dy: 5) else { return }
    let right = bounds.maxX - frame.maxX
    let left = frame.minX - bounds.minX
    let x = right >= size.width + 7 || right >= left ? frame.maxX + 7 : frame.minX - size.width - 7
    let y = frame.maxY - offset - size.height / 2
    let origin = NSPoint(
      x: max(bounds.minX, min(x, bounds.maxX - size.width)),
      y: max(bounds.minY, min(y, bounds.maxY - size.height)))
    let background = glass(size, opacity: opacity)
    background.addSubview(content)
    window.setFrame(NSRect(origin: origin, size: size), display: false)
    window.contentView = background
    window.orderFront(nil)
  }
  func show(
    text: String, beside panel: NSWindow, offset: CGFloat,
    opacity: CGFloat = CGFloat(Preferences.opacity) / 100
  ) {
    let font = NSFont.systemFont(ofSize: 13)
    let width: CGFloat = 306
    let measured = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
    let height = min(360, max(19, ceil(measured.height) + 3))
    let scroll = NSScrollView(frame: NSRect(x: 14, y: 12, width: width, height: height))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    let label = NSTextView(frame: scroll.bounds)
    label.textContainer?.lineFragmentPadding = 0
    label.textContainer?.widthTracksTextView = true
    label.isVerticallyResizable = true
    label.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
    label.drawsBackground = false
    label.isEditable = false
    label.isSelectable = false
    label.font = font
    label.textColor = .labelColor
    label.string = text
    scroll.documentView = label
    label.sizeToFit()
    present(
      scroll, size: NSSize(width: width + 28, height: height + 24), beside: panel, offset: offset,
      opacity: opacity)
  }
  func show(
    image: CGImage, beside panel: NSWindow, offset: CGFloat,
    opacity: CGFloat = CGFloat(Preferences.opacity) / 100
  ) {
    let scale = min(340 / CGFloat(image.width), 340 / CGFloat(image.height), 2)
    let size = NSSize(
      width: ceil(CGFloat(image.width) * scale), height: ceil(CGFloat(image.height) * scale))
    let picture = NSImageView(frame: NSRect(origin: NSPoint(x: 8, y: 8), size: size))
    picture.imageScaling = .scaleProportionallyUpOrDown
    picture.image = NSImage(cgImage: image, size: size)
    picture.wantsLayer = true
    picture.layer?.cornerRadius = 7
    picture.layer?.masksToBounds = true
    present(
      picture, size: NSSize(width: size.width + 16, height: size.height + 16), beside: panel,
      offset: offset)
  }
}
