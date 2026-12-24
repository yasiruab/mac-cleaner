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
    /// When the app last changed its own data, logs or settings. Older than macOS's
    /// record of use, which system updates can wipe.
    let lastActive: Date?
    /// True when `lastActive` could be too early: some data is private or unreachable, or only
    /// the settings file was found, which many apps rarely change.
    let activityIsMinimum: Bool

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

/// When an app was last used, without claiming more than the evidence shows.
struct AppUsage: Equatable {
    enum Evidence: Equatable {
        case openNow
        /// macOS recorded this use, or Whiskling saw the app open.
        case used(Date)
        /// Estimated from when the app last changed its own files.
        case active(Date, orLater: Bool)
        case unknown
    }

    let evidence: Evidence
    let isHardlyUsed: Bool

    /// An app only counts as hardly used after this long without use.
    static let idleDays = 90

    static func cutoff(_ now: Date = Date()) -> Date {
        Calendar.current.date(byAdding: .day, value: -idleDays, to: now) ?? now
    }

    static func of(_ app: InstalledApp, isRunning: Bool, now: Date = Date()) -> AppUsage {
        if isRunning { return AppUsage(evidence: .openNow, isHardlyUsed: false) }
        let cutoff = cutoff(now)
        if let used = app.lastUsed { return AppUsage(evidence: .used(used), isHardlyUsed: used < cutoff) }
        if let active = app.lastActive {
            // "Or later" means the app may well have been used since, so don't judge it.
            return AppUsage(evidence: .active(active, orLater: app.activityIsMinimum),
                            isHardlyUsed: active < cutoff && !app.activityIsMinimum)
        }
        return AppUsage(evidence: .unknown, isHardlyUsed: false)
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

    /// Where some apps leave signs of use, relative to the home folder. Not counted in sizes.
    private static let extraActivity: [String: [String]] = [
        "com.apple.dt.Xcode": ["Library/Developer/Xcode/UserData"],
        "org.jkiss.dbeaver.core.product": ["Library/DBeaverData"],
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

    static func measure(_ url: URL, usage: AppUsageStore.Saved, massTouched: [ClosedRange<Date>] = []) -> InstalledApp {
        let info = Bundle(url: url)?.infoDictionary
        let bundleID = info?["CFBundleIdentifier"] as? String
        let fileName = url.deletingPathExtension().lastPathComponent
        let bundleName = info?["CFBundleName"] as? String

        var supportSize: Int64 = 0
        var blocked = false
        var newest: Date?
        for folder in supportFolders(names: [bundleID, fileName, bundleName], bundleID: bundleID) {
            let result = folderSize(folder)
            supportSize += result.size
            blocked = blocked || result.blocked
            newest = later(newest, result.newest)
        }
        var signs = bundleID.flatMap { extraActivity[$0] } ?? []
        for name in [bundleID, fileName].compactMap({ $0 }) where isPlainName(name) {
            signs += ["Library/HTTPStorages/\(name)", "Library/WebKit/\(name)", "Library/Logs/\(name)"]
        }
        for path in signs {
            let folder = Paths.inHome(path)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            newest = later(newest, folderSize(folder).newest)
        }
        let settings = bundleID.flatMap(settingsDate).flatMap { date in
            massTouched.contains { $0.contains(date) } ? nil : date
        }

        let recorded = spotlightDate(url)
        let sandboxed = isSandboxed(url)
        let remembered = usage.lastSeen[bundleID ?? url.path]
        return InstalledApp(
            path: url.path,
            name: fileName,
            bundleID: bundleID,
            size: folderSize(url).size,
            supportSize: supportSize,
            supportBlocked: blocked,
            keepsDataPrivate: sandboxed,
            lastUsed: [recorded, remembered].compactMap { $0 }.max(),
            lastActive: later(newest, settings),
            activityIsMinimum: blocked || sandboxed || newest == nil
        )
    }

    // MARK: - Removal

    /// Everything to move to the Trash for `apps`: each app, then the data folders only it uses.
    static func removalItems(for apps: [InstalledApp]) -> [CleanupItem] {
        let removing = Set(apps.map(\.path))
        // Read the installed apps again, so an app added since the last measurement still counts.
        let others = findApps().filter { !removing.contains($0.path) }.map { url in
            (name: url.deletingPathExtension().lastPathComponent,
             folders: supportFolders(of: url).map { $0.path.lowercased() })
        }
        var seen = Set<String>()
        return apps.flatMap { app -> [CleanupItem] in
            let appItem = CleanupItem(url: app.url, title: app.name, size: app.size, purpose: .app)
            let data = supportFolders(of: app.url).compactMap { folder -> CleanupItem? in
                let path = folder.path.lowercased()
                guard seen.insert(path).inserted else { return nil }
                let owner = others.first { other in
                    other.folders.contains { $0 == path || $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }
                }
                let measured = folderSize(folder)
                let keep = appItem.isProtected ? "Its app is staying" : owner.map { "Also used by \($0.name)" }
                    ?? (measured.blocked ? "macOS won't let Whiskling read all of it" : nil)
                let kind = folder.path.contains("/Library/Caches/") ? "cache" : "data"
                return CleanupItem(url: folder, title: "\(app.name) \(kind)", size: measured.size,
                                   purpose: .appData(appPath: app.path), keepReason: keep)
            }
            return [appItem] + data
        }
    }

    private static func supportFolders(of app: URL) -> [URL] {
        let info = Bundle(url: app)?.infoDictionary
        let bundleID = info?["CFBundleIdentifier"] as? String
        return supportFolders(names: [bundleID, app.deletingPathExtension().lastPathComponent,
                                      info?["CFBundleName"] as? String], bundleID: bundleID)
    }

    private static func later(_ a: Date?, _ b: Date?) -> Date? { [a, b].compactMap { $0 }.max() }

    /// Names come from the app itself, so ignore any that would lead somewhere else.
    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/")
    }

    private static func settingsDate(_ bundleID: String) -> Date? {
        guard isPlainName(bundleID) else { return nil }
        let file = Paths.home.appendingPathComponent("Library/Preferences/\(bundleID).plist")
        return (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Short spells when macOS changed many apps' settings at once, as it does after an
    /// update. Those dates say nothing about use.
    static func massTouchedSpells(among apps: [URL]) -> [ClosedRange<Date>] {
        let dates = apps.compactMap { Bundle(url: $0)?.bundleIdentifier }.compactMap(settingsDate).sorted()
        let spell: TimeInterval = 300, enough = 4
        guard dates.count >= enough else { return [] }
        return (0...(dates.count - enough)).compactMap { i in
            let first = dates[i], last = dates[i + enough - 1]
            return last.timeIntervalSince(first) <= spell ? first...last : nil
        }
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
        var relative = names.compactMap { $0 }.filter(isPlainName)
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

    /// Space used on disk, whether macOS refused access to any of it, and the newest
    /// file date, leaving out updaters, which run without the app being used.
    /// Files with several hard links are counted once, as Finder and `du` do.
    static func folderSize(_ root: URL) -> (size: Int64, blocked: Bool, newest: Date?) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .linkCountKey, .fileResourceIdentifierKey, .contentModificationDateKey,
        ]
        var blocked = false
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in blocked = true; return true }
        ) else { return (0, true, nil) }

        let now = Date()
        var newest: Date?
        var total: Int64 = 0
        var linked = Set<AnyHashable>()
        for case let file as URL in enumerator {
            guard let v = try? file.resourceValues(forKeys: keys),
                  v.isDirectory != true, v.isSymbolicLink != true else { continue }
            if let changed = v.contentModificationDate, changed <= now, changed > newest ?? .distantPast,
               !isUpdaterFile(file, in: root) {
                newest = changed
            }
            if (v.linkCount ?? 1) > 1, let id = v.fileResourceIdentifier as? NSObject,
               !linked.insert(AnyHashable(id)).inserted { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return (total, blocked, newest)
    }

    private static func isUpdaterFile(_ file: URL, in root: URL) -> Bool {
        if file.lastPathComponent == ".DS_Store" { return true }
        let inside = file.path.dropFirst(root.path.count).lowercased()
        return ["shipit", "updat", "upgrade"].contains { inside.contains($0) }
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
