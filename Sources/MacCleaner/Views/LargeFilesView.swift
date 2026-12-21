import SwiftUI

struct LargeFilesView: View {
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var log: LogStore
    @State private var thresholdMB = 500
    @State private var selection: Set<LargeFile.ID> = []
    @State private var review: ReviewBatch?

    private let thresholds = [50, 100, 250, 500, 1000, 5000]

    private var files: [LargeFile] {
        scan.largeFiles.filter { $0.size >= Int64(thresholdMB) * 1_000_000 }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Large Files").font(.title2.bold())
                    Text("Biggest files found by the last Space Map scan.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Larger than", selection: $thresholdMB) {
                    ForEach(thresholds, id: \.self) { mb in
                        Text(mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB").tag(mb)
                    }
                }
                .fixedSize()
            }
            .padding(12)
            Divider()

            if scan.root == nil {
                ContentUnavailableView {
                    Label("Run a scan first", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text("Large files are collected while the Space Map scans.")
                } actions: {
                    Button("Scan Home Folder") { scan.startScan(at: Paths.home) }
                        .buttonStyle(.borderedProminent)
                        .disabled(scan.isScanning)
                }
            } else if files.isEmpty {
                ContentUnavailableView("No files over this size", systemImage: "checkmark.circle")
            } else {
                Table(files, selection: $selection) {
                    TableColumn("Name") { file in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.url.lastPathComponent).lineLimit(1)
                            if let reason = SafetyGuard.protectionReason(for: file.url) {
                                Text(reason).font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    TableColumn("Location") { file in
                        Text(file.url.deletingLastPathComponent().displayPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    TableColumn("Modified") { file in
                        Text(file.modified?.formatted(date: .abbreviated, time: .omitted) ?? "–")
                            .foregroundStyle(.secondary)
                    }
                    .width(110)
                    TableColumn("Size") { file in
                        Text(file.size.formattedBytes).monospacedDigit()
                    }
                    .width(90)
                }
                .contextMenu(forSelectionType: LargeFile.ID.self) { ids in
                    Button("Reveal in Finder") {
                        files.filter { ids.contains($0.id) }.forEach { revealInFinder($0.url) }
                    }
                } primaryAction: { ids in
                    files.filter { ids.contains($0.id) }.forEach { revealInFinder($0.url) }
                }
            }

            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                selection = []
            }
            .environmentObject(log)
        }
    }

    private var footer: some View {
        let chosen = files.filter { selection.contains($0.id) }
        let total = chosen.reduce(Int64(0)) { $0 + $1.size }
        return HStack {
            Text(chosen.isEmpty ? "Double-click a file to reveal it in Finder. Files in protected folders can't be trashed here."
                                : "\(chosen.count) selected · \(total.formattedBytes)")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Review & Move to Trash…") {
                review = ReviewBatch(items: chosen.map { CleanupItem(url: $0.url, size: $0.size) })
            }
            .buttonStyle(.borderedProminent)
            .disabled(chosen.isEmpty)
        }
        .padding(12)
    }
}
