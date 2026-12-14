import Cocoa
import CryptoKit

// Display data only. Cached rows have no Accessibility handles and can never
// be used as a paste source.
struct PickerRow: Codable, Equatable {
  let label: String
  let image: URL?
  let pinned: Bool
  private let digest: Data?

  init(_ clip: Clip, compact: Bool = false) {
    image = clip.image
    pinned = clip.isPinned == true
    if compact && clip.label.utf8.count > 240 {
      label = String(clip.label.unicodeScalars.prefix(96)) + "…"
      digest = Data(SHA256.hash(data: Data(clip.label.utf8)))
    } else {
      label = clip.label
      digest = nil
    }
  }

  func uniqueMatch(in clips: [Clip]) -> Int? {
    var match: Int?
    for i in clips.indices where clips[i].image == image && (clips[i].isPinned == true) == pinned {
      guard self == PickerRow(clips[i], compact: true) else { continue }
      if match != nil { return nil }
      match = i
    }
    return match
  }
}

struct Snapshot: Codable, Equatable {
  let items: [PickerRow]
  let pinCount: Int

  init(_ clips: [Clip]) {
    let n = clips.prefix { $0.isPinned == true }.count
    pinCount = n
    items = clips.dropFirst(n == clips.count ? 0 : n).prefix(10).map {
      PickerRow($0, compact: true)
    }
  }

  // One bounded message each way over private pipes. Only the byte count
  // travels in the environment. No history file or user defaults are used.
  static let sizeKey = "RAYPICK_SNAPSHOT_BYTES"
  static let limit = 8192
  static var inputSize: Int? {
    guard let raw = ProcessInfo.processInfo.environment[sizeKey], let n = Int(raw),
      (0...limit).contains(n)
    else { return nil }
    return n
  }
  func encoded() -> Data? {
    guard let data = try? PropertyListEncoder().encode(self), data.count <= Self.limit else {
      return nil
    }
    return data
  }
  static func read() -> Snapshot? {
    guard let n = inputSize, n > 0,
      let snapshot = try? PropertyListDecoder().decode(
        Snapshot.self, from: FileHandle.standardInput.readData(ofLength: n)),
      !snapshot.items.isEmpty, snapshot.items.count <= 10
    else { return nil }
    return snapshot
  }
}
