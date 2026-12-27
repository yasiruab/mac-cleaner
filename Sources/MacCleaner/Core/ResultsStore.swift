import Foundation

/// Saves the last Space Map scan and the last Cleanup measurement to
/// ~/Library/Application Support/Whiskling so they show again on launch.
enum ResultsStore {
    static let directory: URL = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Whiskling", isDirectory: true)
        // Before 1.0 the folder was called MacCleaner. Other apps may use that name too,
        // so only take it over when it holds Whiskling's own files.
        let old = support.appendingPathComponent("MacCleaner", isDirectory: true)
        if !fm.fileExists(atPath: dir.path),
           fm.fileExists(atPath: old.appendingPathComponent("last-scan.plist").path) {
            try? fm.moveItem(at: old, to: dir)
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var scanURL: URL { directory.appendingPathComponent("last-scan.plist") }
    static var cleanupURL: URL { directory.appendingPathComponent("last-cleanup.plist") }
    static var appsURL: URL { directory.appendingPathComponent("last-apps.plist") }
    static var appUsageURL: URL { directory.appendingPathComponent("app-usage.plist") }
    static var copiesURL: URL { directory.appendingPathComponent("last-copies.plist") }

    static func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(type, from: data)
    }

    // MARK: - Space Map scan

    /// Compact copy of a FileNode. Children's URLs are rebuilt from the
    /// parent's URL and `name`, so paths aren't stored over and over.
    struct SavedNode: Codable {
        /// Only set when the item isn't inside its parent on disk, like Apps in a home scan.
        var path: String?
        var name: String
        var isDirectory: Bool
        var isSynthetic: Bool
        var size: Int64
        var isUnreadable: Bool
        var children: [SavedNode]
    }

    struct SavedLargeFile: Codable {
        var path: String
        var size: Int64
        var modified: Date?
    }

    struct SavedScan: Codable {
        var version = 1
        var rootPath: String
        var scannedAt: Date
        var root: SavedNode
        var largeFiles: [SavedLargeFile]
    }

    /// Call on the main actor (reads the live tree); writes in the background.
    static func snapshot(root: FileNode, largeFiles: [LargeFile], scannedAt: Date) -> SavedScan {
        SavedScan(
            rootPath: root.url.path,
            scannedAt: scannedAt,
            root: save(root, under: nil),
            largeFiles: largeFiles.map { SavedLargeFile(path: $0.url.path, size: $0.size, modified: $0.modified) }
        )
    }

    static func write(_ scan: SavedScan) { write(scan, to: scanURL) }

    static func loadScan() -> (root: FileNode, largeFiles: [LargeFile], scannedAt: Date)? {
        guard let saved = read(SavedScan.self, from: scanURL), saved.version == 1 else { return nil }
        let rootURL = URL(fileURLWithPath: saved.rootPath, isDirectory: true)
        let root = restore(saved.root, url: rootURL, parent: nil)
        let large = saved.largeFiles.map {
            LargeFile(url: URL(fileURLWithPath: $0.path), size: $0.size, modified: $0.modified)
        }
        return (root, large, saved.scannedAt)
    }

    private static func save(_ node: FileNode, under parent: URL?) -> SavedNode {
        let isElsewhere = !node.isSynthetic && parent != nil && node.url.deletingLastPathComponent().path != parent?.path
        return SavedNode(
            path: isElsewhere ? node.url.path : nil,
            name: node.name,
            isDirectory: node.isDirectory,
            isSynthetic: node.isSynthetic,
            size: node.size,
            isUnreadable: node.isUnreadable,
            children: node.children.map { save($0, under: node.url) }
        )
    }

    private static func restore(_ saved: SavedNode, url: URL, parent: FileNode?) -> FileNode {
        let node = FileNode(url: url, name: saved.name, isDirectory: saved.isDirectory,
                            isSynthetic: saved.isSynthetic, size: saved.size)
        node.isUnreadable = saved.isUnreadable
        node.parent = parent
        node.children = saved.children.map { child in
            let childURL = child.isSynthetic
                ? url
                : child.path.map { URL(fileURLWithPath: $0, isDirectory: child.isDirectory) }
                ?? url.appendingPathComponent(child.name, isDirectory: child.isDirectory)
            return restore(child, url: childURL, parent: node)
        }
        return node
    }

    // MARK: - Apps

    static func saveApps(_ report: AppReport) { write(report, to: appsURL) }

    static func loadApps() -> AppReport? {
        guard var report = read(AppReport.self, from: appsURL), report.version == 1 else { return nil }
        // Skip any app that has since been removed.
        report.apps.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        return report
    }

    // MARK: - Cleanup

    struct SavedCleanupItem: Codable {
        var path: String
        var title: String
        var detail: String
        var size: Int64
    }

    struct SavedCleanup: Codable {
        var version = 1
        var measuredAt: Date
        var items: [String: [SavedCleanupItem]]
        var trashSize: Int64
    }

    static func saveCleanup(items: [CleanupCategoryID: [CleanupItem]], trashSize: Int64, measuredAt: Date) {
        var out: [String: [SavedCleanupItem]] = [:]
        for (key, list) in items {
            out[key.rawValue] = list.map {
                SavedCleanupItem(path: $0.url.path, title: $0.title, detail: $0.detail, size: $0.size)
            }
        }
        write(SavedCleanup(measuredAt: measuredAt, items: out, trashSize: trashSize), to: cleanupURL)
    }

    static func loadCleanup() -> (items: [CleanupCategoryID: [CleanupItem]], trashSize: Int64, measuredAt: Date)? {
        guard let saved = read(SavedCleanup.self, from: cleanupURL), saved.version == 1 else { return nil }
        var items: [CleanupCategoryID: [CleanupItem]] = [:]
        for (key, list) in saved.items {
            guard let category = CleanupCategoryID(rawValue: key) else { continue }
            // Skip anything that has since been removed outside the app.
            items[category] = list
                .filter { FileManager.default.fileExists(atPath: $0.path) }
                .map { CleanupItem(url: URL(fileURLWithPath: $0.path), title: $0.title, detail: $0.detail, size: $0.size) }
        }
        return (items, saved.trashSize, saved.measuredAt)
    }
}
