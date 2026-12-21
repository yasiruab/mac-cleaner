import AppKit

enum FullDiskAccess {
    /// macOS doesn't offer an API for this, so try to read a file that is only
    /// readable with Full Disk Access.
    static var isGranted: Bool {
        let probes = [
            "Library/Application Support/com.apple.TCC/TCC.db",
            "Library/Safari/Bookmarks.plist",
        ]
        for rel in probes {
            let url = Paths.home.appendingPathComponent(rel)
            if let handle = try? FileHandle(forReadingFrom: url) {
                try? handle.close()
                return true
            }
        }
        return false
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
