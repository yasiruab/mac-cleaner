import Foundation

/// Plain-English names and one-line explanations for folders people
/// commonly find in their home folder, so the Space Map reads naturally.
enum FriendlyNames {
    private static let titles: [String: String] = [
        ".Trash": "Trash",
        "Application Support": "App data",
        "Mobile Documents": "iCloud Drive",
        "MobileSync": "iPhone and iPad backups",
        "CloudStorage": "Cloud storage (Dropbox, Google Drive…)",
    ]

    private static let details: [String: String] = [
        "Library": "App data, caches and settings",
        "Applications": "Apps installed just for you (most apps live in the main Applications folder)",
        "Documents": "Your documents",
        "Desktop": "Files on your desktop",
        "Downloads": "Things you've downloaded",
        "Pictures": "Photos and images",
        "Movies": "Videos",
        "Music": "Music and audio",
        "Public": "Files shared with other users",
        "Development": "Your code projects",
        ".Trash": "Items waiting to be permanently deleted",
        "Caches": "Temporary files apps rebuild when needed",
        "Logs": "App diagnostic logs",
        "Developer": "Xcode builds and iPhone simulators",
        "DerivedData": "Xcode build files, safe to remove",
        "CoreSimulator": "iPhone and iPad simulators",
        "Containers": "Data for App Store apps",
        "Group Containers": "Data shared between apps",
        "Application Support": "Files your apps keep, such as chats and downloads",
        "Mobile Documents": "Files stored in iCloud Drive",
        "Messages": "Messages history and attachments",
        "Mail": "Mail messages and attachments",
        "MobileSync": "Backups of your devices kept on this Mac",
        ".gradle": "Android / Java build cache",
        ".android": "Android tools and emulators",
        ".npm": "JavaScript package cache",
        ".bun": "Bun JavaScript tools",
        ".pub-cache": "Flutter / Dart package cache",
        ".dartServer": "Dart tools cache",
        ".dart-tool": "Dart tools cache",
        ".cocoapods": "iOS library cache",
        ".swiftpm": "Swift package cache",
        ".cache": "Cache files from command-line tools",
        ".vscode": "VS Code extensions",
        ".cursor": "Cursor editor data",
        ".config": "Settings for command-line tools",
        ".local": "Command-line tools and their data",
        ".docker": "Docker settings",
        ".cargo": "Rust tools and package cache",
        ".rustup": "Rust toolchains",
        "node_modules": "JavaScript packages for a project, reinstallable",
    ]

    /// Folders outside the home folder, by full path, because their names are used elsewhere too.
    private static let systemTitles: [String: String] = [
        "/Library": "Shared library",
        "/private": "Temporary and working files",
        "/Library/Application Support": "Shared app data",
        "/opt": "Developer tools",
        "/System/Volumes/Data/System": "macOS downloads",
        "/System/Volumes/Data/usr": "Other tools",
    ]

    private static let systemDetails: [String: String] = [
        "/Library": "App files, tools and settings shared by everyone on this Mac",
        "/private": "Files macOS and apps are using now, plus logs",
        "/Library/Application Support": "Files apps keep for everyone on this Mac",
        "/opt": "Tools installed with Homebrew and similar",
        "/System/Volumes/Data/System": "Extras macOS downloads, such as voices, fonts, AI models and simulators",
    ]

    /// True for folders this file has a plain name or explanation for.
    static func knows(_ node: FileNode) -> Bool { titles[node.name] != nil || details[node.name] != nil }

    static func title(for node: FileNode) -> String {
        if node.isSynthetic { return node.name }
        if node.url.path == "/Applications" { return "Apps" }
        if let system = systemTitles[node.url.path] { return system }
        if node.url.pathExtension == "app" { return node.url.deletingPathExtension().lastPathComponent }
        return titles[node.name] ?? node.name
    }

    static func detail(for node: FileNode) -> String? {
        if node.isSynthetic { return SystemSpace.details[node.name] ?? "Lots of small files added together" }
        if let system = systemDetails[node.url.path] { return system }
        if node.url.path == "/Applications" { return "The apps themselves. The files they keep are in App data." }
        if node.name == "Library", node.parent?.children.contains(where: { $0.name == "Application Support" }) == true {
            return "Caches, developer files and settings. App data is counted separately."
        }
        if let known = details[node.name] { return known }
        if node.url.pathExtension == "app" { return "App" }
        if !node.isDirectory { return node.name.hasPrefix(".") ? "Hidden file" : "File" }
        if node.name.hasPrefix(".") { return "Hidden folder used by an app or tool" }
        return nil
    }
}
