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
        let files = files
        let chosen = files.filter { selection.contains($0.id) }
        SweepScreen {
            side(files: files, chosen: chosen)
        } content: {
            if scan.root == nil {
                EmptyNote(title: scan.isScanning ? "Still scanning" : "Run a scan first",
                          message: "Large files are collected while the Space Map scans.") {
                    if !scan.isScanning {
                        Button("Scan home folder") { scan.startScan(at: Paths.home) }
                            .buttonStyle(PillButtonStyle(filled: true))
                    }
                }
            } else if files.isEmpty {
                EmptyNote(title: "No files this big", message: "Pick a smaller size on the left to see more.")
            } else {
                list(files)
            }
        }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                selection = []
            }
            .environmentObject(log)
        }
    }

    @ViewBuilder
    private func side(files: [LargeFile], chosen: [LargeFile]) -> some View {
        if chosen.isEmpty {
            Headline(bytes: files.reduce(0) { $0 + $1.size },
                     caption: "in \(files.count) file\(files.count == 1 ? "" : "s") bigger than \(label(thresholdMB)).")
        } else {
            Headline(bytes: chosen.reduce(0) { $0 + $1.size },
                     caption: "in \(chosen.count) ticked file\(chosen.count == 1 ? "" : "s"), ready to sweep.")
        }
        Button("Sweep to Trash…") {
            review = ReviewBatch(items: chosen.map { CleanupItem(url: $0.url, size: $0.size) })
        }
        .buttonStyle(PillButtonStyle(filled: true))
        .disabled(chosen.isEmpty)
        .padding(.top, 18)
        Picker("Bigger than", selection: $thresholdMB) {
            ForEach(thresholds, id: \.self) { mb in
                Text(label(mb)).tag(mb)
            }
        }
        .fixedSize()
        .padding(.top, 16)
    }

    private func label(_ mb: Int) -> String { mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB" }

    private func list(_ files: [LargeFile]) -> some View {
        let biggest = Double(max(files.map(\.size).max() ?? 1, 1))
        return ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    row(file, share: Double(file.size) / biggest, color: Theme.bristles[index % Theme.bristles.count])
                }
            }
            .padding(.top, 44)
            .padding(.trailing, 24)
            .padding(.bottom, 24)
        }
    }

    private func row(_ file: LargeFile, share: Double, color: Color) -> some View {
        let reason = SafetyGuard.protectionReason(for: file.url)
        let folder = file.url.deletingLastPathComponent().displayPath
        return HStack(spacing: 14) {
            RowTick(isOn: Binding(
                get: { selection.contains(file.id) },
                set: { on in
                    if on { selection.insert(file.id) } else { selection.remove(file.id) }
                }
            ), name: file.url.lastPathComponent, blockedReason: reason)
            VStack(alignment: .leading, spacing: 4) {
                Text(file.url.lastPathComponent).font(.system(size: 15, weight: .bold))
                HStack(spacing: 8) {
                    Text(folder).foregroundStyle(Theme.muted)
                    if let reason {
                        Text(reason).foregroundStyle(Theme.yellow).layoutPriority(1)
                    }
                }
                .font(.system(size: 12))
                SizeBar(fraction: share, color: color)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            VStack(alignment: .trailing, spacing: 2) {
                Text(file.size.formattedBytes)
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                Text(file.modified?.formatted(date: .abbreviated, time: .omitted) ?? "–")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .help("Last changed")
            }
            .frame(width: 92, alignment: .trailing)
            FinderButton(url: file.url)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
        .contextMenu {
            Button("Show in Finder") { revealInFinder(file.url) }
        }
    }
}
