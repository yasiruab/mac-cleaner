import CryptoKit
import Darwin
import Foundation

/// One of several files with exactly the same contents.
struct FileCopy: Codable, Hashable, Identifiable, Sendable {
    let path: String
    /// Length of the contents.
    let length: Int64
    /// Space used on disk.
    let allocated: Int64
    /// Space that only this file uses. Lower than `allocated` when macOS shares it with a clone.
    let unshared: Int64
    /// Copies with the same value share their space on disk.
    let storage: String
    /// How many files share that space, counting any that aren't in the list.
    let sharers: Int
    /// Seconds since 1970, kept as numbers so they compare exactly after being saved.
    let modified: Double
    let created: Double

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    /// True while the file is still there and hasn't been written to since it was compared.
    var isUnchanged: Bool {
        guard let now = FileFacts(path: path) else { return false }
        return now.length == length && now.modified == modified
    }
}

/// Files that are all exact copies of each other.
struct CopyGroup: Codable, Identifiable, Sendable {
    /// Fingerprint of the contents.
    let id: String
    var copies: [FileCopy]

    /// Space that moving `paths` out would free. Copies made in Finder usually share their
    /// space, and then nothing is freed until the last one sharing it goes.
    func freed(byRemoving paths: Set<String>) -> Int64 {
        freedPerCopy(removing: paths).values.reduce(0, +)
    }

    /// The same, split over the removed copies.
    func freedPerCopy(removing paths: Set<String>) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for sharing in Dictionary(grouping: copies, by: \.storage).values {
            let removed = sharing.filter { paths.contains($0.path) }
            for copy in removed { result[copy.path] = 0 }
            guard let last = removed.last, removed.count == sharing.count,
                  sharing.allSatisfy({ $0.sharers <= sharing.count }) else { continue }
            result[last.path] = sharing.count == 1 ? min(last.unshared, last.allocated) : last.allocated
        }
        return result
    }

    /// The copy to keep when tidying up: one that can't be moved anyway, else one outside
    /// Downloads, without "copy" or "(1)" in its name, and the oldest of what's left. The shorter name wins a tie.
    var suggestedKeep: FileCopy? {
        let downloads = Paths.inHome("Downloads").path + "/"
        func rank(_ copy: FileCopy) -> (Int, Int, Int, Double, Int, String) {
            (SafetyGuard.isAllowed(copy.url) ? 1 : 0,
             copy.path.hasPrefix(downloads) ? 1 : 0,
             Self.looksLikeCopy(copy.url) ? 1 : 0,
             copy.created,
             copy.path.count,
             copy.path)
        }
        return copies.min { rank($0) < rank($1) }
    }

    /// Everything that could go while keeping one copy, leaving out copies that free nothing.
    var suggestedRemovals: Set<String> {
        guard let keep = suggestedKeep else { return [] }
        let extras = Set(copies.filter { $0 != keep && SafetyGuard.isAllowed($0.url) }.map(\.path))
        return extras.filter { path in
            guard let copy = copies.first(where: { $0.path == path }) else { return false }
            let sharing = copies.filter { $0.storage == copy.storage }
            return sharing.allSatisfy { extras.contains($0.path) } && freed(byRemoving: Set(sharing.map(\.path))) > 0
        }
    }

    private static func looksLikeCopy(_ url: URL) -> Bool {
        url.deletingPathExtension().lastPathComponent
            .range(of: #"( copy( \d+)?|\(\d+\))$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// What the file system says about a file, without following links.
struct FileFacts {
    let length: Int64
    let allocated: Int64
    let modified: Double
    let created: Double
    let device: Int32
    let inode: UInt64
    let links: Int
    let isInCloudOnly: Bool

    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        length = Int64(info.st_size)
        allocated = Int64(info.st_blocks) * 512
        modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        created = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
        device = info.st_dev
        inode = info.st_ino
        links = Int(info.st_nlink)
        isInCloudOnly = info.st_flags & 0x4000_0000 != 0 // SF_DATALESS
    }
}

/// Counters the UI polls while copies are being compared.
final class CopyProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _done: Int64 = 0
    private var _total: Int64 = 0

    func start(total: Int64) { lock.lock(); _total = total; lock.unlock() }
    func add(_ bytes: Int64) { lock.lock(); _done += bytes; lock.unlock() }
    var snapshot: (done: Int64, total: Int64) {
        lock.lock(); defer { lock.unlock() }
        return (_done, _total)
    }
}

/// Finds files with exactly the same contents. It compares the contents, never just names or sizes.
enum DuplicateFinder {
    static let minSize: Int64 = 1_000_000

    /// Files worth comparing, taken from the Space Map's tree so nothing is scanned twice.
    @MainActor
    static func candidates(in root: FileNode) -> [String] {
        let home = Paths.home.path
        var result: [String] = []
        var folders = [root]
        while let folder = folders.popLast() {
            for node in folder.children where !node.isSynthetic {
                if node.isDirectory {
                    if !FilePlaces.isManagedByName(path: node.url.path, home: home) { folders.append(node) }
                } else if node.size >= minSize {
                    result.append(node.url.path)
                }
            }
        }
        return result
    }

    /// Runs on the calling thread and stops early, with no results, when the task is cancelled.
    static func find(among paths: [String], progress: CopyProgress) -> [CopyGroup] {
        // Reading must not make files look recently used, or fetch files that are only in iCloud.
        let atime = setiopolicy(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_ATIME_UPDATES_OFF)
        let cloud = setiopolicy(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            _ = setiopolicy(IOPOL_TYPE_VFS_ATIME_UPDATES, atime)
            _ = setiopolicy(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, cloud)
        }

        // Only files of the same length can be copies. Files with several names (hard links) are
        // left out: tools make those on purpose, and removing one name frees nothing.
        var bySize: [Int64: [(path: String, facts: FileFacts)]] = [:]
        for path in paths {
            if Task.isCancelled { return [] }
            guard let facts = FileFacts(path: path), facts.length >= minSize, !facts.isInCloudOnly,
                  facts.links == 1 else { continue }
            bySize[facts.length, default: []].append((path, facts))
        }

        let places = FilePlaces()
        var likely: [[(path: String, facts: FileFacts)]] = []
        for sameSize in bySize.values where sameSize.count > 1 {
            if Task.isCancelled { return [] }
            let personal = sameSize.filter { places.kind(of: URL(fileURLWithPath: $0.path)) == .personal }
            guard personal.count > 1 else { continue }
            // Compare the start and end first, which rules out most files without reading them whole.
            let byEnds = Dictionary(grouping: personal) { endsFingerprint($0.path, length: $0.facts.length) ?? "" }
            likely += byEnds.filter { $0.key != "" && $0.value.count > 1 }.map(\.value)
        }

        progress.start(total: likely.joined().reduce(0) { $0 + $1.facts.length })
        var groups: [CopyGroup] = []
        for files in likely {
            var byContents: [String: [FileCopy]] = [:]
            for file in files {
                let print = fingerprint(file.path, progress: progress)
                if Task.isCancelled { return [] }
                let copy = makeCopy(file.path, file.facts)
                // Leave out anything written to while it was being read.
                guard let print, copy.isUnchanged else { continue }
                byContents[print, default: []].append(copy)
            }
            for (print, copies) in byContents where copies.count > 1 {
                groups.append(CopyGroup(id: print, copies: copies.sorted { $0.path < $1.path }))
            }
        }
        return groups
    }

    private static func setiopolicy(_ type: Int32, _ policy: Int32) -> Int32 {
        let old = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(type, IOPOL_SCOPE_THREAD, policy)
        return max(old, 0)
    }

    // MARK: - Contents

    private static func open(_ path: String) -> Int32? {
        let file = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return nil }
        _ = fcntl(file, F_NOCACHE, 1) // don't push other things out of memory
        return file
    }

    private static func endsFingerprint(_ path: String, length: Int64) -> String? {
        guard let file = open(path) else { return nil }
        defer { close(file) }
        let size = 65_536
        var buffer = [UInt8](repeating: 0, count: size)
        var hash = SHA256()
        for offset in [0, max(0, length - Int64(size))] {
            let count = pread(file, &buffer, size, off_t(offset))
            guard count > 0 else { return nil }
            hash.update(data: buffer[0..<count])
        }
        return text(hash.finalize())
    }

    private static func fingerprint(_ path: String, progress: CopyProgress) -> String? {
        guard let file = open(path) else { return nil }
        defer { close(file) }
        var buffer = [UInt8](repeating: 0, count: 4_194_304)
        var hash = SHA256()
        while !Task.isCancelled {
            let count = read(file, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { return text(hash.finalize()) }
            hash.update(data: buffer[0..<count])
            progress.add(Int64(count))
        }
        return nil
    }

    private static func text(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Shared space

    private static func makeCopy(_ path: String, _ facts: FileFacts) -> FileCopy {
        let sharing = cloneInfo(path)
        return FileCopy(
            path: path, length: facts.length, allocated: facts.allocated,
            unshared: sharing?.unshared ?? facts.allocated,
            storage: sharing.map { "\(facts.device)-clone-\($0.id)" } ?? "\(facts.device)-file-\(facts.inode)",
            sharers: sharing?.sharers ?? 1,
            modified: facts.modified, created: facts.created
        )
    }

    /// Files with the same clone id share all their space. nil on disks without clones.
    private static func cloneInfo(_ path: String) -> (unshared: Int64, id: UInt64, sharers: Int)? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
            | attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
        // The answer is its own length (4 bytes), then two 8-byte values and one of 4 bytes.
        var answer = [UInt8](repeating: 0, count: 32)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        guard getattrlist(path, &wanted, &answer, answer.count, options) == 0 else { return nil }
        return answer.withUnsafeBytes { bytes in
            guard bytes.loadUnaligned(as: UInt32.self) >= 24 else { return nil }
            let id = bytes.loadUnaligned(fromByteOffset: 12, as: UInt64.self)
            let sharers = Int(bytes.loadUnaligned(fromByteOffset: 20, as: UInt32.self))
            return id == 0 ? nil : (bytes.loadUnaligned(fromByteOffset: 4, as: Int64.self), id, sharers)
        }
    }
}
