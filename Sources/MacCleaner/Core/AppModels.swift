import Foundation
import SwiftUI

// MARK: - Space scan

@MainActor
final class ScanModel: ObservableObject {
    @Published private(set) var root: FileNode?
    @Published private(set) var largeFiles: [LargeFile] = []
    @Published private(set) var isScanning = false
    @Published private(set) var filesScanned = 0
    @Published private(set) var bytesScanned: Int64 = 0
    @Published private(set) var currentPath = ""
    /// True when a scan has made no progress for a few seconds. Usually macOS is
    /// waiting for an answer to a "would like to access" question.
    @Published private(set) var isStalled = false
    @Published private(set) var scannedAt: Date?
    /// Bumped whenever the tree changes in place, so views redraw.
    @Published private(set) var revision = 0

    /// True while the saved scan from last time is being read at launch.
    @Published private(set) var isLoadingSaved = false

    private var task: Task<Void, Never>?
    /// Results shown before the current scan started, restored if it's stopped.
    private var previous: (root: FileNode?, largeFiles: [LargeFile], scannedAt: Date?)?

    init() {
        isLoadingSaved = true
        Task {
            let saved = await Task.detached(priority: .userInitiated) { ResultsStore.loadScan() }.value
            // A scan started meanwhile wins over the saved one.
            if let saved, self.root == nil, !self.isScanning {
                self.root = saved.root
                self.largeFiles = saved.largeFiles
                self.scannedAt = saved.scannedAt
            }
            self.isLoadingSaved = false
        }
    }

    /// The folder the shown results are for.
    var scannedURL: URL? { root?.url }

    func startScan(at url: URL) {
        cancel()
        previous = (root, largeFiles, scannedAt)
        isScanning = true
        root = nil
        largeFiles = []
        filesScanned = 0
        bytesScanned = 0

        let counter = ScanCounter()
        let scanTask = Task.detached(priority: .userInitiated) {
            DiskScanner.scan(root: url, counter: counter)
        }

        task = Task { [weak self] in
            let poller = Task { @MainActor [weak self] in
                var lastFiles = -1
                var lastChange = Date()
                while !Task.isCancelled {
                    let s = counter.snapshot
                    if s.files != lastFiles || s.path != self?.currentPath {
                        lastFiles = s.files
                        lastChange = Date()
                    }
                    self?.isStalled = Date().timeIntervalSince(lastChange) > 5
                    self?.filesScanned = s.files
                    self?.bytesScanned = s.bytes
                    self?.currentPath = s.path
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            let result = await withTaskCancellationHandler {
                await scanTask.value
            } onCancel: {
                scanTask.cancel()
            }
            poller.cancel()
            guard let self else { return }
            if Task.isCancelled { return } // cancel() already put the old results back
            let now = Date()
            self.root = result.root
            self.largeFiles = result.largeFiles
            self.isScanning = false
            self.isStalled = false
            self.scannedAt = now
            self.previous = nil
            self.persist()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        // Stopped part-way: go back to the last complete results. Done here, not
        // when the scan ends, because it can be stuck waiting on macOS.
        if isScanning, let previous {
            root = previous.root
            largeFiles = previous.largeFiles
            scannedAt = previous.scannedAt
        }
        previous = nil
        isScanning = false
        isStalled = false
    }

    /// Saves the shown results so they appear again next launch.
    private func persist() {
        guard let root, let scannedAt else { return }
        let snapshot = ResultsStore.snapshot(root: root, largeFiles: largeFiles, scannedAt: scannedAt)
        Task.detached(priority: .utility) { ResultsStore.write(snapshot) }
    }

    /// Removes trashed paths from the tree and the large files list, and
    /// subtracts their sizes from every parent folder.
    func removeItems(atPaths paths: Set<String>) {
        guard !paths.isEmpty else { return }
        largeFiles.removeAll { paths.contains($0.url.canonicalPath) }
        if let root { prune(root, paths: paths) }
        revision += 1
        persist()
    }

    private func prune(_ node: FileNode, paths: Set<String>) {
        var removed: Int64 = 0
        node.children.removeAll { child in
            guard !child.isSynthetic, paths.contains(child.url.canonicalPath) else { return false }
            removed += child.size
            return true
        }
        if removed > 0 {
            var n: FileNode? = node
            while let current = n {
                current.size -= removed
                n = current.parent
            }
        }
        for child in node.children where child.isDirectory {
            prune(child, paths: paths)
        }
    }
}

// MARK: - Cleanup categories

@MainActor
final class CleanupModel: ObservableObject {
    @Published private(set) var items: [CleanupCategoryID: [CleanupItem]] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var trashSize: Int64 = 0
    @Published var selected: Set<CleanupItem.ID> = []
    @Published var options = CleanupOptions()
    /// When the shown Cleanup sizes were measured.
    @Published private(set) var measuredAt: Date?

    init() {
        Task {
            let saved = await Task.detached(priority: .userInitiated) { ResultsStore.loadCleanup() }.value
            if let saved, self.items.isEmpty, !self.isLoading {
                self.items = saved.items
                self.trashSize = saved.trashSize
                self.measuredAt = saved.measuredAt
            }
        }
    }

    private func persist() {
        guard let measuredAt else { return }
        let items = self.items, trash = self.trashSize
        Task.detached(priority: .utility) {
            ResultsStore.saveCleanup(items: items, trashSize: trash, measuredAt: measuredAt)
        }
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        selected = []
        let options = self.options
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> ([CleanupCategoryID: [CleanupItem]], Int64) in
                var result: [CleanupCategoryID: [CleanupItem]] = [:]
                for category in CleanupCategoryID.allCases {
                    result[category] = CleanupRules.find(category, options: options)
                }
                return (result, CleanupRules.trashSize())
            }.value
            self.items = found.0
            self.trashSize = found.1
            self.isLoading = false
            self.measuredAt = Date()
            self.persist()
        }
    }

    func total(of category: CleanupCategoryID) -> Int64 {
        (items[category] ?? []).reduce(0) { $0 + $1.size }
    }

    var selectedItems: [CleanupItem] {
        CleanupCategoryID.allCases.flatMap { items[$0] ?? [] }.filter { selected.contains($0.id) }
    }

    var selectedTotal: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    func removeItems(atPaths paths: Set<String>) {
        for key in items.keys {
            items[key]?.removeAll { paths.contains($0.url.canonicalPath) }
        }
        let remaining = Set(items.values.flatMap { $0.map(\.id) })
        selected = selected.intersection(remaining)
        Task {
            let size = await Task.detached { CleanupRules.trashSize() }.value
            self.trashSize = size
            self.persist()
        }
    }
}

// MARK: - History log

@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var entries: [TrashLogEntry] = []

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("trash-log.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = try? JSONDecoder.iso.decode([TrashLogEntry].self, from: data) {
            entries = decoded
        }
    }

    func append(_ new: [TrashLogEntry]) {
        entries.insert(contentsOf: new, at: 0)
        if let data = try? JSONEncoder.iso.encode(entries) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted]
        return e
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
