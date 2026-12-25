import Foundation

/// Thread-safe counters the UI polls while a scan runs.
final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _files = 0
    private var _bytes: Int64 = 0
    private var _currentPath = ""

    func addFile(size: Int64) {
        lock.lock(); _files += 1; _bytes += size; lock.unlock()
    }

    func enter(_ path: String) {
        lock.lock(); _currentPath = path; lock.unlock()
    }

    var snapshot: (files: Int, bytes: Int64, path: String) {
        lock.lock(); defer { lock.unlock() }
        return (_files, _bytes, _currentPath)
    }
}

struct ScanResult {
    let root: FileNode
    let largeFiles: [LargeFile]
}

/// Walks a folder tree and adds up allocated (on-disk) sizes.
///
/// To keep memory low on big disks, the tree only keeps folders and files of
/// at least `minNodeSize`; smaller files are grouped into one "other files"
/// entry per folder, and folders smaller than `minNodeSize` drop their children.
enum DiskScanner {
    static let minNodeSize: Int64 = 1_000_000            // 1 MB
    static let largeFileFloor: Int64 = 50_000_000         // collect files >= 50 MB for the Files screen

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .volumeIdentifierKey, .contentModificationDateKey,
    ]
    private static let keySet = Set(keys)

    /// Paths never descended into: other volumes, firmlinked duplicates of the
    /// data volume, and device files. Only matters when scanning "/".
    private static let skippedPaths: Set<String> = [
        "/System/Volumes", "/Volumes", "/dev", "/private/var/vm", "/cores", "/net", "/home",
    ]

    static func scan(root: URL, counter: ScanCounter) -> ScanResult {
        // "/" is the read-only system volume; user data lives on a different volume that is
        // firmlinked in (/Users, /Applications, ...), so don't restrict by volume there.
        let rootVolume: NSObject? = root.path == "/"
            ? nil
            : (try? root.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        var large: [LargeFile] = []
        let node = scanDirectory(root, rootVolume: rootVolume, counter: counter, large: &large)
        if root.canonicalPath == Paths.home.canonicalPath, !Task.isCancelled {
            separateApps(in: node, counter: counter)
            SystemSpace.add(to: node, counter: counter)
        } else if root.path == "/", !Task.isCancelled {
            SystemSpace.add(to: node, counter: counter)
        }
        large.sort { $0.size > $1.size }
        return ScanResult(root: node, largeFiles: large)
    }

    /// Puts the apps and the data they keep next to each other at the top of a home scan.
    /// The apps are outside the home folder, and their data is deep inside ~/Library, so
    /// otherwise neither is easy to see.
    private static func separateApps(in home: FileNode, counter: ScanCounter) {
        // Files inside apps can't be removed one by one, so keep them out of Files.
        var ignored: [LargeFile] = []
        let apps = scanDirectory(URL(fileURLWithPath: "/Applications", isDirectory: true),
                                 rootVolume: nil, counter: counter, large: &ignored)
        apps.parent = home
        home.children.append(apps)
        home.size += apps.size

        if let library = home.children.first(where: { $0.name == "Library" }),
           let data = library.children.first(where: { $0.name == "Application Support" }) {
            library.children.removeAll { $0 === data }
            library.size -= data.size
            data.parent = home
            home.children.append(data)
            // App Store apps keep their data in these two instead.
            for name in ["Containers", "Group Containers"] {
                guard let other = library.children.first(where: { $0.name == name }) else { continue }
                library.children.removeAll { $0 === other }
                library.size -= other.size
                other.parent = data
                data.children.append(other)
                data.size += other.size
            }
            data.children.sort { $0.size > $1.size }
        }
        home.children.sort { $0.size > $1.size }
    }

    static func scanDirectory(
        _ url: URL, rootVolume: NSObject?, counter: ScanCounter, large: inout [LargeFile]
    ) -> FileNode {
        let node = FileNode(url: url, isDirectory: true)
        if Task.isCancelled { return node }
        counter.enter(url.path)

        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else {
            node.isUnreadable = true
            return node
        }

        var smallTotal: Int64 = 0
        var smallCount = 0

        for item in items {
            if Task.isCancelled { break }
            guard let values = try? item.resourceValues(forKeys: keySet) else { continue }
            if values.isSymbolicLink == true { continue }

            if values.isDirectory == true {
                if skippedPaths.contains(item.path) { continue }
                // Stay on the volume we started on.
                if let rootVolume, let vol = values.volumeIdentifier as? NSObject, !vol.isEqual(rootVolume) {
                    continue
                }
                let child = scanDirectory(item, rootVolume: rootVolume, counter: counter, large: &large)
                child.parent = node
                node.size += child.size
                node.children.append(child)
            } else {
                let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                counter.addFile(size: size)
                node.size += size
                if size >= minNodeSize {
                    let child = FileNode(url: item, isDirectory: false, size: size)
                    child.parent = node
                    node.children.append(child)
                } else {
                    smallTotal += size
                    smallCount += 1
                }
                if size >= largeFileFloor {
                    large.append(LargeFile(url: item, size: size, modified: values.contentModificationDate))
                }
            }
        }

        if node.size < minNodeSize {
            // Keep the way to folders macOS wouldn't let us read, so a later scan that
            // can read them isn't mistaken for growth.
            node.children = node.children.filter { $0.isUnreadable || !$0.children.isEmpty }
        } else {
            if smallCount > 0 {
                let bucket = FileNode(
                    url: url,
                    name: "\(smallCount) smaller file\(smallCount == 1 ? "" : "s")",
                    isDirectory: false,
                    isSynthetic: true,
                    size: smallTotal
                )
                bucket.parent = node
                node.children.append(bucket)
            }
            node.children.sort { $0.size > $1.size }
        }
        return node
    }

    /// Total allocated size of a file or folder, without building a tree.
    static func allocatedSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }
        ) else { return 0 }
        for case let file as URL in enumerator {
            guard let v = try? file.resourceValues(forKeys: keys),
                  v.isDirectory != true, v.isSymbolicLink != true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }
}
