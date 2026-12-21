import Foundation

extension Int64 {
    /// Human-readable size, e.g. "1.2 GB".
    var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

extension URL {
    /// Absolute path with symlinks resolved and no trailing slash, used for comparisons.
    var canonicalPath: String {
        resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Path with the home folder shortened to "~".
    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.canonicalPath
        let p = canonicalPath
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~" + p.dropFirst(home.count) }
        return p
    }
}

enum Paths {
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    static func inHome(_ relative: String) -> URL {
        home.appendingPathComponent(relative, isDirectory: true)
    }
}
