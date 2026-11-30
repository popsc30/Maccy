import AppKit.NSPasteboard
import Foundation
import SwiftData

@MainActor
class Storage {
  static let shared = Storage()

  var container: ModelContainer
  var context: ModelContext { container.mainContext }
  var size: String {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).allValues.first?.value as? Int64, size > 1 else {
      return ""
    }

    return ByteCountFormatter().string(fromByteCount: size)
  }

  private let url = URL.applicationSupportDirectory.appending(path: "Maccy/Storage.sqlite")

  init() {
    var config = ModelConfiguration(url: url)

    #if DEBUG
    if AppDelegate.isTesting {
      config = ModelConfiguration(isStoredInMemoryOnly: true)
    }
    #endif

    do {
      container = try ModelContainer(for: HistoryItem.self, configurations: config)
    } catch let error {
      fatalError("Cannot load database: \(error.localizedDescription).")
    }
  }

  // Older versions bulk-deleted history items without their contents. Such contents
  // still reference the deleted item, so they don't match `item == nil` and have to be
  // found by comparing against the contents of the items that still exist.
  func cleanupOrphanedContents() throws -> Int {
    let items = try context.fetch(FetchDescriptor<HistoryItem>())
    let liveIDs = Set(items.flatMap { $0.contents.map(\.persistentModelID) })

    var descriptor = FetchDescriptor<HistoryItemContent>()
    descriptor.propertiesToFetch = [\.type]
    let orphanedIDs = try context.fetch(descriptor)
      .map(\.persistentModelID)
      .filter { !liveIDs.contains($0) }
    guard !orphanedIDs.isEmpty else {
      return 0
    }

    // Keep the number of bound SQL variables low.
    for start in stride(from: 0, to: orphanedIDs.count, by: 500) {
      let batch = Array(orphanedIDs[start..<min(start + 500, orphanedIDs.count)])
      try context.delete(
        model: HistoryItemContent.self,
        where: #Predicate { batch.contains($0.persistentModelID) }
      )
    }
    context.processPendingChanges()
    try context.save()

    return orphanedIDs.count
  }

  func removeUnpersistableContents() throws -> Int {
    let contents = try context.fetch(FetchDescriptor<HistoryItemContent>())
    let unwanted = contents.filter {
      !Clipboard.shared.isPersistable(NSPasteboard.PasteboardType($0.type))
    }

    guard !unwanted.isEmpty else {
      return 0
    }

    unwanted.forEach(context.delete)
    context.processPendingChanges()
    try context.save()

    return unwanted.count
  }

  // Titles stored before the sanitization in `HistoryItem.generateTitle()` may
  // contain scalars that hang CoreText on macOS 26. Such an item makes Maccy
  // spin at 100% CPU on every launch without ever drawing its window, so the
  // store has to be healed before the history is first rendered.
  // See https://github.com/p0deje/Maccy/issues/1520.
  func sanitizeTitles() throws -> Int {
    let items = try context.fetch(FetchDescriptor<HistoryItem>())
    var count = 0

    for item in items where item.title.containsScalarsUnsafeForTitleLayout {
      item.title = item.title.removingScalarsUnsafeForTitleLayout()
      count += 1
    }

    guard count > 0 else {
      return 0
    }

    context.processPendingChanges()
    try context.save()

    return count
  }
}
