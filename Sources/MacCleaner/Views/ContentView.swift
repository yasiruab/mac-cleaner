import AppKit
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case spaceMap = "Space Map"
    case cleanup = "Cleanup"
    case largeFiles = "Large Files"
    case history = "History"

    var id: Self { self }

    var icon: String {
        switch self {
        case .spaceMap: "chart.pie"
        case .cleanup: "sparkles"
        case .largeFiles: "doc.badge.ellipsis"
        case .history: "clock.arrow.circlepath"
        }
    }
}

struct ContentView: View {
    @State private var selection: SidebarItem? = .spaceMap

    var body: some View {
        NavigationSplitView {
            // A plain stack instead of List: on the target Mac the
            // List-based sidebar rendered no rows at all.
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac Cleaner")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(SidebarItem.allCases) { item in
                        SidebarRow(item: item, isSelected: (selection ?? .spaceMap) == item) {
                            selection = item
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            VStack(spacing: 0) {
                FullDiskAccessBanner()
                Group {
                    switch selection ?? .spaceMap {
                    case .spaceMap: SpaceMapView()
                    case .cleanup: CleanupView()
                    case .largeFiles: LargeFilesView()
                    case .history: HistoryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct SidebarRow: View {
    let item: SidebarItem
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(item.rawValue, systemImage: item.icon)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FullDiskAccessBanner: View {
    @State private var granted = FullDiskAccess.isGranted

    var body: some View {
        if !granted {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Full Disk Access is off").font(.headline)
                    Text("Some folders (Mail, Safari, other apps' data, the Trash) can't be measured. Turn on Mac Cleaner in System Settings › Privacy & Security › Full Disk Access, then reopen the app.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Open Settings") { FullDiskAccess.openSettings() }
                Button("Check Again") { granted = FullDiskAccess.isGranted }
            }
            .padding(12)
            .background(.orange.opacity(0.12))
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                granted = FullDiskAccess.isGranted
            }
        }
    }
}

/// Horizontal bar showing a fraction.
struct SizeBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.accentColor.gradient)
                    .frame(width: max(2, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

func revealInFinder(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}

func openTrash() {
    NSWorkspace.shared.open(Paths.inHome(".Trash"))
}
