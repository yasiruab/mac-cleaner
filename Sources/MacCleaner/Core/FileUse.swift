import CoreServices
import Foundation

/// When a file last showed any sign of use, without claiming more than the evidence shows.
///
/// macOS only records an opening for some files, and an update can wipe that record,
/// so a missing date never means "never opened". Those files are judged by when they
/// were last changed or put in their folder instead.
struct FileUse: Equatable, Sendable {
    /// Finder's "Last opened" date. nil means nothing is recorded.
    let opened: Date?
    /// The latest of when the file was made, changed, or added to its folder.
    let touched: Date?
    /// False for files that belong to an app, a tool or macOS. Those are often read without
    /// being "opened", so they are never called unopened.
    let isPersonal: Bool

    var lastSign: Date? { [opened, touched].compactMap { $0 }.max() }

    func isUnopened(forDays days: Int, now: Date = Date()) -> Bool {
        guard isPersonal, let lastSign,
              let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: now) else { return false }
        return lastSign < cutoff
    }

    static func read(_ url: URL, places: FilePlaces) -> FileUse {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey]
        let values = try? url.resourceValues(forKeys: keys)
        let dates = [values?.contentModificationDate, values?.creationDate, values?.addedToDirectoryDate]
        return FileUse(
            opened: openedDate(url),
            touched: dates.compactMap { $0 }.max(),
            isPersonal: places.kind(of: url) != .managed
        )
    }

    private static func openedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

/// Tells a person's own files from the ones apps and tools look after.
/// Remembers folders it has seen, so use one instance per run, on one thread.
final class FilePlaces {
    enum Kind {
        case personal
        /// Inside a Git project, where a second copy is usually there on purpose.
        case project
        /// Inside ~/Library, a hidden folder, an app, a photo library or similar.
        case managed
    }

    private static let systemFolders: Set<String> = [
        "/Applications", "/Library", "/System", "/bin", "/cores", "/dev", "/etc", "/opt",
        "/private", "/sbin", "/tmp", "/usr", "/var",
    ]
    private static let toolFolders: Set<String> = ["node_modules", "Pods", "DerivedData", "venv", "__pycache__"]

    private let home = Paths.home.path
    private var seen: [String: Kind] = [:]

    func kind(of file: URL) -> Kind {
        if file.lastPathComponent.hasPrefix(".") { return .managed }
        return kind(ofFolder: file.deletingLastPathComponent())
    }

    private func kind(ofFolder folder: URL) -> Kind {
        let path = folder.path
        if path == home || path == "/" || path.isEmpty { return .personal }
        if let known = seen[path] { return known }
        let kind = findKind(folder, path: path)
        seen[path] = kind
        return kind
    }

    private func findKind(_ folder: URL, path: String) -> Kind {
        if Self.isManagedByName(path: path, home: home) { return .managed }
        let parent = kind(ofFolder: folder.deletingLastPathComponent())
        if parent == .managed { return .managed }
        // Photo libraries, app bundles and so on look like one file in Finder.
        if !folder.pathExtension.isEmpty,
           (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return .managed }
        let has = { FileManager.default.fileExists(atPath: path + "/" + $0) }
        // Git's own store, when it isn't in a hidden .git folder. Losing one file breaks it.
        if has("objects") && has("refs") && has("HEAD") { return .managed }
        if parent == .project || has(".git") { return .project }
        return .personal
    }

    /// The part that needs no disk access, for skipping whole folders early.
    static func isManagedByName(path: String, home: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name.hasPrefix(".") || toolFolders.contains(name)
            || path == home + "/Library" || systemFolders.contains(path)
    }
}
