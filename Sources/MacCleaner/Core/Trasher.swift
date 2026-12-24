import Foundation

struct TrashLogEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    let date: Date
    let originalPath: String
    /// Where the item ended up in the Trash, if it moved.
    let trashedPath: String?
    let size: Int64
    let error: String?

    var succeeded: Bool { error == nil }
}

/// Moves items to the Trash. It never deletes anything permanently.
enum Trasher {
    /// An app's data only moves after the app itself has moved in the same batch.
    static func moveToTrash(_ items: [CleanupItem]) -> [TrashLogEntry] {
        let fm = FileManager.default
        var movedApps = Set<String>()
        return items.map { item in
            if case .appData(let appPath) = item.purpose, !movedApps.contains(appPath) {
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: "Kept, because the app couldn't be moved")
            }
            if let reason = SafetyGuard.protectionReason(for: item.url, as: item.purpose) {
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: "Skipped (\(reason))")
            }
            do {
                var resulting: NSURL?
                try fm.trashItem(at: item.url, resultingItemURL: &resulting)
                if item.purpose == .app { movedApps.insert(item.url.path) }
                return TrashLogEntry(date: Date(), originalPath: item.url.path,
                                     trashedPath: (resulting as URL?)?.path, size: item.size, error: nil)
            } catch {
                let message = item.purpose == .app
                    ? "macOS didn't allow it. Drag the app to the Trash in Finder instead. (\(error.localizedDescription))"
                    : error.localizedDescription
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: message)
            }
        }
    }
}
