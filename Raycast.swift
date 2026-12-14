import Cocoa

extension AXUIElement {
  func get<T>(_ key: String) -> T? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(self, key as CFString, &raw) == .success else { return nil }
    return raw as? T
  }
  var role: String? { return get("AXRole") }
  var children: [AXUIElement] { return get("AXChildren") ?? [] }
  func find(_ name: String, depth: Int = 0) -> AXUIElement? {
    guard depth < 12 else { return nil }
    let sub: String? = get("AXSubrole")
    if role == name || sub == name { return self }
    if sub == "AXLandmarkMain" || sub == "AXLandmarkBanner" { return nil }
    for child in children {
      if let match = child.find(name, depth: depth + 1) { return match }
    }
    return nil
  }
  func ancestor(_ name: String) -> AXUIElement? {
    var current: AXUIElement? = self
    for _ in 0..<20 {
      guard let node = current else { return nil }
      if node.role == name { return node }
      current = node.get("AXParent")
    }
    return nil
  }
  func back() -> Bool {
    if role == "AXButton", get("AXTitle") == "Back" { return press() }
    return children.contains { $0.back() }
  }
  func press(_ action: String = "AXPress") -> Bool {
    AXUIElementPerformAction(self, action as CFString) == .success
  }
  func setText(_ text: String) -> Bool {
    AXUIElementSetAttributeValue(self, "AXValue" as CFString, text as CFString) == .success
  }
  var clipLabel: String? {
    let parts = children
    guard parts.count >= 2 else { return nil }
    let label: String = parts[1].get("AXValue") ?? parts[1].get("AXDescription") ?? ""
    return label.isEmpty
      ? "Clipboard item" : label.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }
}

struct Clip {
  let row: AXUIElement
  let label: String
  let image: URL?
  // A virtualized page can start in the middle of a section, without its heading.
  var isPinned: Bool? = nil
}

final class History {
  let app: NSRunningApplication
  let field, web: AXUIElement
  init?(window: AXUIElement?) {
    guard
      let ray = NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos")
        .first
    else { return nil }
    let root = AXUIElementCreateApplication(ray.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.35)
    guard let input: AXUIElement = root.get("AXFocusedUIElement"),
      input.get("AXDescription") == "Type to filter entries…",
      let win: AXUIElement = window ?? root.get("AXFocusedWindow"),
      AXUIElementSetAttributeValue(root, "AXHidden" as CFString, kCFBooleanTrue) == .success
    else { return nil }
    // Retain the field before hiding. Walk the web tree only after the window is hidden.
    guard let area = win.find("AXWebArea") ?? input.ancestor("AXWebArea") else {
      AXUIElementSetAttributeValue(root, "AXHidden" as CFString, kCFBooleanFalse)
      return nil
    }
    app = ray
    field = input
    web = area
  }
  func rows() -> [Clip]? {
    guard web.role != nil else { return nil }
    guard let list = web.find("AXLandmarkMain")?.children.first?.children.first else { return [] }
    var pinned: Bool?
    return list.children.compactMap { element in
      guard element.role == "AXGroup",
        let classes: [String] = element.get("AXDOMClassList")
      else { return nil }
      if classes.contains(where: { $0.contains("list__sectionHeaderTitle") }) {
        pinned = element.children.first?.get("AXValue") == "Pinned"
        return nil
      }
      guard classes.contains(where: { $0.contains("list__itemContent") }),
        let label = element.clipLabel
      else { return nil }
      let source: URL? = element.children.first?.get("AXURL")
      return Clip(
        row: element, label: label, image: source.flatMap(ClipImage.localFile), isPinned: pinned)
    }
  }
  func fullText() -> String? {
    guard
      let detail = web.find("AXLandmarkMain")?.children.first(where: {
        $0.get("AXSubrole") == "AXLandmarkComplementary"
      }), let block = detail.children.first
    else { return nil }
    if let pre = block.find("AXPreformattedStyleGroup") {
      let parts: [String] = pre.children.compactMap { $0.get("AXValue") }
      if !parts.isEmpty { return parts.joined() }
    }
    if let link: URL = detail.find("AXLink")?.get("AXURL") { return link.absoluteString }
    return nil
  }
  func paste() -> Bool {
    guard
      let button = web.find("AXLandmarkContentInfo")?.children.first(where: {
        let title: String = $0.get("AXTitle") ?? ""
        return $0.role == "AXButton" && title.hasPrefix("Paste")
      })
    else { return false }
    return button.press()
  }
  func restore() {
    _ = field.setText("")
    _ = web.find("AXLandmarkBanner")?.back()
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetAttributeValue(root, "AXHidden" as CFString, kCFBooleanFalse)
  }
}
