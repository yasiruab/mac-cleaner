import Foundation

/// Works out the space a scan can't reach on its own: macOS itself, files shared by
/// everyone on the Mac, and what macOS keeps private. With it, the Space Map adds up to
/// the space in use on the disk.
enum SystemSpace {
    static let title = "System and hidden"
    static let hiddenTitle = "Private or hidden"

    private static let macOSTitle = "macOS"
    private static let startupTitle = "Startup files"
    private static let updateTitle = "macOS updates"
    private static let memoryTitle = "Memory and sleep files"
    private static let usersTitle = "Shared and other users"

    /// Explanations for the groups made here, which aren't real folders.
    static let details: [String: String] = [
        title: "macOS, shared files, and what macOS keeps private",
        macOSTitle: "The system itself. It can't be changed or removed.",
        startupTitle: "What your Mac needs to start up, plus parts of Safari and macOS",
        updateTitle: "Used while macOS installs updates",
        memoryTitle: "Where macOS keeps memory when it runs out or your Mac sleeps",
        usersTitle: "Files from other people's accounts, or shared between them",
        hiddenTitle: "What macOS keeps private, such as Mail and the Trash",
    ]

    /// Where the disk that holds your files is mounted. Its folders also appear at the top
    /// of the disk, so /Library and /System/Volumes/Data/Library are the same folder.
    private static let dataVolume = "/System/Volumes/Data"
    private static let foldersAlsoAtTop: Set<String> = ["Library", "private", "opt"]

    private static let smallestPart: Int64 = 10_000_000

    static func isPresent(in root: FileNode) -> Bool {
        root.children.contains { $0.isSynthetic && $0.name == title }
    }

    /// True for "System and hidden" and everything inside it.
    static func contains(_ node: FileNode) -> Bool {
        (node.isSynthetic && node.name == title) || node.parent.map(contains) ?? false
    }

    /// Adds "System and hidden" to a finished scan of the home folder or the whole disk.
    static func add(to root: FileNode, counter: ScanCounter) {
        // The sums only make sense when the home folder is on the Mac's own disk.
        guard let volume = volumeID(dataVolume), volume.isEqual(volumeID(Paths.home.path)) else { return }
        let isWholeDisk = root.url.path == "/"

        var parts: [FileNode] = []
        // A whole disk scan has already been through the system's and the shared folders.
        if !isWholeDisk {
            parts.append(group(macOSTitle, at: root.url, size: spaceUsed(by: "/")))
            parts += sharedFolders(volume: volume, root: root, counter: counter)
        }
        parts.append(group(startupTitle, at: root.url, size: spaceUsed(by: "/System/Volumes/Preboot")))
        parts.append(group(updateTitle, at: root.url, size: spaceUsed(by: "/System/Volumes/Update")))
        let sleepImage = DiskScanner.allocatedSize(of: URL(fileURLWithPath: "/private/var/vm/sleepimage"))
        parts.append(group(memoryTitle, at: root.url, size: spaceUsed(by: "/System/Volumes/VM") + sleepImage))
        // Tiny parts would only be clutter. They count as hidden.
        parts.removeAll { $0.size < smallestPart }
        if Task.isCancelled { return }

        // Whatever is in use but wasn't found. Read last, so it matches the free space shown.
        guard let disk = DiskSpace.current() else { return }
        let found = root.size + parts.reduce(Int64(0)) { $0 + $1.size }
        let hidden = group(hiddenTitle, at: root.url, size: max(disk.total - disk.free - found, 0), children: lockedFolders(in: root))
        // The ones with names people recognise come first.
        hidden.children.sort {
            let known = (FriendlyNames.knows($0), FriendlyNames.knows($1))
            return known.0 == known.1 ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : known.0
        }
        parts.append(hidden)

        let system = group(title, at: root.url, children: parts)
        guard system.size > 0 else { return }
        system.parent = root
        root.children.append(system)
        root.children.sort { $0.size > $1.size }
        root.size += system.size
    }

    /// Everything on the data volume except your home folder and the apps, which a home
    /// scan already has.
    private static func sharedFolders(volume: NSObject, root: FileNode, counter: ScanCounter) -> [FileNode] {
        var ignored: [LargeFile] = [] // none of these can be removed from Whiskling
        func scan(_ url: URL) -> FileNode {
            DiskScanner.scanDirectory(url, rootVolume: volume, counter: counter, large: &ignored)
        }

        var result: [FileNode] = []
        for url in folders(in: URL(fileURLWithPath: dataVolume, isDirectory: true)) {
            if Task.isCancelled { break }
            let name = url.lastPathComponent
            if ["Applications", "Users", "Volumes"].contains(name) { continue }
            // Skips network mount points such as "home", which can be slow to answer.
            guard volume.isEqual(volumeID(url.path)) else { continue }
            result.append(scan(foldersAlsoAtTop.contains(name) ? URL(fileURLWithPath: "/" + name, isDirectory: true) : url))
        }

        let home = Paths.home.canonicalPath
        let others = folders(in: URL(fileURLWithPath: "/Users", isDirectory: true))
            .filter { $0.canonicalPath != home }
            .map(scan)
        result.append(group(usersTitle, at: root.url, children: others))
        return result
    }

    /// The folders the scan wasn't allowed into, to show what the hidden space may belong to.
    /// macOS doesn't give their sizes.
    /// Skips caches, which are small and have the same names as the folders they belong to.
    private static func lockedFolders(in node: FileNode) -> [FileNode] {
        if node.url.path == Paths.inHome("Library/Caches").path { return [] }
        if node.isUnreadable {
            let copy = FileNode(url: node.url, isDirectory: true)
            copy.isUnreadable = true
            return [copy]
        }
        return node.children.flatMap(lockedFolders)
    }

    private static func folders(in url: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))) ?? []
        return items.filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }

    private static func group(_ name: String, at url: URL, size: Int64 = 0, children: [FileNode] = []) -> FileNode {
        let node = FileNode(url: url, name: name, isDirectory: true, isSynthetic: true,
                            size: size + children.reduce(Int64(0)) { $0 + $1.size })
        node.children = children.sorted { $0.size > $1.size }
        children.forEach { $0.parent = node }
        return node
    }

    private static func volumeID(_ path: String) -> NSObject? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    /// Space one volume takes on the disk it shares with the others, as `df` reports it.
    /// Needs no permission. 0 if there's no volume mounted at `path`.
    private static func spaceUsed(by path: String) -> Int64 {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return 0 }
        let mountPoint = withUnsafeBytes(of: info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard mountPoint == path else { return 0 }

        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        // The answer is its own length (4 bytes), then the size (8 bytes).
        var answer = [UInt8](repeating: 0, count: 12)
        guard getattrlist(path, &request, &answer, answer.count, 0) == 0 else { return 0 }
        return answer.withUnsafeBytes { Int64(clamping: $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self)) }
    }
}
