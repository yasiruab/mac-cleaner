import Foundation

/// Decides which paths the app is allowed to move to the Trash.
///
/// Rules:
/// - Only items inside your home folder can be trashed.
/// - Anything inside a protected folder (Documents, Desktop, iCloud Drive,
///   Mail, Photos libraries, app containers, ...) is never touched.
/// - Key folders themselves (home, ~/Library, ~/Downloads, ~/Library/Caches, ...)
///   can't be trashed, only things inside them.
/// - Nothing that *contains* a protected folder can be trashed.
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
        "Library/Application Support/MobileSync", // iPhone / iPad backups
        "Library/Application Support/AddressBook",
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
        "Library/Application Support",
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
