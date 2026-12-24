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
    @State private var selection: SidebarItem = .spaceMap

    var body: some View {
        // A hand-made two-column layout. NavigationSplitView's sidebar column
        // rendered nothing at all on the target Mac (not a List, not plain
        // buttons), so this avoids it entirely.
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
                .background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                Group {
                    switch selection {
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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Mac Cleaner")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            ForEach(SidebarItem.allCases) { item in
                SidebarRow(item: item, isSelected: selection == item) {
                    selection = item
                }
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .frame(maxHeight: .infinity, alignment: .top)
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
