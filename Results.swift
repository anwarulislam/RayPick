import Cocoa

// Raycast exposes a moving window of accessibility elements. Join successive
// windows by their shared elements, keeping a stable index for each result.
// This buffer belongs to a single search and dies with the picker process.
struct Results {
  private(set) var clips: [Clip] = []
  private(set) var live = 0..<0
  var pinnedCount: Int { clips.prefix { $0.isPinned == true }.count }

  mutating func reset(_ page: [Clip]) {
    clips = page
    live = page.indices
  }

  @discardableResult mutating func merge(_ page: [Clip]) -> Bool {
    guard !clips.isEmpty else {
      reset(page)
      return true
    }
    guard !page.isEmpty else { return false }
    var offset: Int?
    for i in page.indices {
      if let j = live.first(where: {
        CFEqual(clips[$0].row, page[i].row) && clips[$0].label == page[i].label
      }) {
        offset = j - i
        break
      }
    }
    guard let start = offset, clips.indices.contains(start) else { return false }
    let end = start + page.count
    var page = page
    // The overlapping rows carry the section across a missing leading header.
    for i in page.indices {
      if page[i].isPinned != nil { break }
      page[i].isPinned = clips[start].isPinned
    }
    clips.replaceSubrange(start..<min(end, clips.count), with: page)
    live = start..<end
    return true
  }

  func scroll(toward index: Int) -> Bool {
    guard !live.isEmpty else { return false }
    let edge = index < live.lowerBound ? live.lowerBound : live.upperBound - 1
    return clips[edge].row.press("AXScrollToVisible")
  }
}
