import AppKit
import CoreServices
import Foundation
import Security

/// An installed app, how much space it takes and when it was last used.
struct InstalledApp: Identifiable, Hashable, Codable {
    let path: String
    let name: String
    let bundleID: String?
    /// The app itself.
    let size: Int64
    /// Its Application Support and Caches folders, where they could be found and read.
    let supportSize: Int64
    /// True when macOS refused access to some of that data, so `supportSize` is too low.
    let supportBlocked: Bool
    /// True for sandboxed apps (most App Store ones). Their data is in ~/Library/Containers,
    /// which Whiskling doesn't read.
    let keepsDataPrivate: Bool
    /// nil means nothing was recorded, not that the app was never used.
    let lastUsed: Date?

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var totalSize: Int64 { size + supportSize }
}

struct AppReport: Codable {
    var version = 1
    var apps: [InstalledApp]
    /// The earliest app use macOS still has on record. macOS updates can reset this.
    var historyStart: Date?
    var measuredAt: Date
}

/// When an app was last used, in words that don't claim more than macOS knows.
enum AppUsage: Equatable {
    case openNow
    case lastUsed(Date)
    case hardlyUsed(since: Date)
    case noneRecorded(since: Date?)

    /// An app only counts as hardly used after this long without a recorded use.
    static let idleDays = 90

    static func of(_ app: InstalledApp, isRunning: Bool, historyStart: Date?, now: Date = Date()) -> AppUsage {
        if isRunning { return .openNow }
        let cutoff = Calendar.current.date(byAdding: .day, value: -idleDays, to: now) ?? now
        if let used = app.lastUsed {
            return used < cutoff ? .hardlyUsed(since: used) : .lastUsed(used)
        }
        // With no recorded use, the history itself has to be long enough to mean something.
        if let historyStart, historyStart < cutoff { return .hardlyUsed(since: historyStart) }
        return .noneRecorded(since: historyStart)
    }
}

/// Finds installed apps and measures them.
///
/// Works without Full Disk Access. It never looks in ~/Library/Containers or
/// ~/Library/Group Containers: reading those makes macOS ask for permission,
/// and that permission is forgotten every time the app quits.
enum AppInventory {
    /// Apps that keep their data under a folder that isn't their name or bundle identifier.
    /// Relative to both ~/Library/Application Support and ~/Library/Caches. A trailing
    /// "*" matches any ending, for apps that put their version in the folder's name.
    private static let extraFolders: [String: [String]] = [
        "com.google.Chrome": ["Google/Chrome"],
        "com.microsoft.VSCode": ["Code"],
        "com.google.android.studio": ["Google/AndroidStudio*"],
        "com.electron.realtimeboard": ["RealtimeBoard"],
        "com.brave.Browser": ["BraveSoftware/Brave-Browser"],
        "com.openai.codex": ["Codex"],
        "org.torproject.torbrowser": ["TorBrowser-Data"],
    ]

    /// Apps in /Applications and ~/Applications, including one level of subfolders.
    /// Links are skipped, which leaves out Safari: it's part of macOS.
    static func findApps() -> [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true), Paths.inHome("Applications")]
            .flatMap { apps(in: $0, descend: true) }
    }

    private static func apps(in folder: URL, descend: Bool) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.flatMap { item -> [URL] in
            guard let v = try? item.resourceValues(forKeys: Set(keys)),
                  v.isDirectory == true, v.isSymbolicLink != true else { return [] }
            if item.pathExtension.lowercased() == "app" { return [item] }
            return descend ? apps(in: item, descend: false) : []
        }
    }

    static func measure(_ url: URL, usage: AppUsageStore.Saved) -> InstalledApp {
        let info = Bundle(url: url)?.infoDictionary
        let bundleID = info?["CFBundleIdentifier"] as? String
        let fileName = url.deletingPathExtension().lastPathComponent
        let bundleName = info?["CFBundleName"] as? String

        var supportSize: Int64 = 0
        var blocked = false
        for folder in supportFolders(names: [bundleID, fileName, bundleName], bundleID: bundleID) {
            let result = folderSize(folder)
            supportSize += result.size
            blocked = blocked || result.blocked
        }

        let recorded = spotlightDate(url)
        let remembered = usage.lastSeen[bundleID ?? url.path]
        return InstalledApp(
            path: url.path,
            name: fileName,
            bundleID: bundleID,
            size: folderSize(url).size,
            supportSize: supportSize,
            supportBlocked: blocked,
            keepsDataPrivate: isSandboxed(url),
            lastUsed: [recorded, remembered].compactMap { $0 }.max()
        )
    }

    /// Reads the app's own signature, so it needs no access to the app's data.
    private static func isSandboxed(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let details = info as? [String: Any],
              let entitlements = details[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return false }
        return entitlements["com.apple.security.app-sandbox"] as? Bool ?? false
    }

    /// Existing data folders for an app, without repeats.
    private static func supportFolders(names: [String?], bundleID: String?) -> [URL] {
        // Names come from the app itself, so ignore any that would lead somewhere else.
        var relative = names.compactMap { $0 }.filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") }
        relative += bundleID.flatMap { extraFolders[$0] } ?? []

        var seen = Set<String>()
        var folders: [URL] = []
        for base in ["Library/Application Support", "Library/Caches"] {
            for url in relative.flatMap({ matches($0, in: Paths.inHome(base)) }) {
                // The disk usually ignores upper and lower case, so "Code" and "code" are one folder.
                guard seen.insert(url.path.lowercased()).inserted,
                      FileManager.default.fileExists(atPath: url.path) else { continue }
                folders.append(url)
            }
        }
        return folders
    }

    private static func matches(_ name: String, in base: URL) -> [URL] {
        let url = base.appendingPathComponent(name, isDirectory: true)
        guard name.hasSuffix("*") else { return [url] }
        let parent = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent.dropLast()
        let items = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return items.filter { $0.hasPrefix(prefix) }.map { parent.appendingPathComponent($0, isDirectory: true) }
    }

    /// Space used on disk, and whether macOS refused access to any of it.
    /// Files with several hard links are counted once, as Finder and `du` do.
    static func folderSize(_ root: URL) -> (size: Int64, blocked: Bool) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .linkCountKey, .fileResourceIdentifierKey,
        ]
        var blocked = false
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in blocked = true; return true }
        ) else { return (0, true) }

        var total: Int64 = 0
        var linked = Set<AnyHashable>()
        for case let file as URL in enumerator {
            guard let v = try? file.resourceValues(forKeys: keys),
                  v.isDirectory != true, v.isSymbolicLink != true else { continue }
            if (v.linkCount ?? 1) > 1, let id = v.fileResourceIdentifier as? NSObject,
               !linked.insert(AnyHashable(id)).inserted { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return (total, blocked)
    }

    // MARK: - Usage dates (Spotlight, the same source as Finder's "Last opened")

    private static func spotlightDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// The earliest day any app, including the ones built into macOS, has a recorded use.
    static func earliestRecordedUse(among apps: [URL]) -> Date? {
        let system = AppInventory.apps(
            in: URL(fileURLWithPath: "/System/Applications", isDirectory: true), descend: true)
        return (apps + system).flatMap { url -> [Date] in
            guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return [] }
            let days = MDItemCopyAttribute(item, "kMDItemUsedDates" as CFString) as? [Date] ?? []
            let last = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            return days + [last].compactMap { $0 }
        }.min()
    }
}

/// Remembers when Whiskling itself last saw each app in use. macOS can lose its
/// own dates in an update, and doesn't refresh them while an app stays open.
enum AppUsageStore {
    struct Saved: Codable {
        var version = 1
        /// Keyed by bundle identifier, or path for apps without one.
        var lastSeen: [String: Date] = [:]
    }

    static func load() -> Saved {
        guard let saved = ResultsStore.read(Saved.self, from: ResultsStore.appUsageURL),
              saved.version == 1 else { return Saved() }
        return saved
    }

    static func save(_ saved: Saved) { ResultsStore.write(saved, to: ResultsStore.appUsageURL) }
}
