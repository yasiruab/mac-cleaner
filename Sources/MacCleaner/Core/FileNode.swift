import Foundation

/// One entry in the space map tree: a folder, a large file, or a synthetic
/// group: the small files of a folder, or a part of "System and hidden".
final class FileNode: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let name: String
    let isDirectory: Bool
    /// True for groups that are not a real path.
    let isSynthetic: Bool
    var size: Int64
    var children: [FileNode] = []
    /// True if the folder could not be read (usually missing Full Disk Access).
    var isUnreadable = false
    weak var parent: FileNode?

    init(url: URL, name: String? = nil, isDirectory: Bool, isSynthetic: Bool = false, size: Int64 = 0) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isDirectory = isDirectory
        self.isSynthetic = isSynthetic
        self.size = size
    }

    var canDrillDown: Bool { isDirectory && !children.isEmpty }

    static func == (lhs: FileNode, rhs: FileNode) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct LargeFile: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let size: Int64
    let modified: Date?
}
