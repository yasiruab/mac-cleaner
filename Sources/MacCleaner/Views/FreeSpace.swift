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
                            Capsule().fill(Theme.amber).frame(width: max(4, geo.size.width * space.usedFraction))
                        }
                    }
                    .frame(width: 208, height: 7)
                    Text("of \(space.total.formattedBytes) on this Mac")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                .help("Includes space macOS can clear by itself when it's needed")
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear { space = .current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            space = .current()
        }
    }
}
