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
    static func moveToTrash(_ items: [(url: URL, size: Int64)]) -> [TrashLogEntry] {
        let fm = FileManager.default
        return items.map { item in
            if let reason = SafetyGuard.protectionReason(for: item.url) {
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: "Skipped (\(reason))")
            }
            do {
                var resulting: NSURL?
                try fm.trashItem(at: item.url, resultingItemURL: &resulting)
                return TrashLogEntry(date: Date(), originalPath: item.url.path,
                                     trashedPath: (resulting as URL?)?.path, size: item.size, error: nil)
            } catch {
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: error.localizedDescription)
            }
        }
    }
}
