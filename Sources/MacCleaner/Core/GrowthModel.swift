import Foundation

/// Saves a summary of every scan and compares the shown one with an earlier one.
@MainActor
final class GrowthModel: ObservableObject {
    /// The scan on screen, and the earlier scans of the same folder, newest first.
    @Published private(set) var current: ScanRecord?
    @Published private(set) var earlier: [ScanRecord] = []
    @Published private(set) var baseline: ScanRecord?
    @Published private(set) var report: GrowthReport?
    @Published private(set) var isComparing = false

    private let archive = ScanArchive(directory: ResultsStore.directory.appendingPathComponent("scans", isDirectory: true))
    private var records: [ScanRecord]
    private var comparison: Task<Void, Never>?
    /// The last summary being written, so a comparison doesn't read it too early.
    private var saving: Task<Void, Never>?

    init() {
        records = archive.records()
    }

    /// Call when a scan finishes, or when the last one is loaded at launch.
    func show(root: FileNode, scannedAt: Date) {
        let path = root.url.path
        if let known = records.first(where: { $0.rootPath == path && abs($0.scannedAt.timeIntervalSince(scannedAt)) < 1 }) {
            current = known
        } else {
            let isFresh = Date().timeIntervalSince(scannedAt) < 60
            let record = ScanRecord(rootPath: path, scannedAt: scannedAt,
                                    includesApps: root.children.contains { $0.url.path == "/Applications" },
                                    free: isFresh ? DiskSpace.current()?.free : nil)
            let summary = GrowthTracker.summary(of: root)
            records = ScanArchive.thinned(records + [record])
            let all = records, archive = archive, before = saving
            saving = Task.detached(priority: .utility) {
                await before?.value
                archive.save(summary, for: record)
                archive.saveIndex(all)
            }
            current = record
        }
        guard let current else { return }
        earlier = records.filter {
            $0.rootPath == path && $0.includesApps == current.includesApps && $0.scannedAt < current.scannedAt
        }
        // A scan from minutes ago says little about growth, so prefer one from another day.
        compare(with: earlier.first { current.scannedAt.timeIntervalSince($0.scannedAt) > 20 * 3600 } ?? earlier.last)
    }

    func compare(with record: ScanRecord?) {
        comparison?.cancel()
        baseline = record
        report = nil
        guard let record, let current else {
            isComparing = false
            return
        }
        isComparing = true
        let archive = archive, saving = saving
        comparison = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> GrowthReport? in
                await saving?.value
                guard let old = archive.summary(for: record), let new = archive.summary(for: current) else { return nil }
                return GrowthTracker.compare(old, new)
            }.value
            if Task.isCancelled { return }
            self.report = result
            self.isComparing = false
        }
    }
}
