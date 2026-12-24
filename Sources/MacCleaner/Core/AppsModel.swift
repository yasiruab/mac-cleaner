import AppKit
import SwiftUI

/// Installed apps, their sizes and last use, for the Apps screen.
@MainActor
final class AppsModel: ObservableObject {
    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var historyStart: Date?
    @Published private(set) var measuredAt: Date?
    @Published private(set) var isLoading = false
    @Published private(set) var measuredCount = 0
    @Published private(set) var totalCount = 0
    /// Paths of the installed apps that are open right now.
    @Published private(set) var running: Set<String> = []

    /// Reading last time's results from disk, which decides whether to measure again.
    private var loadingSaved: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        updateRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateRunning() }
            })
        }
        loadingSaved = Task {
            let saved = await Task.detached(priority: .userInitiated) { ResultsStore.loadApps() }.value
            if let saved, self.apps.isEmpty, !self.isLoading { self.show(saved) }
        }
    }

    var totalSize: Int64 { apps.reduce(0) { $0 + $1.totalSize } }

    func usage(of app: InstalledApp) -> AppUsage {
        AppUsage.of(app, isRunning: running.contains(app.path))
    }

    /// Measures again when the shown results are missing or over an hour old.
    func refreshIfStale() {
        Task {
            await loadingSaved?.value
            if let measuredAt, Date().timeIntervalSince(measuredAt) < 3600 { return }
            refresh()
        }
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        measuredCount = 0
        totalCount = 0
        updateRunning()
        let openKeys = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })

        Task {
            let urls = await Task.detached(priority: .userInitiated) { AppInventory.findApps() }.value
            self.totalCount = urls.count

            let now = Date()
            var usage = await Task.detached { AppUsageStore.load() }.value
            for key in openKeys { usage.lastSeen[key] = now }
            let known = usage
            let spells = await Task.detached { AppInventory.massTouchedSpells(among: urls) }.value

            var measured: [InstalledApp] = []
            await withTaskGroup(of: InstalledApp.self) { group in
                for url in urls {
                    group.addTask(priority: .userInitiated) { AppInventory.measure(url, usage: known, massTouched: spells) }
                }
                for await app in group {
                    measured.append(app)
                    self.measuredCount = measured.count
                }
            }
            // Keep macOS's dates too, in case an update resets them.
            for app in measured {
                if let used = app.lastUsed { usage.lastSeen[app.bundleID ?? app.path] = used }
            }
            let toSave = usage
            let start = await Task.detached { AppInventory.earliestRecordedUse(among: urls) }.value
            let report = AppReport(apps: measured, historyStart: start, measuredAt: now)
            self.show(report)
            self.isLoading = false
            Task.detached(priority: .utility) {
                AppUsageStore.save(toSave)
                ResultsStore.saveApps(report)
            }
        }
    }

    /// Drops removed apps from the list straight away, then measures again.
    func removeItems(atPaths paths: Set<String>) {
        guard !paths.isEmpty else { return }
        apps.removeAll { paths.contains($0.path) }
        refresh()
    }

    private func show(_ report: AppReport) {
        apps = report.apps.sorted { $0.totalSize > $1.totalSize }
        historyStart = report.historyStart
        measuredAt = report.measuredAt
    }

    private func updateRunning() {
        running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
    }
}
