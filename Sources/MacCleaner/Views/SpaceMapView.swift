import AppKit
import Charts
import SwiftUI

/// Shows what takes space in a folder, in plain language: a donut chart of the
/// biggest items with a colour key, and a list sorted biggest first whose
/// colour dots match the chart.
struct SpaceMapView: View {
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var log: LogStore
    @State private var path: [FileNode] = []
    @State private var checked: Set<FileNode.ID> = []
    @State private var review: ReviewBatch?

    private var current: FileNode? { path.last ?? scan.root }

    var body: some View {
        VStack(spacing: 0) {
            if scan.isScanning {
                scanningView
            } else if scan.isLoadingSaved && scan.root == nil {
                ProgressView("Loading your last scan…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let current {
                content(for: current)
            } else {
                emptyView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar { scanToolbar }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                checked = []
            }
            .environmentObject(log)
        }
        .onChange(of: scan.root) { _, _ in
            path = []
            checked = []
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var scanToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if scan.isScanning {
                Button {
                    scan.cancel()
                } label: {
                    Label("Stop Scan", systemImage: "stop.circle")
                }
                .help("Stop the scan")
            } else {
                Button {
                    scan.startScan(at: Paths.home)
                } label: {
                    Label("Scan Home Folder", systemImage: "house")
                }
                .help("Scan your home folder")
                Button {
                    chooseFolder()
                } label: {
                    Label("Scan Folder…", systemImage: "folder")
                }
                .help("Choose a folder to scan")
                Button {
                    scan.startScan(at: URL(fileURLWithPath: "/"))
                } label: {
                    Label("Scan Whole Disk", systemImage: "internaldrive")
                }
                .help("Scan the whole disk")
            }
        }
    }

    // MARK: - Empty and scanning states

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No scan yet", systemImage: "chart.pie")
        } description: {
            Text("Scan your home folder to see which folders and files take the most space.")
        } actions: {
            Button("Scan Home Folder") { scan.startScan(at: Paths.home) }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanningView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Scanning…").font(.headline)
            Text("\(scan.filesScanned.formatted()) files · \(scan.bytesScanned.formattedBytes)")
                .font(.title3.monospacedDigit())
            Text(scan.currentPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 500)
            Text("A full home folder can take a few minutes.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Stop Scan") { scan.cancel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Results

    private func content(for node: FileNode) -> some View {
        // Folders macOS wouldn't let us read stay in the list (marked as
        // unreachable) so it's clear they weren't counted.
        let items = node.children.filter { $0.size > 0 || $0.isUnreadable }
        let hiddenEmpty = node.children.count - items.count
        let slices = makeSlices(for: node)

        return VStack(alignment: .leading, spacing: 0) {
            header(for: node)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                chartPanel(for: node, slices: slices)
                    .frame(width: 300)
                Divider()
                itemList(items, parent: node, slices: slices, hiddenEmpty: hiddenEmpty)
            }
            .frame(maxHeight: .infinity)
            Divider()
            actionBar(for: node)
        }
    }

    private func header(for node: FileNode) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if !path.isEmpty {
                Button {
                    path.removeLast()
                    checked = []
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .help("Go back up one folder")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: node))
                    .font(.title2.bold())
                Text("Uses \(node.size.formattedBytes). Biggest items are at the top. Click a folder to see what's inside it.")
                    .foregroundStyle(.secondary)
                Text(node.url.displayPath)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if let scannedAt = scan.scannedAt {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Last scanned")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(scannedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.callout.weight(.medium))
                    Text(scannedAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if let url = scan.scannedURL { scan.startScan(at: url) }
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .help("Scan this again to get up-to-date sizes")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func title(for node: FileNode) -> String {
        if node.url.canonicalPath == Paths.home.canonicalPath { return "Your home folder" }
        if node.url.path == "/" { return "Your whole disk" }
        return FriendlyNames.title(for: node)
    }

    // MARK: Chart

    private struct Slice: Identifiable {
        let id: UUID
        let node: FileNode?
        let name: String
        let size: Int64
        let color: Color
    }

    private static let palette: [Color] = [
        .blue, .orange, .green, .purple, .red, .teal, .yellow, .pink,
    ]

    private func makeSlices(for node: FileNode) -> [Slice] {
        let items = node.children.filter { $0.size > 0 }
        var result = items.prefix(Self.palette.count).enumerated().map { index, child in
            Slice(id: child.id, node: child, name: FriendlyNames.title(for: child),
                  size: child.size, color: Self.palette[index])
        }
        let rest = items.dropFirst(Self.palette.count).reduce(Int64(0)) { $0 + $1.size }
        if rest > 0 {
            result.append(Slice(id: UUID(), node: nil, name: "Everything else", size: rest, color: .gray.opacity(0.45)))
        }
        return result
    }

    private func chartPanel(for node: FileNode, slices: [Slice]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Chart(slices) { slice in
                    SectorMark(
                        angle: .value("Size", Double(slice.size)),
                        innerRadius: .ratio(0.6),
                        angularInset: 1
                    )
                    .foregroundStyle(slice.color)
                    .cornerRadius(3)
                }
                .chartLegend(.hidden)
                .frame(height: 220)
                .overlay {
                    VStack(spacing: 2) {
                        Text(node.size.formattedBytes).font(.title2.bold())
                        Text("in total").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 6)

                Text("Colour key")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(slices) { slice in
                    legendRow(slice, total: node.size)
                }
            }
            .padding(16)
        }
    }

    private func legendRow(_ slice: Slice, total: Int64) -> some View {
        Button {
            if let child = slice.node { open(child) }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(slice.color).frame(width: 10, height: 10)
                Text(slice.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(slice.size.formattedBytes)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(percent(slice.size, of: total))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slice.node?.canDrillDown == true ? "Click to see what's inside \(slice.name)" : slice.name)
    }

    // MARK: List

    private func itemList(_ items: [FileNode], parent: FileNode, slices: [Slice], hiddenEmpty: Int) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { child in
                    row(child, parent: parent, color: slices.first { $0.id == child.id }?.color)
                    Divider().padding(.leading, 16)
                }
                if hiddenEmpty > 0 {
                    Text("\(hiddenEmpty) empty item\(hiddenEmpty == 1 ? "" : "s") not shown")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding()
                }
            }
        }
        .id(parent.id) // start at the top whenever the folder changes
    }

    private func row(_ node: FileNode, parent: FileNode, color: Color?) -> some View {
        let protection = node.isSynthetic ? "A group of small files, not a single item" : SafetyGuard.protectionReason(for: node.url)
        return HStack(spacing: 10) {
            Toggle("", isOn: checkBinding(node))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(protection != nil)
                .help(protection.map { "Can't be moved to the Trash: \($0)" } ?? "Tick to move this to the Trash")

            Circle()
                .fill(color ?? Color.gray.opacity(0.45))
                .frame(width: 8, height: 8)

            Image(systemName: icon(for: node))
                .foregroundStyle(node.isDirectory ? Color.accentColor : .secondary)
                .frame(width: 18)

            Button {
                open(node)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(FriendlyNames.title(for: node))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if node.isUnreadable {
                                Text("Unreachable due to disk access restrictions")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let detail = FriendlyNames.detail(for: node) {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        SizeBar(fraction: parent.size > 0 ? Double(node.size) / Double(parent.size) : 0)
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(node.isUnreadable && node.size == 0 ? "–" : node.size.formattedBytes).monospacedDigit()
                        Text(percent(node.size, of: parent.size))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 80, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(node.canDrillDown ? Color.secondary : Color.clear)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.canDrillDown ? "Click to see what's inside" : "Click to show it in Finder")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contextMenu {
            if !node.isSynthetic {
                Button("Show in Finder") { revealInFinder(node.url) }
            }
        }
    }

    private func actionBar(for node: FileNode) -> some View {
        let chosen = node.children.filter { checked.contains($0.id) }
        let total = chosen.reduce(Int64(0)) { $0 + $1.size }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                if chosen.isEmpty {
                    Text("Tick anything you no longer need, then press Move to Trash.")
                    Text("Nothing is deleted until you empty the Trash yourself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(chosen.count) ticked · \(total.formattedBytes) to free").font(.headline)
                    Text("You'll see the full list before anything moves.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Move to Trash…") {
                review = ReviewBatch(items: chosen.map {
                    CleanupItem(url: $0.url, title: FriendlyNames.title(for: $0), size: $0.size)
                })
            }
            .buttonStyle(.borderedProminent)
            .disabled(chosen.isEmpty)
        }
        .padding(12)
    }

    // MARK: - Helpers

    private func checkBinding(_ node: FileNode) -> Binding<Bool> {
        Binding(
            get: { checked.contains(node.id) },
            set: { on in
                if on { checked.insert(node.id) } else { checked.remove(node.id) }
            }
        )
    }

    private func percent(_ size: Int64, of total: Int64) -> String {
        guard total > 0, size > 0 else { return "" }
        let p = Double(size) / Double(total) * 100
        return p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }

    private func icon(for node: FileNode) -> String {
        if node.isSynthetic { return "doc.on.doc" }
        if node.isDirectory { return node.url.pathExtension == "app" ? "app" : "folder.fill" }
        return "doc"
    }

    private func open(_ node: FileNode) {
        if node.canDrillDown {
            path.append(node)
            checked = []
        } else if !node.isSynthetic {
            revealInFinder(node.url)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url {
            scan.startScan(at: url)
        }
    }
}
