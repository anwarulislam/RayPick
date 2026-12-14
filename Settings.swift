import Carbon
import Cocoa

struct Shortcut: Equatable {
  let key: UInt32
  let modifiers: UInt32
  let label: String
  static let standard = Shortcut(
    key: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | optionKey), label: "⌥⌘V")

  static var current: Shortcut {
    guard let saved = UserDefaults.standard.dictionary(forKey: "shortcut"),
      let key = saved["key"] as? UInt32, let modifiers = saved["modifiers"] as? UInt32,
      let label = saved["label"] as? String
    else { return .standard }
    return Shortcut(key: key, modifiers: modifiers, label: label)
  }
  func register() -> EventHotKeyRef? {
    var ref: EventHotKeyRef?
    let id = EventHotKeyID(signature: 0x5250_4943, id: 1)
    guard RegisterEventHotKey(key, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    else { return nil }
    return ref
  }
  static func recorded(_ event: NSEvent) -> Shortcut? {
    var flags: UInt32 = 0
    var label = ""
    let map: [(NSEvent.ModifierFlags, Int, String)] = [
      (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
      (.command, cmdKey, "⌘"),
    ]
    for (flag, carbon, symbol) in map where event.modifierFlags.contains(flag) {
      flags |= UInt32(carbon)
      label += symbol
    }
    let names: [UInt16: String] = [
      36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 76: "⌤", 117: "⌦", 123: "←", 124: "→", 125: "↓",
      126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
    ]
    let functionKeys: [UInt16] = [
      122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
    let keyName: String
    if let i = functionKeys.firstIndex(of: event.keyCode) {
      keyName = "F" + String(i + 1)
    } else {
      guard flags & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
      keyName = names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
    }
    guard !keyName.isEmpty else { return nil }
    return Shortcut(key: UInt32(event.keyCode), modifiers: flags, label: label + keyName)
  }
}

enum Preferences {
  static var rows: Int {
    let count = UserDefaults.standard.integer(forKey: "visibleRows")
    return count > 0 ? count : 10
  }
  static func save(_ shortcut: Shortcut, rows: Int) {
    let defaults = UserDefaults.standard
    defaults.set(
      ["key": shortcut.key, "modifiers": shortcut.modifiers, "label": shortcut.label],
      forKey: "shortcut")
    defaults.set(rows, forKey: "visibleRows")
    defaults.synchronize()
  }
}

final class Settings: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
  private var window: NSWindow!
  private var shortcut = Shortcut.current
  private var monitor: Any?
  private let recorder = NSButton()
  private let count = NSTextField()
  private let hint = NSTextField(wrappingLabelWithString: "")
  private let stepper = NSStepper()
  private let saveButton = NSButton()

  func applicationDidFinishLaunching(_ notification: Notification) {
    let rect = NSRect(x: 0, y: 0, width: 414, height: 228)
    window = NSWindow(
      contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "RayPick Settings"
    window.isReleasedWhenClosed = false
    window.delegate = self
    let content = window.contentView!
    func label(_ title: String, _ y: CGFloat) {
      let field = NSTextField(labelWithString: title)
      field.frame = NSRect(x: 22, y: y, width: 150, height: 20)
      content.addSubview(field)
    }
    func button(_ control: NSButton, _ title: String, _ rect: NSRect, _ action: Selector) {
      control.title = title
      control.frame = rect
      control.bezelStyle = .rounded
      control.target = self
      control.action = action
      content.addSubview(control)
    }
    label("Keyboard shortcut", 181)
    button(
      recorder, shortcut.label, NSRect(x: 180, y: 173, width: 214, height: 34), #selector(record))
    recorder.setAccessibilityLabel("Record keyboard shortcut")
    label("Visible items", 134)
    count.frame = NSRect(x: 185, y: 131, width: 80, height: 25)
    count.delegate = self
    count.alignment = .center
    count.setAccessibilityLabel("Visible items")
    count.stringValue = String(Preferences.rows)
    content.addSubview(count)
    stepper.frame = NSRect(x: 268, y: 129, width: 21, height: 29)
    stepper.minValue = 1
    stepper.maxValue = Double(Int32.max)
    stepper.valueWraps = false
    stepper.integerValue = Preferences.rows
    stepper.target = self
    stepper.action = #selector(step)
    content.addSubview(stepper)
    let separator = NSBox(frame: NSRect(x: 22, y: 61, width: 370, height: 1))
    separator.boxType = .separator
    content.addSubview(separator)
    hint.frame = NSRect(x: 22, y: 72, width: 370, height: 44)
    hint.font = .systemFont(ofSize: 12)
    content.addSubview(hint)
    button(
      NSButton(), "Reset Defaults", NSRect(x: 15, y: 13, width: 135, height: 34), #selector(reset))
    let cancel = NSButton()
    button(cancel, "Cancel", NSRect(x: 212, y: 13, width: 91, height: 34), #selector(close))
    cancel.keyEquivalent = "\u{1b}"
    button(saveButton, "Save", NSRect(x: 302, y: 13, width: 96, height: 34), #selector(save))
    saveButton.keyEquivalent = "\r"
    normalHint()
    window.center()
    app.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(nil)
  }
  private func normalHint() {
    hint.textColor = .secondaryLabelColor
    hint.stringValue =
      "Click the shortcut to record a new one. The list fits as many items as your screen allows."
  }
  private func error(_ text: String) {
    hint.textColor = .systemRed
    hint.stringValue = text
  }
  func controlTextDidChange(_ obj: Notification) {
    if let rows = Int(count.stringValue), rows > 0 { stepper.integerValue = rows }
  }
  @objc private func step() {
    count.stringValue = String(stepper.integerValue)
  }
  private func stopRecording() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    saveButton.isEnabled = true
    recorder.title = shortcut.label
    normalHint()
  }
  @objc private func record() {
    if monitor != nil {
      stopRecording()
      return
    }
    recorder.title = "Press shortcut…"
    saveButton.isEnabled = false
    hint.textColor = .secondaryLabelColor
    hint.stringValue =
      "Press a key with Command, Option or Control, or use a function key. Escape cancels recording."
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.window.isKeyWindow else { return event }
      if event.keyCode == kVK_Escape {
        self.stopRecording()
        return nil
      }
      guard let candidate = Shortcut.recorded(event) else {
        self.error("Include Command, Option or Control, or press a function key.")
        return nil
      }
      guard let ref = candidate.register() else {
        self.error("That shortcut is in use. Try another combination.")
        return nil
      }
      UnregisterEventHotKey(ref)
      self.shortcut = candidate
      self.stopRecording()
      return nil
    }
  }
  @objc private func reset() {
    shortcut = .standard
    count.stringValue = "10"
    stepper.integerValue = 10
    stopRecording()
  }
  @objc private func save() {
    guard let rows = Int(count.stringValue.trimmingCharacters(in: .whitespaces)), rows > 0,
      rows <= Int32.max
    else {
      error("Enter a whole number of visible items greater than zero.")
      return
    }
    guard let ref = shortcut.register() else {
      error("That shortcut is already in use. Click it to record a different one.")
      return
    }
    UnregisterEventHotKey(ref)
    Preferences.save(shortcut, rows: rows)
    close()
  }
  @objc private func close() { window.close() }
  func windowDidResignKey(_ notification: Notification) { stopRecording() }
  func windowWillClose(_ notification: Notification) {
    stopRecording()
    app.terminate(nil)
  }
}
