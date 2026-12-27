import Foundation
import ServiceManagement
import UserNotifications

/// Warns when the disk is nearly full, even when Whiskling is closed.
///
/// When it's turned on, macOS starts this app's own program every hour with
/// `argument`. It checks the free space, sends a notification if needed and quits.
enum SpaceWatch {
    static let argument = "--check-free-space"
    /// Must match the file build-app.sh puts in Contents/Library/LaunchAgents.
    private static let agent = SMAppService.agent(plistName: "io.github.yasiruab.whiskling.space-check.plist")
    private static let lastWarningKey = "lastLowSpaceWarning"

    enum Status { case off, on, needsApproval }

    static var status: Status {
        switch agent.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    /// Returns a message to show when it couldn't be turned on.
    static func turnOn() async -> String? {
        // macOS runs the hourly check from where the app is now, so that has to be a lasting place.
        let path = Bundle.main.bundlePath
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            return "Move Whiskling to your Applications folder and open it from there first."
        }
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard allowed else { return "Turn on notifications for Whiskling in System Settings first." }
        do {
            try agent.register()
        } catch {
            if agent.status != .requiresApproval { return "macOS didn't allow this: \(error.localizedDescription)" }
        }
        return nil
    }

    static func turnOff() async {
        try? await agent.unregister()
    }

    static func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    // MARK: - The hourly check

    static func check() {
        guard let space = DiskSpace.current() else { return }
        let defaults = UserDefaults.standard
        guard space.isLow else {
            defaults.removeObject(forKey: lastWarningKey) // warn straight away next time
            return
        }
        // Once a day is enough while it stays low.
        if let last = defaults.object(forKey: lastWarningKey) as? Date, Date().timeIntervalSince(last) < 86_400 { return }

        let content = UNMutableNotificationContent()
        content.title = "Only \(space.free.formattedBytes) free on this Mac"
        content.body = "Open Whiskling to see what's growing and free up some space."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "low-space", content: content, trigger: nil)
        let done = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(request) { error in
            if error == nil { defaults.set(Date(), forKey: lastWarningKey) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 10)
    }
}
