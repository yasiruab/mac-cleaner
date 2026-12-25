import SwiftUI

/// Single files worth a look: the biggest, the ones not opened in months, and exact copies.
struct FilesView: View {
    enum Mode: String, CaseIterable {
        case biggest = "Biggest"
        case unopened = "Unopened"
        case copies = "Copies"

        var help: String {
            switch self {
            case .biggest: "The biggest files, whatever their age"
            case .unopened: "Big files with no sign of use for months"
            case .copies: "Files with exactly the same contents"
            }
        }
    }

    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var files: FilesModel
    @EnvironmentObject private var log: LogStore
    @State private var mode: Mode = .biggest
    @State private var thresholdMB = 100
    @State private var idleDays = 90
    @State private var selection: Set<LargeFile.ID> = []
    @State private var tickedCopies: Set<String> = []
    @State private var changedNote = false
    @State private var review: ReviewBatch?

    private let thresholds = [50, 100, 250, 500, 1000, 5000]

    /// What the loading of extra facts depends on.
    private struct Trigger: Equatable {
        let mode: Mode
        let scannedAt: Date?
        let isScanning: Bool
    }

    private var bigFiles: [LargeFile] {
        scan.largeFiles.filter { file in
            file.size >= Int64(thresholdMB) * 1_000_000
                && (mode != .unopened || files.uses[file.url.path]?.isUnopened(forDays: idleDays) == true)
        }
    }

    var body: some View {
        let big = mode == .copies ? [] : bigFiles
        SweepScreen {
            modeSwitch.padding(.bottom, 18) // first, so it never moves between lists
            if mode == .copies {
                copiesSide
            } else {
                bigSide(big, chosen: big.filter { selection.contains($0.id) })
            }
        } content: {
            if scan.root == nil {
                EmptyNote(title: scan.isScanning ? "Still scanning" : "Run a scan first",
                          message: "Files are collected while the Space Map scans.") {
                    if !scan.isScanning {
                        Button("Scan home folder") { scan.startScan(at: Paths.home) }
                            .buttonStyle(PillButtonStyle(filled: true))
                    }
                }
            } else if mode == .copies {
                copiesContent
            } else if !big.isEmpty {
                bigList(big)
            } else if mode == .unopened && files.isReadingUses {
                EmptyNote(title: "Checking dates", message: "Looking up when each big file was last used.")
            } else {
                EmptyNote(title: mode == .unopened ? "Nothing this big and unopened" : "No files this big",
                          message: "Pick a smaller size on the left to see more.")
            }
        }
        .task(id: Trigger(mode: mode, scannedAt: scan.scannedAt, isScanning: scan.isScanning)) {
            guard let root = scan.root, let scannedAt = scan.scannedAt else { return }
            if mode == .copies {
                await files.compareIfNeeded(root: root, scannedAt: scannedAt)
            } else {
                await files.readUses(of: scan.largeFiles)
            }
        }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                files.removeItems(atPaths: moved)
                selection = []
                tickedCopies = []
            }
            .environmentObject(log)
        }
    }

    // MARK: - Left column

    private var modeSwitch: some View {
        HStack(spacing: 0) {
            ForEach(Mode.allCases, id: \.self) { item in
                Button { mode = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(mode == item ? Theme.ink : Theme.cream)
                        .frame(width: 71, height: 30)
                        .background(Capsule().fill(mode == item ? Theme.cream : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.raised))
    }

    private func sideNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
    }

    @ViewBuilder
    private func bigSide(_ shown: [LargeFile], chosen: [LargeFile]) -> some View {
        if chosen.isEmpty {
            let what = mode == .unopened ? "with no sign of use for \(period(idleDays))" : "bigger than \(label(thresholdMB))"
            Headline(bytes: shown.reduce(0) { $0 + $1.size },
                     caption: "in \(shown.count) file\(shown.count == 1 ? "" : "s") \(what).")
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
            ForEach(thresholds, id: \.self) { Text(label($0)).tag($0) }
        }
        .fixedSize()
        .padding(.top, 14)
        if mode == .unopened {
            Picker("Unopened for", selection: $idleDays) {
                ForEach([90, 180, 365], id: \.self) { Text(period($0)).tag($0) }
            }
            .fixedSize()
            .padding(.top, 8)
            sideNote("macOS doesn't record every opening, so check before you sweep. Files that belong to apps are left out.")
        }
    }

    private func label(_ mb: Int) -> String { mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB" }

    private func period(_ days: Int) -> String { days == 365 ? "1 year" : "\(days / 30) months" }

    @ViewBuilder
    private var copiesSide: some View {
        let freed = files.groups.reduce(Int64(0)) { $0 + $1.freed(byRemoving: tickedCopies) }
        let suggested = files.groups.reduce(into: Set<String>()) { $0.formUnion($1.suggestedRemovals) }
        if tickedCopies.isEmpty {
            Headline(bytes: files.groups.reduce(0) { $0 + $1.freed(byRemoving: suggested) },
                     caption: "to win back by keeping one copy of each file.")
        } else {
            Headline(bytes: freed,
                     caption: "freed by \(tickedCopies.count) ticked cop\(tickedCopies.count == 1 ? "y" : "ies"), ready to sweep.")
        }
        Button("Sweep to Trash…", action: reviewCopies)
            .buttonStyle(PillButtonStyle(filled: true))
            .disabled(tickedCopies.isEmpty || files.isComparing)
            .padding(.top, 18)
        HStack(spacing: 12) {
            Button("Tick extras") { tickedCopies = suggested }
                .disabled(suggested.isEmpty || tickedCopies == suggested)
                .help("Ticks every extra copy that would free space, and keeps one of each file")
            Button("Untick all") { tickedCopies = [] }
                .disabled(tickedCopies.isEmpty)
            if !files.isComparing, let root = scan.root, let scannedAt = scan.scannedAt {
                Button("Check again") {
                    tickedCopies = []
                    files.compare(root: root, scannedAt: scannedAt)
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(Theme.cream)
        .padding(.top, 14)
        if changedNote {
            sideNote("Some files changed since they were compared, so they were unticked. Look over the list and try again.")
        } else {
            sideNote("Only files over 1 MB with identical contents. Copies inside apps and code projects are left out.")
        }
    }

    /// Checks the files once more, so the last good copy can never be swept by mistake.
    private func reviewCopies() {
        Task {
            await files.dropMissing()
            let wanted = tickedCopies
            tickedCopies.formIntersection(files.groups.flatMap { $0.copies.map(\.path) })
            for group in files.groups where group.copies.allSatisfy({ tickedCopies.contains($0.path) }) {
                // The copy that was meant to stay is gone.
                tickedCopies.subtract(group.copies.map(\.path))
            }
            changedNote = tickedCopies != wanted
            guard !changedNote, !tickedCopies.isEmpty else { return }
            review = ReviewBatch(items: files.groups.flatMap { group -> [CleanupItem] in
                let freed = group.freedPerCopy(removing: tickedCopies)
                return group.copies.filter { tickedCopies.contains($0.path) }
                    .map { CleanupItem(url: $0.url, size: freed[$0.path] ?? 0) }
            })
        }
    }

    // MARK: - Big files

    private func scrollingList<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        ScrollView {
            LazyVStack(spacing: 6) { rows() }
                .padding(.top, 44)
                .padding(.trailing, 24)
                .padding(.bottom, 24)
        }
    }

    private func bigList(_ shown: [LargeFile]) -> some View {
        let biggest = Double(max(shown.map(\.size).max() ?? 1, 1))
        return scrollingList {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, file in
                row(file, share: Double(file.size) / biggest, color: Theme.bristles[index % Theme.bristles.count])
            }
        }
    }

    private func row(_ file: LargeFile, share: Double, color: Color) -> some View {
        let reason = SafetyGuard.protectionReason(for: file.url)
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
                    if let use = files.uses[file.url.path], let text = useText(use) {
                        Text(text).foregroundStyle(Theme.soft).layoutPriority(1)
                    }
                    Text(file.url.deletingLastPathComponent().displayPath).foregroundStyle(Theme.muted)
                        .help(file.url.displayPath)
                    if let reason {
                        Text(reason).foregroundStyle(Theme.yellow).layoutPriority(1)
                    }
                }
                .font(.system(size: 12))
                SizeBar(fraction: share, color: color)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Text(file.size.formattedBytes)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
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

    private func useText(_ use: FileUse) -> String? {
        if let opened = use.opened, opened >= use.touched ?? .distantPast { return "Last opened \(day(opened))" }
        return use.touched.map { "Last changed or added \(day($0))" }
    }

    private func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    // MARK: - Copies

    @ViewBuilder
    private var copiesContent: some View {
        if files.isComparing {
            VStack(spacing: 18) {
                SweepingBroom().frame(width: 360, height: 280)
                Text("Comparing files").font(Theme.display(22))
                Text(files.bytesToCompare == 0
                     ? "Looking for files of the same size"
                     : "Read \(files.comparedBytes.formattedBytes) of \(files.bytesToCompare.formattedBytes)")
                    .foregroundStyle(Theme.soft)
                    .monospacedDigit()
                Button("Stop") { files.stop() }
                    .buttonStyle(PillButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if files.comparedScan == nil {
            EmptyNote(title: "Not compared yet", message: "Press Check again to look for files with the same contents.")
        } else if files.groups.isEmpty {
            EmptyNote(title: "No copies found", message: "None of your files over 1 MB have the same contents.")
        } else {
            scrollingList {
                ForEach(Array(files.groups.enumerated()), id: \.element.id) { index, group in
                    groupCard(group, color: Theme.bristles[index % Theme.bristles.count])
                }
            }
        }
    }

    private func groupCard(_ group: CopyGroup, color: Color) -> some View {
        let first = group.copies[0]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Capsule().fill(color).frame(width: 7, height: 18)
                Text((group.suggestedKeep ?? first).url.lastPathComponent)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(group.copies.count) copies, \(first.allocated.formattedBytes) each")
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            ForEach(group.copies) { copyRow($0, in: group) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
    }

    private func copyRow(_ copy: FileCopy, in group: CopyGroup) -> some View {
        let isTicked = tickedCopies.contains(copy.path)
        let protection = SafetyGuard.protectionReason(for: copy.url)
        let isLast = !isTicked && group.copies.allSatisfy { $0 == copy || tickedCopies.contains($0.path) }
        let sharesSpace = copy.sharers > 1
        return HStack(spacing: 14) {
            RowTick(isOn: Binding(
                get: { tickedCopies.contains(copy.path) },
                set: { on in
                    changedNote = false
                    if on { tickedCopies.insert(copy.path) } else { tickedCopies.remove(copy.path) }
                }
            ), name: copy.url.displayPath, blockedReason: protection ?? (isLast ? "One copy has to stay" : nil))
            VStack(alignment: .leading, spacing: 2) {
                Text(copy.url.lastPathComponent).font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    Text(copy.url.deletingLastPathComponent().displayPath).foregroundStyle(Theme.muted)
                        .help(copy.url.displayPath)
                    if let protection {
                        Text(protection).foregroundStyle(Theme.yellow).layoutPriority(1)
                    } else if isLast {
                        Text("Stays").foregroundStyle(Theme.mint).layoutPriority(1)
                    }
                    if sharesSpace {
                        Text("Shares its space")
                            .foregroundStyle(Theme.soft)
                            .layoutPriority(1)
                            .help("macOS stores these copies once, so removing just one frees nothing")
                    }
                }
                .font(.system(size: 12))
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            FinderButton(url: copy.url)
        }
        .contextMenu {
            Button("Show in Finder") { revealInFinder(copy.url) }
        }
    }
}
