import Foundation

struct CleanupItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let title: String
    let detail: String
    let size: Int64
    let protectionReason: String?
    /// What this is, which decides the safety rules it has to pass.
    let purpose: SafetyGuard.Purpose

    init(url: URL, title: String? = nil, detail: String? = nil, size: Int64,
         purpose: SafetyGuard.Purpose = .file, keepReason: String? = nil) {
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.detail = detail ?? url.displayPath
        self.size = size
        self.purpose = purpose
        self.protectionReason = keepReason ?? SafetyGuard.protectionReason(for: url, as: purpose)
    }

    var isProtected: Bool { protectionReason != nil }
}

struct CleanupOptions: Sendable {
    var oldDownloadDays: Int = 30
}

enum CleanupCategoryID: String, CaseIterable, Identifiable, Sendable {
    case userCaches, logs, xcode, devCaches, downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .userCaches: "App caches"
        case .logs: "Logs"
        case .xcode: "Xcode"
        case .devCaches: "Developer caches"
        case .downloads: "Old downloads and installers"
        }
    }

    var icon: String {
        switch self {
        case .userCaches: "archivebox"
        case .logs: "doc.text"
        case .xcode: "hammer"
        case .devCaches: "shippingbox"
        case .downloads: "arrow.down.circle"
        }
    }

    var explanation: String {
        switch self {
        case .userCaches:
            "Files apps keep to load faster. Apps rebuild them as needed. Quit an app before clearing its cache."
        case .logs:
            "Diagnostic logs written by apps. Safe to remove."
        case .xcode:
            "Build products (DerivedData), old archives, device support files and simulator caches. Xcode recreates what it needs."
        case .devCaches:
            "Download caches for developer tools (npm, Homebrew, Gradle, pip, ~/.cache and more). Tools download them again when needed."
        case .downloads:
            "Installers and archives in Downloads, plus anything added more than the chosen number of days ago."
        }
    }
}

/// Finds cleanup candidates. Runs off the main thread; can be slow on big folders.
enum CleanupRules {
    /// ~/Library/Caches entries that are listed under Developer caches instead.
    private static let devCacheNamesInLibraryCaches: Set<String> = [
        "Homebrew", "pip", "CocoaPods", "Yarn", "com.apple.dt.Xcode",
    ]

    private static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "zip", "xip", "iso", "tar", "gz", "tgz"]

    static func find(_ category: CleanupCategoryID, options: CleanupOptions) -> [CleanupItem] {
        let items: [CleanupItem]
        switch category {
        case .userCaches:
            items = children(of: "Library/Caches")
                .filter { !devCacheNamesInLibraryCaches.contains($0.lastPathComponent) }
                .map { CleanupItem(url: $0, size: DiskScanner.allocatedSize(of: $0)) }
        case .logs:
            items = children(of: "Library/Logs")
                .map { CleanupItem(url: $0, size: DiskScanner.allocatedSize(of: $0)) }
        case .xcode:
            items = xcodeItems()
        case .devCaches:
            items = devCacheItems()
        case .downloads:
            items = downloadItems(olderThanDays: options.oldDownloadDays)
        }
        return items.filter { $0.size > 0 }.sorted { $0.size > $1.size }
    }

    private static func children(of relative: String) -> [URL] {
        let dir = Paths.inHome(relative)
        return (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: []
        )) ?? []
    }

    private static func existing(_ relative: String) -> URL? {
        let url = Paths.inHome(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func xcodeItems() -> [CleanupItem] {
        var result: [CleanupItem] = []
        for url in children(of: "Library/Developer/Xcode/DerivedData") {
            // Folders are named "<Project>-<random letters>".
            var project = url.lastPathComponent
            if let dash = project.lastIndex(of: "-") { project = String(project[..<dash]) }
            result.append(CleanupItem(url: url, title: "\(project) build files",
                                      detail: "Xcode rebuilds these the next time you build \(project)",
                                      size: DiskScanner.allocatedSize(of: url)))
        }
        for url in children(of: "Library/Developer/Xcode/Archives") {
            result.append(CleanupItem(url: url, title: "Archives from \(url.lastPathComponent)",
                                      detail: "Old app archives. Keep any you still need for crash symbolication.",
                                      size: DiskScanner.allocatedSize(of: url)))
        }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            for url in children(of: "Library/Developer/Xcode/\(platform) DeviceSupport") {
                result.append(CleanupItem(url: url, title: "\(platform) \(url.lastPathComponent)",
                                          detail: "Device support files, re-downloaded when you connect that device",
                                          size: DiskScanner.allocatedSize(of: url)))
            }
        }
        if let url = existing("Library/Developer/CoreSimulator/Caches") {
            result.append(CleanupItem(url: url, title: "Simulator caches", size: DiskScanner.allocatedSize(of: url)))
        }
        if let url = existing("Library/Caches/com.apple.dt.Xcode") {
            result.append(CleanupItem(url: url, title: "Xcode cache", size: DiskScanner.allocatedSize(of: url)))
        }
        return result
    }

    private static func devCacheItems() -> [CleanupItem] {
        let candidates: [(String, String)] = [
            (".npm/_cacache", "npm cache"),
            ("Library/Caches/Homebrew", "Homebrew downloads"),
            ("Library/Caches/pip", "pip cache"),
            ("Library/Caches/CocoaPods", "CocoaPods cache"),
            ("Library/Caches/Yarn", "Yarn cache"),
            ("Library/pnpm/store", "pnpm store"),
            (".gradle/caches", "Gradle caches"),
            (".cache/pip", "pip cache (~/.cache)"),
            (".cargo/registry/cache", "Cargo download cache"),
            ("go/pkg/mod/cache/download", "Go module download cache"),
        ]
        var items: [CleanupItem] = candidates.compactMap { rel, title in
            guard let url = existing(rel) else { return nil }
            return CleanupItem(url: url, title: title, size: DiskScanner.allocatedSize(of: url))
        }
        // ~/.cache holds caches for many command-line tools; list each one.
        let known: [String: (String, String)] = [
            "huggingface": ("Hugging Face AI models", "Downloaded AI models, downloaded again when a tool needs them"),
            "pip": ("pip cache (~/.cache)", "Python package downloads"),
            "uv": ("uv cache", "Python package downloads"),
            "node-gyp": ("node-gyp cache", "Build headers for JavaScript packages"),
            "puppeteer": ("Puppeteer browsers", "Test browsers, downloaded again when needed"),
            "ms-playwright": ("Playwright browsers", "Test browsers, downloaded again when needed"),
            "torch": ("PyTorch cache", "Downloaded AI model weights"),
        ]
        for url in children(of: ".cache") where url.lastPathComponent != "pip" {
            let name = url.lastPathComponent
            if name.hasPrefix(".") { continue }
            let (title, detail) = known[name] ?? ("\(name) cache", "Cache in ~/.cache, usually rebuilt by the tool that made it")
            items.append(CleanupItem(url: url, title: title, detail: detail, size: DiskScanner.allocatedSize(of: url)))
        }
        return items
    }

    private static func downloadItems(olderThanDays days: Int) -> [CleanupItem] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey]
        let formatter = RelativeDateTimeFormatter()

        return children(of: "Downloads").compactMap { url in
            if url.lastPathComponent.hasPrefix(".") { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            let added = values?.addedToDirectoryDate ?? values?.contentModificationDate
            let isInstaller = installerExtensions.contains(url.pathExtension.lowercased())
            let isOld = added.map { $0 < cutoff } ?? false
            guard isInstaller || isOld else { return nil }

            var detail = isInstaller ? "Installer or archive" : "Old download"
            if let added { detail += ", added \(formatter.localizedString(for: added, relativeTo: Date()))" }
            return CleanupItem(url: url, detail: detail, size: DiskScanner.allocatedSize(of: url))
        }
    }

    /// Size of the current user's Trash (needs Full Disk Access to read).
    static func trashSize() -> Int64 {
        DiskScanner.allocatedSize(of: Paths.inHome(".Trash"))
    }
}
