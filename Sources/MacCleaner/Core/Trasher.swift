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
                if item.purpose == .app, !fm.isWritableFile(atPath: item.url.path) {
                    resulting = try FinderTrash.move(item.url).map { $0 as NSURL }
                } else {
                    try fm.trashItem(at: item.url, resultingItemURL: &resulting)
                }
                if item.purpose == .app { movedApps.insert(item.url.path) }
                return TrashLogEntry(date: Date(), originalPath: item.url.path,
                                     trashedPath: (resulting as URL?)?.path, size: item.size, error: nil)
            } catch {
                return TrashLogEntry(date: Date(), originalPath: item.url.path, trashedPath: nil,
                                     size: item.size, error: error.localizedDescription)
            }
        }
    }
}

/// Asks Finder to move an app to the Trash.
///
/// macOS stops apps from changing each other, and App Store apps belong to the system, so
/// Whiskling can't move most apps itself. Finder can, and asks for a password when it needs
/// one. The first time, macOS asks whether Whiskling may control Finder.
enum FinderTrash {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// The path is passed as an argument, never pasted into the script.
    private static let script = """
    on run argv
        with timeout of 600 seconds
            tell application "Finder" to set moved to delete (POSIX file (item 1 of argv) as alias)
            try
                return POSIX path of (moved as alias)
            end try
        end timeout
        return ""
    end run
    """

    /// Returns where the app ended up, when Finder says. "delete" in Finder means moving to the Trash.
    static func move(_ url: URL) throws -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, url.path]
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let path = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        guard process.terminationStatus == 0, !FileManager.default.fileExists(atPath: url.path) else {
            if problem.contains("-1743") {
                throw Failure(errorDescription: "Whiskling isn't allowed to use Finder. Turn it on in System Settings, Privacy & Security, Automation, or drag the app to the Trash yourself.")
            }
            if problem.contains("-128") { throw Failure(errorDescription: "Cancelled") }
            throw Failure(errorDescription: "Finder couldn't move it. Try dragging the app to the Trash yourself.")
        }
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }
}
