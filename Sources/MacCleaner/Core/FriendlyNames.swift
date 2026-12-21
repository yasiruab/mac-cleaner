import Foundation

/// Plain-English names and one-line explanations for folders people
/// commonly find in their home folder, so the Space Map reads naturally.
enum FriendlyNames {
    private static let titles: [String: String] = [
        ".Trash": "Trash",
        "Mobile Documents": "iCloud Drive",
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
        "Application Support": "Data apps keep for themselves",
        "Mobile Documents": "Files stored in iCloud Drive",
        "Messages": "Messages history and attachments",
        "Mail": "Mail messages and attachments",
        "MobileSync": "iPhone and iPad backups",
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

    static func title(for node: FileNode) -> String {
        if node.isSynthetic { return node.name }
        return titles[node.name] ?? node.name
    }

    static func detail(for node: FileNode) -> String? {
        if node.isSynthetic { return "Lots of small files added together" }
        if let known = details[node.name] { return known }
        if node.url.pathExtension == "app" { return "App" }
        if !node.isDirectory { return node.name.hasPrefix(".") ? "Hidden file" : "File" }
        if node.name.hasPrefix(".") { return "Hidden folder used by an app or tool" }
        return nil
    }
}
