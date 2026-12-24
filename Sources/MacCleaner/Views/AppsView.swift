import AppKit
import SwiftUI

/// Installed apps by size, with when each was last used. Only shows; removes nothing.
struct AppsView: View {
    enum Order: String, CaseIterable {
        case size = "Biggest"
        case unused = "Least used"
    }

    @EnvironmentObject private var model: AppsModel
    @State private var order: Order = .size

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
    }

    // MARK: - Left column

    @ViewBuilder
    private var side: some View {
        Headline(bytes: model.totalSize,
                 caption: "in \(model.apps.count) app\(model.apps.count == 1 ? "" : "s") and the data Whiskling can reach, not counting apps built into macOS.")
        Button("Measure again") { model.refresh() }
            .buttonStyle(PillButtonStyle())
            .disabled(model.isLoading)
            .padding(.top, 18)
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
                .help(item == .size ? "Biggest apps first" : "Apps with no recorded use first, then the longest ago")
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
        guard let start = model.historyStart else {
            return "macOS has no record of when apps were used."
        }
        let hardlyUsed = model.apps.filter {
            if case .hardlyUsed = model.usage(of: $0) { return true }
            return false
        }
        if !hardlyUsed.isEmpty {
            let size = hardlyUsed.reduce(Int64(0)) { $0 + $1.totalSize }.formattedBytes
            return "\(hardlyUsed.count) hardly used, taking \(size). That means no use on record for \(AppUsage.idleDays) days."
        }
        let cutoff = Calendar.current.date(byAdding: .day, value: -AppUsage.idleDays, to: Date()) ?? Date()
        if start > cutoff {
            return "macOS only has app use on record since \(day(start)), so it's too early to say which apps are hardly used."
        }
        return "Every app has been used in the last \(AppUsage.idleDays) days."
    }

    // MARK: - List

    private var sorted: [InstalledApp] {
        switch order {
        case .size:
            return model.apps
        case .unused:
            // Apps with nothing on record first, then the longest ago; bigger apps win ties.
            return model.apps.sorted { a, b in
                let x = lastUse(a), y = lastUse(b)
                return x == y ? a.totalSize > b.totalSize : x < y
            }
        }
    }

    private func lastUse(_ app: InstalledApp) -> Date {
        if model.usage(of: app) == .openNow { return .distantFuture }
        return app.lastUsed ?? .distantPast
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
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 15, weight: .bold))
                HStack(spacing: 8) {
                    usageLabel(model.usage(of: app))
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

    private func usageLabel(_ usage: AppUsage) -> some View {
        switch usage {
        case .openNow:
            return Text("Open now").foregroundStyle(Theme.mint)
        case .lastUsed(let date):
            return Text("Last used \(day(date))").foregroundStyle(Theme.soft)
        case .hardlyUsed(let since):
            return Text("Hardly used: nothing on record since \(day(since))").foregroundStyle(Theme.yellow)
        case .noneRecorded(let since):
            return Text(since.map { "No use recorded since \(day($0))" } ?? "No use recorded")
                .foregroundStyle(Theme.soft)
        }
    }

    /// How the size on the right splits between the app and the data it keeps elsewhere.
    private func supportText(_ app: InstalledApp) -> String? {
        if app.supportBlocked {
            return app.supportSize >= 1_000_000
                ? "\(app.size.formattedBytes) app + at least \(app.supportSize.formattedBytes) data (some is unreachable)"
                : "Not counting its data, which is unreachable due to disk access restrictions"
        }
        if app.keepsDataPrivate { return "Its data is private, so it isn't counted" }
        return app.supportSize >= 1_000_000 ? "\(app.size.formattedBytes) app + \(app.supportSize.formattedBytes) data" : nil
    }

    private func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
