import AppKit
import SwiftUI

/// Installed apps by size, with when each was last used. Ticked apps can be moved to the Trash.
struct AppsView: View {
    enum Order: String, CaseIterable {
        case size = "Biggest"
        case unused = "Least used"
    }

    @EnvironmentObject private var model: AppsModel
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var log: LogStore
    @State private var order: Order = .size
    @State private var ticked: Set<InstalledApp.ID> = []
    @State private var review: ReviewBatch?
    @State private var isPreparing = false

    private var chosen: [InstalledApp] { model.apps.filter { ticked.contains($0.id) && blockedReason($0) == nil } }

    private func blockedReason(_ app: InstalledApp) -> String? {
        SafetyGuard.protectionReason(for: app.url, as: .app)
    }

    var body: some View {
        SweepScreen {
            side
        } content: {
            if model.apps.isEmpty {
                EmptyNote(title: model.isLoading || model.measuredAt == nil ? "Measuring your apps" : "No apps found",
                          message: progressText ?? "Nothing in your Applications folders could be measured.")
            } else {
                list(sorted)
            }
        }
        .onAppear { model.refreshIfStale() }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                scan.removeItems(atPaths: moved)
                cleanup.removeItems(atPaths: moved)
                model.removeItems(atPaths: moved)
                ticked = []
            }
            .environmentObject(log)
        }
    }

    private func prepareReview(_ apps: [InstalledApp]) {
        isPreparing = true
        Task {
            let items = await Task.detached(priority: .userInitiated) { AppInventory.removalItems(for: apps) }.value
            isPreparing = false
            var note = "Finder moves the apps. macOS may ask if Whiskling can control Finder, or for your password."
            if apps.contains(where: \.keepsDataPrivate) {
                note += " Data macOS keeps private stays where it is."
            }
            review = ReviewBatch(items: items, note: note)
        }
    }

    // MARK: - Left column

    @ViewBuilder
    private var side: some View {
        let chosen = chosen
        if chosen.isEmpty {
            Headline(bytes: model.totalSize,
                     caption: "in \(model.apps.count) app\(model.apps.count == 1 ? "" : "s") and the data Whiskling can reach, not counting apps built into macOS.")
            Button("Measure again") { model.refresh() }
                .buttonStyle(PillButtonStyle())
                .disabled(model.isLoading)
                .padding(.top, 18)
        } else {
            Headline(bytes: chosen.reduce(0) { $0 + $1.totalSize },
                     caption: "in \(chosen.count) ticked app\(chosen.count == 1 ? "" : "s") and the data they keep.")
            Button(isPreparing ? "Checking…" : "Sweep to Trash…") { prepareReview(chosen) }
                .buttonStyle(PillButtonStyle(filled: true))
                .disabled(isPreparing)
                .padding(.top, 18)
        }
        Text(progressText ?? measuredText)
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
            .padding(.top, 8)
        orderSwitch
            .padding(.top, 16)
        if !model.apps.isEmpty {
            Text(historyNote)
                .font(.system(size: 12))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
    }

    private var orderSwitch: some View {
        HStack(spacing: 0) {
            ForEach(Order.allCases, id: \.self) { item in
                Button { order = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(order == item ? Theme.ink : Theme.cream)
                        .frame(width: 92, height: 30)
                        .background(Capsule().fill(order == item ? Theme.cream : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item == .size ? "Biggest apps first" : "Apps not used for longest first")
                .accessibilityAddTraits(order == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.raised))
    }

    private var progressText: String? {
        guard model.isLoading else { return nil }
        return model.totalCount == 0 ? "Finding apps…" : "Measured \(model.measuredCount) of \(model.totalCount)…"
    }

    private var measuredText: String {
        guard let date = model.measuredAt else { return "" }
        return "Measured \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    private var historyNote: String {
        let hardlyUsed = model.apps.filter { model.usage(of: $0).isHardlyUsed }
        var parts: [String] = []
        if !hardlyUsed.isEmpty {
            let size = hardlyUsed.reduce(Int64(0)) { $0 + $1.totalSize }.formattedBytes
            let count = hardlyUsed.count == 1 ? "1 app looks" : "\(hardlyUsed.count) apps look"
            parts.append("\(count) hardly used (\(size)): no sign of use for \(AppUsage.idleDays) days.")
        }
        if let start = model.historyStart, start > AppUsage.cutoff() {
            parts.append("macOS's own record starts on \(day(start)). \"Around\" dates are estimates from each app's files.")
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - List

    private var sorted: [InstalledApp] {
        switch order {
        case .size:
            return model.apps
        case .unused:
            // Longest ago first, bigger apps winning ties. Unknown ones come after the
            // dated ones, and open ones last.
            return model.apps.sorted { a, b in
                let x = lastUse(a), y = lastUse(b)
                return x == y ? a.totalSize > b.totalSize : x < y
            }
        }
    }

    private func lastUse(_ app: InstalledApp) -> Date {
        switch model.usage(of: app).evidence {
        case .openNow: .distantFuture
        case .used(let date), .active(let date, _): date
        case .unknown: Date.distantFuture.addingTimeInterval(-1)
        }
    }

    private func list(_ apps: [InstalledApp]) -> some View {
        let biggest = Double(max(apps.map(\.totalSize).max() ?? 1, 1))
        return ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                    row(app, share: Double(app.totalSize) / biggest, color: Theme.bristles[index % Theme.bristles.count])
                }
            }
            .padding(.top, 44)
            .padding(.trailing, 24)
            .padding(.bottom, 24)
        }
    }

    private func row(_ app: InstalledApp, share: Double, color: Color) -> some View {
        HStack(spacing: 14) {
            RowTick(isOn: Binding(
                get: { ticked.contains(app.id) },
                set: { on in
                    if on { ticked.insert(app.id) } else { ticked.remove(app.id) }
                }
            ), name: app.name, blockedReason: blockedReason(app))
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 15, weight: .bold))
                HStack(spacing: 8) {
                    usageLabel(model.usage(of: app)).layoutPriority(1)
                    if let extra = supportText(app) {
                        Text(extra).foregroundStyle(Theme.muted)
                    }
                }
                .font(.system(size: 12))
                SizeBar(fraction: share, color: color)
            }
            .lineLimit(1)
            Text(app.totalSize.formattedBytes)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .frame(width: 92, alignment: .trailing)
            FinderButton(url: app.url)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
        .contextMenu {
            Button("Show in Finder") { revealInFinder(app.url) }
        }
    }

    @ViewBuilder
    private func usageLabel(_ usage: AppUsage) -> some View {
        if usage.isHardlyUsed {
            Text("Hardly used").fontWeight(.bold).foregroundStyle(Theme.yellow)
        }
        switch usage.evidence {
        case .openNow:
            Text("Open now").foregroundStyle(Theme.mint)
        case .used(let date):
            Text("Last used \(day(date))").foregroundStyle(Theme.soft)
        case .active(let date, let orLater):
            Text(orLater ? "Last used \(day(date)) or later" : "Last used around \(day(date))")
                .foregroundStyle(Theme.soft)
                .help("Estimated from when the app last changed its own files")
        case .unknown:
            Text("Last use unknown").foregroundStyle(Theme.muted)
        }
    }

    /// How the size on the right splits between the app and the data it keeps elsewhere.
    private func supportText(_ app: InstalledApp) -> String? {
        if app.supportBlocked {
            return app.supportSize >= 1_000_000
                ? "\(app.size.formattedBytes) app + \(app.supportSize.formattedBytes) data, some unreachable"
                : "Data unreachable, not counted"
        }
        if app.keepsDataPrivate { return "Data private, not counted" }
        return app.supportSize >= 1_000_000 ? "\(app.size.formattedBytes) app + \(app.supportSize.formattedBytes) data" : nil
    }

    private func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
