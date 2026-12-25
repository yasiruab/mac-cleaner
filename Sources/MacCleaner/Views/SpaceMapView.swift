import AppKit
import SwiftUI

/// Shows what takes space in a folder: a broom whose bristles are the biggest
/// items, or the same items as a list, biggest first, with matching colours.
struct SpaceMapView: View {
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var log: LogStore
    @EnvironmentObject private var navigator: Navigator
    @AppStorage("spaceMapShowsList") private var showsList = false
    @State private var path: [FileNode] = []
    @State private var checked: Set<FileNode.ID> = []
    @State private var review: ReviewBatch?
    @State private var pointedAt: String?

    private var current: FileNode? { path.last ?? scan.root }

    var body: some View {
        SweepScreen {
            side
        } content: {
            if scan.isScanning {
                scanningView
            } else if scan.isLoadingSaved && scan.root == nil {
                ProgressView("Loading your last scan…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let current {
                results(for: current)
            } else {
                EmptyNote(title: "Nothing scanned yet",
                          message: "Scan your home folder to see which folders and files take the most space.") {
                    Button("Scan home folder") { scan.startScan(at: Paths.home) }
                        .buttonStyle(PillButtonStyle(filled: true))
                }
            }
        }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                checked = []
            }
            .environmentObject(log)
        }
        .onAppear {
            path = navigator.openOnSpaceMap
            navigator.openOnSpaceMap = []
        }
        .onChange(of: scan.root) { _, _ in
            path = []
            checked = []
            pointedAt = nil
        }
    }

    // MARK: - Left column

    @ViewBuilder
    private var side: some View {
        if scan.isScanning {
            Headline(bytes: scan.bytesScanned, caption: "found so far, in \(scan.filesScanned.formatted()) files.")
            Button("Stop scan") { scan.cancel() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 18)
        } else if let node = current {
            Headline(bytes: node.size, caption: SystemSpace.isPresent(in: node) ? "in use on this Mac." : "in \(title(for: node)).")
                .help(node.url.displayPath)
            if !path.isEmpty {
                Button {
                    goBack()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut("[", modifiers: .command)
                .help("Go back up one folder")
                .padding(.top, 18)
            } else {
                HStack(spacing: 8) {
                    Button("Rescan") {
                        if let url = scan.scannedURL { scan.startScan(at: url) }
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("Scan this again to get up-to-date sizes")
                    scanMenu
                }
                .padding(.top, 18)
            }
            if let scannedAt = scan.scannedAt {
                Text("Last scanned \(scannedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 12)
            }
        } else {
            scanMenu
        }
        FreeSpaceView()
            .id(scan.scannedAt) // read again after a scan
            .padding(.top, 24)
    }

    private var scanMenu: some View {
        Menu {
            Button("Home folder") { scan.startScan(at: Paths.home) }
            Button("Choose a folder…") { chooseFolder() }
            Button("Whole disk") { scan.startScan(at: URL(fileURLWithPath: "/")) }
        } label: {
            Text("Scan…")
        }
        .menuStyle(.button)
        .buttonStyle(PillButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose what to scan")
    }

    // MARK: - Scanning

    private var scanningView: some View {
        VStack(spacing: 18) {
            SweepingBroom().frame(width: 420, height: 320)
            Text("Sweeping through your files").font(Theme.display(24))
            Text(scan.currentPath)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 460)
            Text(scan.isStalled
                 ? "Waiting for macOS. It may be asking if Whiskling can access this folder. Either answer is fine, and the scan carries on."
                 : "A full home folder can take a few minutes.")
                .foregroundStyle(scan.isStalled ? Theme.yellow : Theme.soft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Results

    private func results(for node: FileNode) -> some View {
        let slices = makeSlices(for: node)
        // Nothing to draw when every item is empty or unreadable.
        let asList = showsList || slices.isEmpty
        return VStack(spacing: 0) {
            if asList {
                itemList(node, slices: slices)
            } else {
                BroomView(slices: slices,
                          highlighted: pointedAt,
                          onHover: { pointedAt = $0.id },
                          onOpen: { slice in
                              if let child = slice.node { open(child) } else { showsList = true }
                          },
                          canTick: { blockedReason($0) == nil },
                          isTicked: { checked.contains($0.id) },
                          onTick: { toggle($0) })
                    .id(node.id) // fan out again whenever the folder changes
                    .padding(.trailing, 20)
            }
            bottomBar(for: node, slices: slices, asList: asList)
        }
    }

    private func title(for node: FileNode) -> String {
        if !node.isSynthetic, node.url.canonicalPath == Paths.home.canonicalPath {
            return node.children.contains { $0.url.path == "/Applications" } ? "your home folder and apps" : "your home folder"
        }
        if !node.isSynthetic, node.url.path == "/" { return "your whole disk" }
        return FriendlyNames.title(for: node)
    }

    private func makeSlices(for node: FileNode) -> [BroomSlice] {
        let items = node.children.filter { $0.size > 0 }
        let total = max(items.reduce(Int64(0)) { $0 + $1.size }, 1)
        // Slivers are unreadable as bristles, so they go into "Everything else".
        let shown = items.prefix(Theme.bristles.count).filter { Double($0.size) / Double(total) >= 0.03 }
        var result = shown.enumerated().map { index, child in
            BroomSlice(id: child.id.uuidString, node: child, name: FriendlyNames.title(for: child),
                       size: child.size, color: Theme.bristles[index])
        }
        let rest = items.dropFirst(shown.count).reduce(Int64(0)) { $0 + $1.size }
        if rest > 0 {
            result.append(BroomSlice(id: "rest", node: nil, name: "Everything else", size: rest, color: Theme.grey))
        }
        return result
    }

    // MARK: Bottom bar

    private func bottomBar(for node: FileNode, slices: [BroomSlice], asList: Bool) -> some View {
        let chosen = node.children.filter { checked.contains($0.id) }
        let chosenTotal = chosen.reduce(Int64(0)) { $0 + $1.size }
        let slice = slices.first { $0.id == pointedAt } ?? slices.first

        return HStack(spacing: 14) {
            if !chosen.isEmpty {
                barText("\(chosen.count) ticked, \(chosenTotal.formattedBytes) to free",
                        "You see the full list before anything moves.")
                Spacer(minLength: 8)
                Button("Sweep to Trash…") {
                    review = ReviewBatch(items: chosen.map {
                        CleanupItem(url: $0.url, title: FriendlyNames.title(for: $0), size: $0.size)
                    })
                }
                .buttonStyle(PillButtonStyle(filled: true))
            } else if asList, node.isSynthetic, node.name == SystemSpace.hiddenTitle {
                barText("macOS only gives the total for these",
                        "Click one to show it in Finder.")
                Spacer(minLength: 8)
            } else if asList, SystemSpace.contains(node) {
                barText("Part of macOS, or shared on this Mac",
                        "Nothing here can be moved to the Trash from Whiskling.")
                Spacer(minLength: 8)
            } else if asList {
                barText("Tick anything you no longer need",
                        "Nothing is deleted until you empty the Trash yourself.")
                Spacer(minLength: 8)
            } else if let slice {
                Capsule().fill(slice.color).frame(width: 10, height: 38)
                barText("\(slice.name) takes \(percent(slice.size, of: node.size)) of the space",
                        slice.node.flatMap { FriendlyNames.detail(for: $0) } ?? hint(for: slice))
                Spacer(minLength: 8)
            }
            viewSwitch(asList: asList, canDraw: !slices.isEmpty)
        }
        .padding(.leading, 8)
        .padding(.trailing, 24)
        .frame(height: 74)
        .padding(.bottom, 10)
    }

    private func hint(for slice: BroomSlice) -> String {
        guard let node = slice.node else { return "Smaller items added together. Click to see them as a list." }
        return node.canDrillDown ? "Click to see what's inside." : "Click to show it in Finder."
    }

    private func barText(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .bold)).truncationMode(.middle)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.soft)
        }
        .lineLimit(1)
    }

    private func viewSwitch(asList: Bool, canDraw: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { list in
                Button {
                    showsList = list
                } label: {
                    Text(list ? "List" : "Broom")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(asList == list ? Theme.ink : Theme.cream)
                        .frame(width: 64, height: 30)
                        .background(Capsule().fill(asList == list ? Theme.cream : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!list && !canDraw)
                .accessibilityAddTraits(asList == list ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.raised))
    }

    // MARK: List

    private func itemList(_ node: FileNode, slices: [BroomSlice]) -> some View {
        // Folders macOS wouldn't let us read stay in the list (marked as
        // unreachable) so it's clear they weren't counted.
        let items = node.children.filter { $0.size > 0 || $0.isUnreadable }
        let hiddenEmpty = node.children.count - items.count
        let colors = Dictionary(slices.compactMap { s in s.node.map { ($0.id, s.color) } }, uniquingKeysWith: { a, _ in a })

        return ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(items) { child in
                    row(child, parent: node, color: colors[child.id] ?? Theme.grey)
                }
                if hiddenEmpty > 0 {
                    Text("\(hiddenEmpty) empty item\(hiddenEmpty == 1 ? "" : "s") not shown")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding()
                }
            }
            .padding(.trailing, 24)
            .padding(.top, 44)
            .padding(.bottom, 8)
        }
        .id(node.id) // start at the top whenever the folder changes
    }

    private func row(_ node: FileNode, parent: FileNode, color: Color) -> some View {
        HStack(spacing: 14) {
            RowTick(isOn: Binding(get: { checked.contains(node.id) }, set: { _ in toggle(node) }),
                    name: FriendlyNames.title(for: node),
                    blockedReason: blockedReason(node))
            Button {
                open(node)
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(FriendlyNames.title(for: node))
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if node.isUnreadable {
                            Label("Unreachable due to disk access restrictions", systemImage: "lock")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        } else if let detail = FriendlyNames.detail(for: node) {
                            Text(detail)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        SizeBar(fraction: parent.size > 0 ? Double(node.size) / Double(parent.size) : 0, color: color)
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(node.isUnreadable && node.size == 0 ? "–" : node.size.formattedBytes)
                            .font(.system(size: 15, weight: .bold))
                        Text(percent(node.size, of: parent.size))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    .monospacedDigit()
                    .frame(width: 84, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(node.canDrillDown ? Theme.muted : .clear)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.canDrillDown ? "Click to see what's inside" : node.isSynthetic ? "" : "Click to show it in Finder")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
        .contextMenu {
            if !node.isSynthetic {
                Button("Show in Finder") { revealInFinder(node.url) }
            }
        }
    }

    // MARK: - Helpers

    private func blockedReason(_ node: FileNode) -> String? {
        if node.isSynthetic {
            return node.isDirectory ? "Part of macOS, or private" : "A group of small files, not a single item"
        }
        // Never offer to move what can't be shown in the review first.
        if node.isUnreadable { return "Whiskling can't see what's inside" }
        return SafetyGuard.protectionReason(for: node.url)
    }

    private func toggle(_ node: FileNode) {
        if checked.contains(node.id) { checked.remove(node.id) } else { checked.insert(node.id) }
    }

    private func percent(_ size: Int64, of total: Int64) -> String {
        guard total > 0, size > 0 else { return "" }
        let p = Double(size) / Double(total) * 100
        return p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }

    private func goBack() {
        path.removeLast()
        checked = []
        pointedAt = nil
    }

    private func open(_ node: FileNode) {
        if node.canDrillDown {
            path.append(node)
            checked = []
            pointedAt = nil
        } else if node.isSynthetic {
            showsList = true
        } else {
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
