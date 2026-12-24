import SwiftUI

private extension CleanupCategoryID {
    /// Short enough to fit on a bristle. The full explanation is on the item list.
    var shortNote: String {
        switch self {
        case .userCaches: "Apps rebuild these when they need them"
        case .logs: "Old activity notes from your apps"
        case .xcode: "Build files Xcode makes again"
        case .devCaches: "Packages your tools can fetch again"
        case .downloads: "Installers, and things you got a while ago"
        }
    }

    var color: Color {
        switch self {
        case .userCaches: Theme.coral
        case .xcode: Theme.amber
        case .downloads: Theme.yellow
        case .devCaches: Theme.mint
        case .logs: Theme.blue
        }
    }
}

/// Things that are usually safe to remove, drawn as five hanging bristles.
/// The longer the bristle, the more space it takes. Filled means ticked.
struct CleanupView: View {
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var log: LogStore
    @State private var review: ReviewBatch?
    @State private var opened: CleanupCategoryID?

    /// Biggest first.
    private var categories: [CleanupCategoryID] {
        CleanupCategoryID.allCases.sorted { cleanup.total(of: $0) > cleanup.total(of: $1) }
    }

    private var grandTotal: Int64 {
        CleanupCategoryID.allCases.reduce(0) { $0 + cleanup.total(of: $1) }
    }

    private var isMeasuring: Bool { cleanup.items.isEmpty }

    var body: some View {
        SweepScreen {
            side
        } content: {
            if isMeasuring {
                VStack(spacing: 18) {
                    SweepingBroom().frame(width: 360, height: 280)
                    Text("Measuring caches, logs and downloads").font(Theme.display(22))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let opened {
                itemList(opened)
            } else {
                bristles
            }
        }
        .task {
            // Give saved results a moment to load before measuring from scratch.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if cleanup.items.isEmpty && cleanup.measuredAt == nil { cleanup.refresh() }
        }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                cleanup.removeItems(atPaths: moved)
                scan.removeItems(atPaths: moved)
            }
            .environmentObject(log)
        }
    }

    // MARK: - Left column

    @ViewBuilder
    private var side: some View {
        if isMeasuring {
            Text("One moment").font(Theme.display(24))
        } else {
            if cleanup.selected.isEmpty {
                Headline(bytes: grandTotal, caption: "is usually safe to remove. Click a bristle to tick it.")
            } else {
                Headline(bytes: cleanup.selectedTotal,
                         caption: "ready to sweep, out of \(grandTotal.formattedBytes) that is usually safe to remove.")
            }
            Button("Sweep to Trash…") {
                review = ReviewBatch(items: cleanup.selectedItems)
            }
            .buttonStyle(PillButtonStyle(filled: true))
            .disabled(cleanup.selected.isEmpty)
            .padding(.top, 18)
            HStack(spacing: 14) {
                Button("Untick all") { cleanup.selected = [] }
                    .disabled(cleanup.selected.isEmpty)
                Button(cleanup.isLoading ? "Measuring…" : "Measure again") { cleanup.refresh() }
                    .disabled(cleanup.isLoading)
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.cream)
            .padding(.top, 14)
            if let measuredAt = cleanup.measuredAt {
                Text("Measured \(measuredAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 10)
            }
        }
    }

    // MARK: - Bristles

    private var bristles: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.cream)
                .frame(height: 40)
                .background(alignment: .bottom) {
                    Rectangle().fill(Theme.cream).frame(width: 46, height: 100)
                }
                .padding(.top, 52)
                .accessibilityHidden(true)
            GeometryReader { geo in
                let biggest = Double(max(categories.map { cleanup.total(of: $0) }.max() ?? 1, 1))
                let shortest = min(238, geo.size.height)
                HStack(alignment: .top, spacing: 9) {
                    ForEach(categories) { category in
                        let share = Double(cleanup.total(of: category)) / biggest
                        bristle(category)
                            .frame(height: shortest + (geo.size.height - shortest) * share)
                    }
                }
                .padding(.horizontal, 10)
            }
            .padding(.top, 9)
            trashNote
        }
        .padding(.trailing, 24)
    }

    private func bristle(_ category: CleanupCategoryID) -> some View {
        let items = cleanup.items[category] ?? []
        let mark = mark(for: items)
        let filled = mark != .off
        let text = filled ? Theme.ink : Theme.cream
        let shape = UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 24,
                                           bottomTrailingRadius: 24, topTrailingRadius: 10)
        let size = cleanup.total(of: category)
        return ZStack(alignment: .bottomLeading) {
            Button {
                toggleAll(items)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    TickBox(mark: mark, fill: Theme.ink, tick: category.color, border: Theme.cream)
                    Text(size == 0 ? "0 GB" : size.formattedBytes)
                        .font(Theme.display(20))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(category.title)
                        .font(.system(size: 15, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(items.isEmpty ? "Nothing found" : category.shortNote)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(text)
                .padding(13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(shape.fill(filled ? category.color : Theme.raised))
                .overlay(shape.strokeBorder(category.color, lineWidth: 2))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(items.allSatisfy(\.isProtected))
            .accessibilityLabel("\(category.title), \(size.formattedBytes)")
            .accessibilityValue(mark == .on ? "Ticked" : mark == .some ? "Partly ticked" : "Not ticked")

            if !items.isEmpty {
                Button {
                    opened = category
                } label: {
                    HStack(spacing: 4) {
                        Text("\(items.count) item\(items.count == 1 ? "" : "s")")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .black))
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(text)
                    .padding(13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("See and tick single items")
                .accessibilityLabel("See items in \(category.title)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var trashNote: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Trash: \(FullDiskAccess.isGranted ? cleanup.trashSize.formattedBytes : "size unreachable")")
                    .font(.system(size: 15, weight: .bold))
                    .help(FullDiskAccess.isGranted ? "" : "Unreachable due to disk access restrictions")
                Text("Space is only freed when you empty it. Whiskling never does that for you.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.soft)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Open Trash") { openTrash() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.leading, 10)
        .frame(height: 74)
        .padding(.bottom, 10)
    }

    // MARK: - Items in one category

    private func itemList(_ category: CleanupCategoryID) -> some View {
        let items = cleanup.items[category] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    opened = nil
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(PillButtonStyle())
                Text(category.title).font(Theme.display(22)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Button { toggleAll(items) } label: {
                    TickBox(mark: mark(for: items), fill: category.color)
                }
                .buttonStyle(.plain)
                .disabled(items.allSatisfy(\.isProtected))
                .help("Tick or untick everything here")
                .accessibilityLabel("Tick everything in \(category.title)")
            }
            Text(category.explanation)
                .font(.system(size: 13))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
            if category == .downloads {
                Stepper(value: $cleanup.options.oldDownloadDays, in: 1...365, step: 7) {
                    Text("Counts as old after \(cleanup.options.oldDownloadDays) days. Press Measure again after changing this.")
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.bottom, 12)
            }
            if items.isEmpty {
                EmptyNote(title: "Nothing found", message: "There is nothing to clean up here right now.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { itemRow($0, category: category, biggest: items.map(\.size).max() ?? 1) }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .padding(.top, 44)
        .padding(.trailing, 24)
    }

    private func itemRow(_ item: CleanupItem, category: CleanupCategoryID, biggest: Int64) -> some View {
        HStack(spacing: 14) {
            RowTick(isOn: Binding(
                get: { cleanup.selected.contains(item.id) },
                set: { on in
                    if on { cleanup.selected.insert(item.id) } else { cleanup.selected.remove(item.id) }
                }
            ), name: item.title, blockedReason: item.protectionReason)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 15, weight: .bold))
                Text(item.protectionReason ?? item.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(item.isProtected ? Theme.yellow : Theme.muted)
                SizeBar(fraction: Double(item.size) / Double(max(biggest, 1)), color: category.color)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Text(item.size.formattedBytes)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .frame(width: 84, alignment: .trailing)
            FinderButton(url: item.url)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
    }

    // MARK: Ticking

    private func mark(for items: [CleanupItem]) -> TickBox.Mark {
        let selectable = items.filter { !$0.isProtected }
        let ticked = selectable.filter { cleanup.selected.contains($0.id) }.count
        if ticked == 0 { return .off }
        return ticked == selectable.count ? .on : .some
    }

    private func toggleAll(_ items: [CleanupItem]) {
        let selectable = items.filter { !$0.isProtected }.map(\.id)
        if mark(for: items) == .on {
            cleanup.selected.subtract(selectable)
        } else {
            cleanup.selected.formUnion(selectable)
        }
    }
}

/// Small magnifying glass that shows a file in Finder.
struct FinderButton: View {
    let url: URL

    var body: some View {
        Button { revealInFinder(url) } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.muted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show in Finder")
        .accessibilityLabel("Show in Finder")
    }
}
