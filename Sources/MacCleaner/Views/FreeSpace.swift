import AppKit
import SwiftUI

/// How full the Mac's disk is.
struct DiskSpace: Equatable {
    let free: Int64
    let total: Int64

    /// Reads the disk that holds the home folder. The free figure counts space macOS
    /// clears by itself when it's needed, which is also how Finder counts it.
    static func current() -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? Paths.home.resourceValues(forKeys: keys),
              let free = values.volumeAvailableCapacityForImportantUsage, free > 0,
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        return DiskSpace(free: free, total: Int64(total))
    }

    /// Below this, the disk is nearly full: a tenth of it, but never more than 50 GB.
    var lowLimit: Int64 { min(total / 10, 50_000_000_000) }
    var isLow: Bool { free < lowLimit }

    var usedFraction: Double { min(max(1 - Double(free) / Double(total), 0), 1) }
}

/// "123 GB free" with a bar showing how full the disk is.
struct FreeSpaceView: View {
    @State private var space = DiskSpace.current()

    var body: some View {
        Group {
            if let space {
                VStack(alignment: .leading, spacing: 7) {
                    Text("\(space.free.formattedBytes) free")
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(space.isLow ? Theme.coral : Theme.amber).frame(width: max(4, geo.size.width * space.usedFraction))
                        }
                    }
                    .frame(width: 208, height: 7)
                    if space.isLow {
                        FreeUpButton("Running low. Free up space")
                    } else {
                        Text("of \(space.total.formattedBytes) on this Mac")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .help("Includes space macOS can clear by itself when it's needed")
            }
        }
        .onAppear { space = .current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            space = .current()
        }
    }
}

/// Warns on every screen but the Space Map when the disk is nearly full.
struct LowSpaceNote: View {
    @EnvironmentObject private var navigator: Navigator
    @State private var space = DiskSpace.current()

    var body: some View {
        Group {
            if let space, space.isLow {
                HStack(spacing: 14) {
                    Label("Only \(space.free.formattedBytes) free on this Mac", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.coral)
                    Spacer(minLength: 8)
                    if navigator.selection != .cleanup { FreeUpButton("Free up space") }
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
                .padding(.trailing, 24)
                .padding(.vertical, 14)
            }
        }
        .onAppear { space = .current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            space = .current()
        }
    }
}

/// Small link to the Cleanup screen.
private struct FreeUpButton: View {
    @EnvironmentObject private var navigator: Navigator
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Button(title) { navigator.selection = .cleanup }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.yellow)
            .help("Go to Cleanup")
    }
}
