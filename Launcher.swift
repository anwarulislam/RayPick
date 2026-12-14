import Carbon
import Cocoa

// Only the shortcut and status button stay resident. The menu and picker run
// as short-lived instances of the same signed executable. Neither AppKit's
// menu cache nor decoded clipboard images need to be retained while idle.
final class Launcher: NSObject, NSApplicationDelegate {
  private var item: NSStatusItem!
  private var shortcut: EventHotKeyRef?
  private var session: Process?
  private var cancelPipe: Pipe?
  private var snapshot = Data()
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
      cancelPipe?.fileHandleForWriting.closeFile()
      return
    }
    guard AXIsProcessTrusted() else {
      update()
      requestAccess()
      return
    }
    run(["--picker"])
  }
  @objc private func menu() {
    if let session, session.isRunning && session.arguments?.first == "--settings" {
      NSRunningApplication(processIdentifier: session.processIdentifier)?.activate(options: [])
      return
    }
    if session?.isRunning == true {
      cancelPipe?.fileHandleForWriting.closeFile()
      return
    }
    guard let button = item.button, let window = button.window else { return }
    let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
    run(["--menu", String(Double(frame.minX)), String(Double(frame.minY - 4))])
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
      if !AXIsProcessTrusted() { snapshot.removeAll() }
      child.standardOutput = reply
      child.environment = ProcessInfo.processInfo.environment.merging(
        [Snapshot.sizeKey: String(snapshot.count)]) { _, new in new }
      pipe.fileHandleForWriting.write(snapshot)
    }
    child.terminationHandler = { [weak self] process in
      let received = reply?.fileHandleForReading.readDataToEndOfFile()
      DispatchQueue.main.async { [weak self] in
        guard let self, self.session === process else { return }
        self.session = nil
        self.cancelPipe = nil
        if let received, !received.isEmpty, received.count <= Snapshot.limit {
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
        switch choice {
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
    } catch {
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
