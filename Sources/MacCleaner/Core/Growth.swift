import Foundation

/// A folder or file in a saved scan summary. Children match between scans by `key`.
struct SizeNode: Codable {
    /// The item's name, or its full path when it isn't inside its parent on disk,
    /// like Apps in a home scan.
    var key: String
    var size: Int64
    /// macOS wouldn't let this scan read the folder, so its size isn't known.
    var isBlocked = false
    var children: [SizeNode] = []

    func path(in parent: String) -> String {
        if key.hasPrefix("/") { return key }
        return parent == "/" ? "/" + key : parent + "/" + key
    }
}

/// What changed between two scans of the same folder.
struct GrowthReport {
    struct Change: Identifiable {
        /// Full paths from just below the scanned folder down to the item itself.
        let trail: [String]
        /// Nil when the item was missing, or too small to be saved, in that scan.
        let before: Int64?
        let after: Int64?
        let delta: Int64
        /// The one place inside the item where most of the change happened.
        let mostlyIn: String?

        var id: String { path }
        var path: String { trail.last ?? "" }
        var parentPath: String? { trail.dropLast().last }
    }

    /// Biggest first.
    var grew: [Change] = []
    var shrank: [Change] = []
    /// Change in the whole scanned folder, including items too small to list.
    var total: Int64 = 0
    /// Folders only one of the scans could read. They're left out, because
    /// their files appearing or disappearing says nothing about growth.
    var skipped = 0

    var unlisted: Int64 { total - (grew + shrank).reduce(0) { $0 + $1.delta } }
}

/// Compares the sizes saved from two scans.
enum GrowthTracker {
    /// Items smaller than this aren't saved, to keep the summaries small.
    static let savedFloor: Int64 = 5_000_000
    /// Changes smaller than this are only counted in the total.
    static let shownFloor: Int64 = 50_000_000

    // MARK: - Summary of one scan

    static func summary(of root: FileNode) -> SizeNode {
        // Groups that aren't real folders, like "System and hidden", are worked out from
        // the rest of the disk and move for reasons of their own, so they don't count.
        let groups = root.children.filter { $0.isSynthetic && $0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
        var node = SizeNode(key: root.url.path, size: root.size - groups, isBlocked: root.isUnreadable)
        node.children = root.children.compactMap { summary(of: $0, in: root) }
        return node
    }

    private static func summary(of node: FileNode, in parent: FileNode) -> SizeNode? {
        if node.isSynthetic { return nil }
        let children = node.children.compactMap { summary(of: $0, in: node) }
        // Blocked folders are kept whatever their size, with the folders leading to
        // them, so that a later scan that can read them isn't mistaken for growth.
        guard node.size >= savedFloor || node.isUnreadable || !children.isEmpty else { return nil }
        let isElsewhere = node.url.deletingLastPathComponent().path != parent.url.path
        return SizeNode(key: isElsewhere ? node.url.path : node.name,
                        size: node.size, isBlocked: node.isUnreadable, children: children)
    }

    // MARK: - Comparing

    static func compare(_ old: SizeNode, _ new: SizeNode, home: String = Paths.home.path) -> GrowthReport {
        var report = GrowthReport()
        let hidden = accessDifference(old, new)
        report.total = new.size - old.size - hidden.bytes
        report.skipped = hidden.folders
        var changes: [GrowthReport.Change] = []
        collect(old, new, path: new.key, trail: [], home: home, into: &changes)
        report.grew = changes.filter { $0.delta > 0 }.sorted { $0.delta > $1.delta }
        report.shrank = changes.filter { $0.delta < 0 }.sorted { $0.delta < $1.delta }
        return report
    }

    /// Lists what changed inside a folder that only groups other things.
    private static func collect(_ old: SizeNode, _ new: SizeNode, path: String, trail: [String],
                                home: String, into changes: inout [GrowthReport.Change]) {
        for (before, after) in pairs(old, new) {
            guard let childPath = (after ?? before)?.path(in: path) else { continue }
            let childTrail = trail + [childPath]
            if let before, let after, !before.isBlocked, !after.isBlocked, isGroup(childPath, home: home) {
                collect(before, after, path: childPath, trail: childTrail, home: home, into: &changes)
                continue
            }
            let delta = change(before, after)
            guard abs(delta) >= shownFloor else { continue }
            changes.append(.init(trail: childTrail, before: before?.size, after: after?.size, delta: delta,
                                 mostlyIn: mainCause(before, after, delta: delta)))
        }
    }

    /// Folders that group unrelated things. Growth is reported for what's inside them:
    /// "Claude grew 3 GB" says more than "App data grew 3 GB".
    private static func isGroup(_ path: String, home: String) -> Bool {
        if ["/Applications", "/Users", "/Library", "/private", "/private/var", "/opt", home].contains(path) { return true }
        guard path.hasPrefix(home + "/") else { return false }
        return groupsInHome.contains(String(path.dropFirst(home.count + 1)))
    }

    private static let groupsInHome: Set<String> = [
        "Applications", "Desktop", "Development", "Documents", "Downloads", "Movies", "Music", "Pictures",
        "Library", "Library/Application Support", "Library/Caches", "Library/Containers",
        "Library/Group Containers", "Library/Developer", "Library/Developer/Xcode",
    ]

    private static func change(_ before: SizeNode?, _ after: SizeNode?) -> Int64 {
        guard let before, let after else { return (after?.size ?? 0) - (before?.size ?? 0) }
        return after.size - before.size - accessDifference(before, after).bytes
    }

    /// The part of a size change that only comes from macOS allowing one scan, but not
    /// the other, to read a folder.
    private static func accessDifference(_ old: SizeNode, _ new: SizeNode) -> (bytes: Int64, folders: Int) {
        if old.isBlocked != new.isBlocked { return (new.size - old.size, 1) }
        var bytes: Int64 = 0
        var folders = 0
        for case let (before?, after?) in pairs(old, new) {
            let inner = accessDifference(before, after)
            bytes += inner.bytes
            folders += inner.folders
        }
        return (bytes, folders)
    }

    /// Follows the change down for as long as one item explains most of it.
    private static func mainCause(_ before: SizeNode?, _ after: SizeNode?, delta: Int64) -> String? {
        guard var old = before, var new = after else { return nil }
        var names: [String] = []
        while names.count < 3 {
            guard let main = pairs(old, new).max(by: { abs(change($0.0, $0.1)) < abs(change($1.0, $1.1)) }) else { break }
            let part = change(main.0, main.1)
            guard (part > 0) == (delta > 0), abs(part) * 10 >= abs(delta) * 7,
                  let name = (main.1 ?? main.0)?.key else { break }
            names.append(name)
            guard let nextOld = main.0, let nextNew = main.1 else { break }
            (old, new) = (nextOld, nextNew)
        }
        return names.isEmpty ? nil : names.joined(separator: "/")
    }

    private static func pairs(_ old: SizeNode, _ new: SizeNode) -> [(SizeNode?, SizeNode?)] {
        var remaining = Dictionary(old.children.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [(SizeNode?, SizeNode?)] = new.children.map { (remaining.removeValue(forKey: $0.key), $0) }
        result += remaining.values.map { ($0, nil) }
        return result
    }
}

// MARK: - Saved scans

/// One earlier scan that later ones can be compared with.
struct ScanRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    let rootPath: String
    let scannedAt: Date
    /// Home scans count /Applications too, but older ones didn't.
    let includesApps: Bool
    /// Free disk space at the time, when it was recorded.
    let free: Int64?
}

/// Keeps a small summary of each scan in ~/Library/Application Support/MacCleaner/scans.
struct ScanArchive {
    let directory: URL

    private var indexURL: URL { directory.appendingPathComponent("index.plist") }
    private func url(for record: ScanRecord) -> URL {
        directory.appendingPathComponent(record.id.uuidString + ".plist")
    }

    func records() -> [ScanRecord] { ResultsStore.read([ScanRecord].self, from: indexURL) ?? [] }

    func summary(for record: ScanRecord) -> SizeNode? { ResultsStore.read(SizeNode.self, from: url(for: record)) }

    func save(_ summary: SizeNode, for record: ScanRecord) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ResultsStore.write(summary, to: url(for: record))
    }

    /// Writes the list of scans and deletes summaries that are no longer on it.
    func saveIndex(_ records: [ScanRecord]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ResultsStore.write(records, to: indexURL)
        let known = Set(records.map { url(for: $0).lastPathComponent } + [indexURL.lastPathComponent])
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "plist" && !known.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Every scan from the last week, then one a day for 90 days. The five newest
    /// scans of each folder always stay, however old they are.
    static func thinned(_ records: [ScanRecord], now: Date = Date(), calendar: Calendar = .current) -> [ScanRecord] {
        var kept: [ScanRecord] = []
        for (_, scans) in Dictionary(grouping: records, by: \.rootPath) {
            var days: Set<Date> = []
            for (index, scan) in scans.sorted(by: { $0.scannedAt > $1.scannedAt }).enumerated() {
                let age = now.timeIntervalSince(scan.scannedAt) / 86_400
                let isNewestOfDay = days.insert(calendar.startOfDay(for: scan.scannedAt)).inserted
                if index < 5 || age < 7 || (age < 90 && isNewestOfDay) { kept.append(scan) }
            }
        }
        return kept.sorted { $0.scannedAt > $1.scannedAt }
    }
}
