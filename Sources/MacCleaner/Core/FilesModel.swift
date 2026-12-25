import Foundation

/// Extra facts about the scanned files for the Files screen: when the big ones were
/// last used, and which files are exact copies.
@MainActor
final class FilesModel: ObservableObject {
    /// Keyed by path.
    @Published private(set) var uses: [String: FileUse] = [:]
    @Published private(set) var isReadingUses = false

    /// Most space to win first.
    @Published private(set) var groups: [CopyGroup] = []
    @Published private(set) var isComparing = false
    @Published private(set) var comparedBytes: Int64 = 0
    @Published private(set) var bytesToCompare: Int64 = 0
    /// The scan the copies were found in. nil until a comparison has finished.
    @Published private(set) var comparedScan: Date?

    struct SavedCopies: Codable {
        var version = 1
        var scannedAt: Date
        var groups: [CopyGroup]
    }

    private var loadingSaved: Task<Void, Never>?
    private var comparing: Task<Void, Never>?

    init() {
        loadingSaved = Task {
            let saved = await Task.detached(priority: .userInitiated) { () -> SavedCopies? in
                guard var saved = ResultsStore.read(SavedCopies.self, from: ResultsStore.copiesURL),
                      saved.version == 1 else { return nil }
                saved.groups = Self.stillCopies(saved.groups)
                return saved
            }.value
            if let saved, self.comparedScan == nil, !self.isComparing {
                self.groups = saved.groups
                self.comparedScan = saved.scannedAt
            }
        }
    }

    // MARK: - Last use

    func readUses(of files: [LargeFile]) async {
        isReadingUses = true
        let urls = files.map(\.url)
        let found = await Task.detached(priority: .userInitiated) {
            let places = FilePlaces()
            return Dictionary(urls.map { ($0.path, FileUse.read($0, places: places)) }, uniquingKeysWith: { a, _ in a })
        }.value
        // Another read has taken over if the screen's task was replaced.
        guard !Task.isCancelled else { return }
        uses = found
        isReadingUses = false
    }

    // MARK: - Copies

    /// Compares files unless it was already done for this scan.
    func compareIfNeeded(root: FileNode, scannedAt: Date) async {
        await loadingSaved?.value
        guard !Task.isCancelled else { return }
        if comparedScan == scannedAt {
            if !isComparing { await dropMissing() }
        } else {
            compare(root: root, scannedAt: scannedAt)
        }
    }

    func compare(root: FileNode, scannedAt: Date) {
        stop()
        isComparing = true
        comparedBytes = 0
        bytesToCompare = 0
        let paths = DuplicateFinder.candidates(in: root)
        let progress = CopyProgress()
        let work = Task.detached(priority: .userInitiated) {
            DuplicateFinder.find(among: paths, progress: progress).sorted { Self.gain($0) > Self.gain($1) }
        }
        comparing = Task {
            let poller = Task {
                while !Task.isCancelled {
                    (self.comparedBytes, self.bytesToCompare) = progress.snapshot
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            poller.cancel()
            guard !Task.isCancelled else { return }
            self.groups = found
            self.comparedScan = scannedAt
            self.isComparing = false
            self.persist()
        }
    }

    func stop() {
        comparing?.cancel()
        comparing = nil
        isComparing = false
    }

    /// Space freed by keeping just one copy.
    nonisolated private static func gain(_ group: CopyGroup) -> Int64 {
        group.freed(byRemoving: Set(group.copies.map(\.path)).subtracting([group.suggestedKeep?.path ?? ""]))
    }

    /// Leaves out files that are gone or changed since they were compared.
    nonisolated private static func stillCopies(_ groups: [CopyGroup]) -> [CopyGroup] {
        groups.compactMap { group in
            let left = CopyGroup(id: group.id, copies: group.copies.filter(\.isUnchanged))
            return left.copies.count > 1 ? left : nil
        }
    }

    /// Checks the disk again and forgets anything that is no longer an exact copy.
    func dropMissing() async {
        let before = groups
        let after = await Task.detached(priority: .userInitiated) { Self.stillCopies(before) }.value
        // Don't put back anything that was removed meanwhile.
        guard !isComparing, groups.map(\.id) == before.map(\.id),
              groups.map(\.copies) == before.map(\.copies) else { return }
        if after.map(\.copies) != before.map(\.copies) {
            groups = after
            persist()
        }
    }

    func removeItems(atPaths paths: Set<String>) {
        guard comparedScan != nil else { return }
        groups = groups.compactMap { group in
            let left = CopyGroup(id: group.id, copies: group.copies.filter { !paths.contains($0.url.canonicalPath) })
            return left.copies.count > 1 ? left : nil
        }
        persist()
    }

    private func persist() {
        guard let comparedScan else { return }
        let saved = SavedCopies(scannedAt: comparedScan, groups: groups)
        Task.detached(priority: .utility) { ResultsStore.write(saved, to: ResultsStore.copiesURL) }
    }
}
