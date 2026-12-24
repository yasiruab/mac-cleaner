import AppKit
import SwiftUI

/// What got bigger or smaller since an earlier scan.
struct GrowingView: View {
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var growth: GrowthModel
    @EnvironmentObject private var navigator: Navigator

    var body: some View {
        SweepScreen {
            side
        } content: {
            if scan.isScanning {
                EmptyNote(title: "Scanning now", message: "The comparison shows here when the scan is done.") {
                    Button("Show progress") { navigator.selection = .spaceMap }
                        .buttonStyle(PillButtonStyle())
                }
            } else if let report = growth.report, let baseline = growth.baseline {
                changes(report, since: baseline)
            } else if growth.isComparing || scan.isLoadingSaved {
                ProgressView("Comparing your scans…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if growth.baseline != nil {
                EmptyNote(title: "Couldn't compare", message: "A saved scan is missing. Pick another one, or scan again.")
            } else if let root = scan.root {
                EmptyNote(title: "One more scan needed",
                          message: "Whiskling compares scans of the same folder. Scan again in a few days to see what grew.") {
                    Button("Scan again now") { scan.startScan(at: root.url) }
                        .buttonStyle(PillButtonStyle())
                }
            } else {
                EmptyNote(title: "Nothing scanned yet",
                          message: "Scan your home folder now, then again in a few days to see what grew.") {
                    Button("Scan home folder") { scan.startScan(at: Paths.home) }
                        .buttonStyle(PillButtonStyle(filled: true))
                }
            }
        }
    }

    // MARK: - Left column

    @ViewBuilder
    private var side: some View {
        if !scan.isScanning, let report = growth.report, let baseline = growth.baseline, let current = growth.current {
            Headline(bytes: abs(report.total),
                     caption: "\(report.total < 0 ? "less" : "more") in \(folderName(current)) than on \(day(baseline.scannedAt)).")
            HStack(spacing: 8) {
                Button("Rescan") { scan.startScan(at: URL(fileURLWithPath: current.rootPath, isDirectory: true)) }
                    .buttonStyle(PillButtonStyle())
                    .help("Scan again and compare with the earlier scan")
                compareMenu(baseline)
            }
            .padding(.top, 18)
            Text("Last scanned \(time(current.scannedAt))")
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .padding(.top, 12)
            if let before = baseline.free, let now = current.free {
                Text("Free space went from \(before.formattedBytes) to \(now.formattedBytes).")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
        } else {
            Text("See what got bigger since an earlier scan.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        SpaceWatchToggle()
            .padding(.top, 20)
    }

    private func compareMenu(_ baseline: ScanRecord) -> some View {
        Menu {
            Picker("Compare with", selection: Binding(get: { baseline }, set: { growth.compare(with: $0) })) {
                ForEach(growth.earlier) { Text(time($0.scannedAt)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text("Since…")
        }
        .menuStyle(.button)
        .buttonStyle(PillButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose which earlier scan to compare with")
    }

    // MARK: - Changes

    @ViewBuilder
    private func changes(_ report: GrowthReport, since baseline: ScanRecord) -> some View {
        if report.grew.isEmpty && report.shrank.isEmpty {
            EmptyNote(title: "Nothing much changed",
                      message: "No single item grew or shrank by more than \(GrowthTracker.shownFloor.formattedBytes) since \(time(baseline.scannedAt)).")
        } else {
            let biggest = (report.grew + report.shrank).map { abs($0.delta) }.max() ?? 1
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    section("Grew since \(time(baseline.scannedAt))", report.grew, biggest: biggest)
                    section("Got smaller", report.shrank, biggest: biggest)
                    footnotes(report)
                }
                .padding(.top, 44)
                .padding(.trailing, 24)
                .padding(.bottom, 24)
            }
            .id(baseline.id) // start at the top for another comparison
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [GrowthReport.Change], biggest: Int64) -> some View {
        if !items.isEmpty {
            Text(title)
                .font(Theme.display(17, .bold))
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { row($0, biggest: biggest) }
        }
    }

    private func row(_ change: GrowthReport.Change, biggest: Int64) -> some View {
        let grew = change.delta > 0
        return Button {
            open(change)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(change.path))
                        .font(.system(size: 15, weight: .bold))
                        .truncationMode(.middle)
                    Text(detail(change))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .truncationMode(.middle)
                    SizeBar(fraction: Double(abs(change.delta)) / Double(biggest), color: grew ? Theme.coral : Theme.mint)
                }
                .lineLimit(1)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(grew ? "+" : "−")\(abs(change.delta).formattedBytes)")
                        .font(.system(size: 15, weight: .bold))
                    Text(change.after.map { "now \($0.formattedBytes)" } ?? "gone")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 104, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(change.after == nil)
        .help(change.after == nil ? URL(fileURLWithPath: change.path).displayPath : "Click to see it on the Space Map")
    }

    @ViewBuilder
    private func footnotes(_ report: GrowthReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if abs(report.unlisted) >= 1_000_000 {
                Text("Smaller changes add up to \(report.unlisted < 0 ? "−" : "+")\(abs(report.unlisted).formattedBytes).")
            }
            if report.skipped > 0 {
                Text("\(report.skipped) folder\(report.skipped == 1 ? " is" : "s are") left out, because macOS only let one of the scans read \(report.skipped == 1 ? "it" : "them").")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.muted)
        .padding(.top, 10)
    }

    // MARK: - Helpers

    private func title(_ path: String) -> String {
        FriendlyNames.title(for: FileNode(url: URL(fileURLWithPath: path), isDirectory: true))
    }

    private func detail(_ change: GrowthReport.Change) -> String {
        var parts: [String] = []
        if let parent = change.parentPath { parts.append("In \(title(parent))") }
        if change.before == nil {
            parts.append("new, or was under \(GrowthTracker.savedFloor.formattedBytes)")
        } else if let place = change.mostlyIn {
            parts.append("mostly \(place)")
        }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? URL(fileURLWithPath: change.path).displayPath : text.prefix(1).uppercased() + text.dropFirst()
    }

    private func folderName(_ record: ScanRecord) -> String {
        if record.rootPath == Paths.home.path { return record.includesApps ? "your home folder and apps" : "your home folder" }
        return record.rootPath == "/" ? "your whole disk" : title(record.rootPath)
    }

    private func day(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? "today at \(date.formatted(date: .omitted, time: .shortened))"
            : date.formatted(.dateTime.day().month(.wide))
    }

    private func time(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    /// Shows the item on the Space Map, or in Finder when it's a file.
    private func open(_ change: GrowthReport.Change) {
        guard let root = scan.root else { return }
        var folders: [FileNode] = []
        for path in change.trail {
            guard let next = (folders.last ?? root).children.first(where: { !$0.isSynthetic && $0.url.path == path }),
                  next.canDrillDown else { break }
            folders.append(next)
        }
        if folders.last?.url.path == change.path {
            navigator.openOnSpaceMap = folders
            navigator.selection = .spaceMap
        } else if FileManager.default.fileExists(atPath: change.path) {
            revealInFinder(URL(fileURLWithPath: change.path))
        }
    }
}

/// Turns the hourly free space check on or off.
struct SpaceWatchToggle: View {
    @State private var status = SpaceWatch.status
    @State private var problem: String?
    @State private var isChanging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                change()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    TickBox(mark: status == .on ? .on : .off)
                    Text("Warn me when space runs low")
                        .font(.system(size: 13, weight: .semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isChanging)
            .accessibilityValue(status == .on ? "On" : "Off")
            Text(caption)
                .font(.system(size: 12))
                .foregroundStyle(problem == nil && status != .needsApproval ? Theme.muted : Theme.yellow)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SpaceWatch.status
        }
    }

    private var caption: String {
        if let problem { return problem }
        if status == .needsApproval { return "Click to allow Whiskling in Login Items, so it can check in the background." }
        let limit = DiskSpace.current().map { "under \($0.lowLimit.formattedBytes)" } ?? "nearly full"
        return "Checks every hour, even when Whiskling is closed. Low means \(limit)."
    }

    private func change() {
        if status == .needsApproval {
            SpaceWatch.openLoginItems()
            return
        }
        isChanging = true
        Task {
            if status == .on {
                await SpaceWatch.turnOff()
                problem = nil
            } else {
                problem = await SpaceWatch.turnOn()
            }
            status = SpaceWatch.status
            isChanging = false
        }
    }
}
