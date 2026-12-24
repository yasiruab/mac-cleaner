import AppKit

/// Decides which paths the app is allowed to move to the Trash.
///
/// Rules:
/// - Only items inside your home folder can be trashed.
/// - Anything inside a protected folder (Documents, Desktop, iCloud Drive,
///   Mail, Photos libraries, app containers, ...) is never touched.
/// - Key folders themselves (home, ~/Library, ~/Downloads, ~/Library/Caches, ...)
///   can't be trashed, only things inside them.
/// - Nothing that *contains* a protected folder can be trashed.
///
/// Removing an app from the Apps screen follows its own, narrower rules: see `Purpose`.
enum SafetyGuard {
    /// Everything inside these is off limits.
    static let protectedSubtrees: [String] = [
        "Documents",
        "Desktop",
        "Pictures/Photos Library.photoslibrary",
        "Library/Mobile Documents",            // iCloud Drive
        "Library/CloudStorage",                // Dropbox, OneDrive, Google Drive
        "Library/Mail",
        "Library/Messages",
        "Library/Keychains",
        "Library/Containers",
        "Library/Group Containers",
        "Library/Preferences",
        "Library/Accounts",
        "Library/Application Support",         // apps' own data: removing it can break the app
        "Library/Calendars",
        "Library/Safari",
        ".ssh",
        ".gnupg",
    ]

    /// These exact folders can't be trashed, but their contents can.
    static let protectedFolders: [String] = [
        "",
        "Library",
        "Library/Caches",
        "Library/Logs",
        "Library/Developer",
        "Library/Developer/Xcode",
        "Library/Developer/Xcode/DerivedData",
        "Library/Developer/Xcode/Archives",
        "Downloads",
        "Movies",
        "Music",
        "Pictures",
        "Applications",
        ".Trash",
    ]

    enum Purpose: Hashable {
        /// Any file or folder: the general rules apply.
        case file
        /// An app the user chose to remove. Only .app bundles in an Applications folder pass.
        case app
        /// The data of the app at `appPath`. Only that app's own folder in
        /// ~/Library/Application Support or ~/Library/Caches passes.
        case appData(appPath: String)
    }

    static func protectionReason(for url: URL, as purpose: Purpose) -> String? {
        switch purpose {
        case .file: protectionReason(for: url)
        case .app: appProtectionReason(for: url)
        case .appData: appDataProtectionReason(for: url)
        }
    }

    private static func appProtectionReason(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        guard url.canonicalPath == path, url.pathExtension.lowercased() == "app" else { return "Not an app" }
        let folders = ["/Applications", Paths.home.canonicalPath + "/Applications"]
        let parent = url.standardizedFileURL.deletingLastPathComponent()
        guard parent.pathExtension.lowercased() != "app",
              folders.contains(parent.path) || folders.contains(parent.deletingLastPathComponent().path) else {
            return "Outside the Applications folders"
        }
        if path == Bundle.main.bundleURL.standardizedFileURL.path { return "This is Whiskling" }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.standardizedFileURL.path == path }) {
            return "Open now, so quit it first"
        }
        // Mostly App Store apps, which belong to the system. Finder can ask for a password; Whiskling can't.
        if !FileManager.default.isWritableFile(atPath: path) { return "Only Finder can remove this one" }
        return nil
    }

    /// macOS's own folders in ~/Library that don't start with "com.apple.".
    private static let systemDataFolders: Set<String> = [
        "addressbook", "apple", "callhistorydb", "callhistorytransactions", "clouddocs", "crashreporter",
        "differentialprivacy", "dock", "facetime", "fileprovider", "icloud", "icdd", "knowledge",
        "maccleaner", "mobilesync", "syncservices",
    ]

    private static func appDataProtectionReason(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        guard url.canonicalPath == path else { return "A link to somewhere else" }
        for base in ["Library/Application Support", "Library/Caches"] {
            let prefix = Paths.home.canonicalPath + "/" + base + "/"
            guard path.hasPrefix(prefix) else { continue }
            let parts = path.dropFirst(prefix.count).split(separator: "/")
            guard let first = parts.first?.lowercased(), parts.count <= 2 else { return "Too deep to be an app's folder" }
            if first.hasPrefix("com.apple.") || systemDataFolders.contains(first) { return "Belongs to macOS" }
            return nil
        }
        return "Not an app's data folder"
    }

    /// Returns why `url` must not be trashed, or nil if it is allowed.
    static func protectionReason(for url: URL) -> String? {
        let home = Paths.home.canonicalPath
        let path = url.canonicalPath

        guard path.hasPrefix(home + "/") else { return "Outside your home folder" }

        if path.contains(".photoslibrary") { return "Photos library" }

        for rel in protectedSubtrees {
            let p = home + "/" + rel
            if path == p || path.hasPrefix(p + "/") { return "Protected: ~/\(rel)" }
            if p.hasPrefix(path + "/") { return "Contains protected ~/\(rel)" }
        }
        for rel in protectedFolders {
            let p = rel.isEmpty ? home : home + "/" + rel
            if path == p { return "Key system folder" }
            if p.hasPrefix(path + "/") { return "Contains key folder" }
        }
        if path.hasPrefix(home + "/.Trash/") { return "Already in the Trash" }
        return nil
    }

    static func isAllowed(_ url: URL) -> Bool { protectionReason(for: url) == nil }
}
