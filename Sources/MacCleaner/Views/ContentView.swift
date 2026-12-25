import AppKit
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case spaceMap = "Space Map"
    case growing = "Growing"
    case cleanup = "Cleanup"
    case apps = "Apps"
    case files = "Files"
    case history = "History"

    var id: Self { self }
}

@MainActor
final class Navigator: ObservableObject {
    @Published var selection: SidebarItem = .spaceMap
    /// Folders the Space Map should open when it next appears, outermost first.
    var openOnSpaceMap: [FileNode] = []
}

struct ContentView: View {
    @StateObject private var navigator = Navigator()
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var growth: GrowthModel

    var body: some View {
        Group {
            switch navigator.selection {
            case .spaceMap: SpaceMapView()
            case .growing: GrowingView()
            case .cleanup: CleanupView()
            case .apps: AppsView()
            case .files: FilesView()
            case .history: HistoryView()
            }
        }
        .environmentObject(navigator)
        .onChange(of: scan.scannedAt, initial: true) { _, scannedAt in
            if let root = scan.root, let scannedAt { growth.show(root: root, scannedAt: scannedAt) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .foregroundStyle(Theme.cream)
        .tint(Theme.amber)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

/// The frame every screen shares: a column with the screen's headline and
/// the screen names on the left, and the screen's own content on the right.
///
/// This is a plain HStack on purpose. NavigationSplitView's sidebar column
/// rendered nothing at all on the target Mac.
struct SweepScreen<Side: View, Content: View>: View {
    @ViewBuilder var side: Side
    @ViewBuilder var content: Content
    @EnvironmentObject private var navigator: Navigator

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Whiskling")
                    .font(Theme.display(13, .bold))
                    .padding(.bottom, 18)
                side
                Spacer(minLength: 12)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(SidebarItem.allCases) { item in
                        navButton(item)
                    }
                }
            }
            .frame(width: 224, alignment: .leading)
            .padding(.trailing, 18)
            .padding(.leading, 28)
            .padding(.top, 50)
            .padding(.bottom, 26)

            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // The Space Map shows this with the free space itself.
                if navigator.selection != .spaceMap { LowSpaceNote() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func navButton(_ item: SidebarItem) -> some View {
        let isCurrent = navigator.selection == item
        return Button {
            navigator.selection = item
        } label: {
            Text(item.rawValue)
                .font(.system(size: 17, weight: isCurrent ? .bold : .medium))
                .foregroundStyle(isCurrent ? Theme.amber : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// The big number at the top of the left column, with a line under it.
struct Headline: View {
    let value: String
    var unit = ""
    let caption: String

    init(bytes: Int64, caption: String) {
        let parts = bytes.formattedBytes.split(separator: " ", maxSplits: 1).map(String.init)
        value = bytes == 0 ? "0" : parts.first ?? ""
        unit = bytes == 0 ? "GB" : (parts.count > 1 ? parts[1] : "")
        self.caption = caption
    }

    init(_ value: String, caption: String) {
        self.value = value
        self.caption = caption
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(Theme.display(44)).monospacedDigit()
                Text(unit).font(Theme.display(19))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityElement(children: .combine)
            Text(caption)
                .font(.system(size: 15))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Horizontal bar showing a fraction.
struct SizeBar: View {
    let fraction: Double
    var color: Color = Theme.amber

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ground)
                Capsule()
                    .fill(color)
                    .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 7)
    }
}

func revealInFinder(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}

func openTrash() {
    NSWorkspace.shared.open(Paths.inHome(".Trash"))
}
