import AppKit
import Charts
import SwiftUI

struct SpaceMapView: View {
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var log: LogStore
    @State private var path: [FileNode] = []
    @State private var selection: Set<FileNode.ID> = []
    @State private var review: ReviewBatch?

    private var current: FileNode? { path.last ?? scan.root }

    var body: some View {
        VStack(spacing: 0) {
            if scan.isScanning {
                scanningView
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
                selection = []
            }
            .environmentObject(log)
        }
        .onChange(of: scan.root) { _, _ in
            path = []
            selection = []
        }
    }

    // MARK: Pieces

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
            Button("Stop Scan") { scan.cancel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(for node: FileNode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            breadcrumb
            HSplitView {
                chart(for: node)
                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
                    .padding()
                list(for: node)
                    .frame(minWidth: 380)
            }
            Divider()
            actionBar(for: node)
        }
        .id(scan.revision)
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let root = scan.root {
                    Button(root.url.displayPath) { path = []; selection = [] }
                        .buttonStyle(.link)
                }
                ForEach(Array(path.enumerated()), id: \.element.id) { index, node in
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    Button(node.name) {
                        path = Array(path.prefix(index + 1))
                        selection = []
                    }
                    .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private struct Slice: Identifiable {
        let id: Int
        let name: String
        let size: Int64
    }

    private func slices(for node: FileNode) -> [Slice] {
        let top = node.children.prefix(8)
        var result = top.enumerated().map { Slice(id: $0.offset, name: $0.element.name, size: $0.element.size) }
        let rest = node.children.dropFirst(8).reduce(Int64(0)) { $0 + $1.size }
        if rest > 0 { result.append(Slice(id: 99, name: "Everything else", size: rest)) }
        return result
    }

    private func chart(for node: FileNode) -> some View {
        VStack {
            Chart(slices(for: node)) { slice in
                SectorMark(
                    angle: .value("Size", Double(slice.size)),
                    innerRadius: .ratio(0.58),
                    angularInset: 1
                )
                .foregroundStyle(by: .value("Item", slice.name))
                .cornerRadius(3)
            }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
            .chartBackground { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame {
                        let rect = geo[frame]
                        VStack(spacing: 2) {
                            Text(node.size.formattedBytes).font(.title2.bold())
                            Text(node.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: rect.width * 0.5)
                        .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
        }
    }

    private func list(for node: FileNode) -> some View {
        List(node.children, selection: $selection) { child in
            row(child, parentSize: node.size)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { drill(into: child) }
                .contextMenu {
                    if child.canDrillDown {
                        Button("Open") { drill(into: child) }
                    }
                    if !child.isSynthetic {
                        Button("Reveal in Finder") { revealInFinder(child.url) }
                        Divider()
                        Button("Move to Trash…") { reviewNodes([child]) }
                            .disabled(!SafetyGuard.isAllowed(child.url))
                    }
                }
        }
    }

    private func row(_ node: FileNode, parentSize: Int64) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(for: node))
                .foregroundStyle(node.isDirectory ? Color.accentColor : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    if node.isUnreadable {
                        Text("no access").font(.caption2).foregroundStyle(.orange)
                    }
                }
                SizeBar(fraction: parentSize > 0 ? Double(node.size) / Double(parentSize) : 0)
            }
            Text(node.size.formattedBytes)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
            if node.canDrillDown {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private func actionBar(for node: FileNode) -> some View {
        let chosen = node.children.filter { selection.contains($0.id) && !$0.isSynthetic }
        let total = chosen.reduce(Int64(0)) { $0 + $1.size }
        return HStack {
            Text(chosen.isEmpty ? "Double-click a folder to open it. Select items to move them to the Trash."
                                : "\(chosen.count) selected · \(total.formattedBytes)")
                .foregroundStyle(.secondary)
            Spacer()
            if let scannedAt = scan.scannedAt {
                Text("Scanned \(scannedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            Button("Reveal in Finder") { chosen.forEach { revealInFinder($0.url) } }
                .disabled(chosen.isEmpty)
            Button("Review & Move to Trash…") { reviewNodes(chosen) }
                .buttonStyle(.borderedProminent)
                .disabled(chosen.isEmpty)
        }
        .padding(12)
    }

    // MARK: Actions

    private func icon(for node: FileNode) -> String {
        if node.isSynthetic { return "doc.on.doc" }
        if node.isDirectory { return node.url.pathExtension == "app" ? "app" : "folder.fill" }
        return "doc"
    }

    private func drill(into node: FileNode) {
        guard node.canDrillDown else { return }
        path.append(node)
        selection = []
    }

    private func reviewNodes(_ nodes: [FileNode]) {
        let items = nodes.filter { !$0.isSynthetic }.map { CleanupItem(url: $0.url, title: $0.name, size: $0.size) }
        guard !items.isEmpty else { return }
        review = ReviewBatch(items: items)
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
