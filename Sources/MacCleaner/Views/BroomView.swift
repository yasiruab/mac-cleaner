import AppKit
import SwiftUI

/// One bristle of the broom.
struct BroomSlice: Identifiable {
    let id: String
    let node: FileNode?
    let name: String
    let size: Int64
    let color: Color

    /// Evenly sized bristles, for the empty and scanning pictures.
    static let decorative: [BroomSlice] = Theme.bristles.prefix(5).enumerated().map {
        BroomSlice(id: "d\($0.offset)", node: nil, name: "", size: Int64([34, 25, 17, 13, 11][$0.offset]), color: $0.element)
    }
}

/// One bristle: a slice of a ring with softly rounded corners.
struct BristleShape: Shape {
    var start: Double
    var end: Double
    let center: CGPoint
    let inner: CGFloat
    var outer: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGFloat> {
        get { AnimatablePair(AnimatablePair(start, end), outer) }
        set {
            start = newValue.first.first
            end = newValue.first.second
            outer = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let rounding = min(6, outer * 0.03)
        let gap = rounding / 2 + max(1.2, min(3, outer * 0.007)) // half the gap between bristles, rounding included
        let span = (end - start) * .pi / 180
        guard span > 0.002, outer > inner else { return Path() }

        // Thin bristles start further out, where there's room for them.
        let r1 = outer - rounding / 2
        var r0 = inner + rounding / 2
        while span * r0 < 2 * gap + 2, r0 < r1 - 12 { r0 += 3 }

        func angle(_ degrees: Double, _ radius: CGFloat, _ side: Double) -> Angle {
            let inset = min(asin(min(0.9, gap / radius)), span / 2 - 0.0005)
            return .radians(degrees * .pi / 180 + side * inset)
        }

        var p = Path()
        p.addArc(center: center, radius: r1, startAngle: angle(start, r1, 1), endAngle: angle(end, r1, -1), clockwise: false)
        p.addArc(center: center, radius: r0, startAngle: angle(end, r0, -1), endAngle: angle(start, r0, 1), clockwise: true)
        p.closeSubpath()
        return p.union(p.strokedPath(StrokeStyle(lineWidth: rounding, lineJoin: .round)))
    }
}

/// The handle and collar the bristles hang from.
private struct HandleShape: Shape {
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var collar = Path()
        collar.move(to: CGPoint(x: center.x - radius, y: center.y))
        collar.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        collar.addLine(to: CGPoint(x: center.x + radius * 0.62, y: center.y - radius * 0.62))
        collar.addLine(to: CGPoint(x: center.x - radius * 0.3, y: center.y - radius * 0.45))
        collar.closeSubpath()
        let rounded = collar.union(collar.strokedPath(StrokeStyle(lineWidth: radius * 0.15, lineJoin: .round)))

        let width = radius * 0.66
        let stick = Path(roundedRect: CGRect(x: -width / 2, y: -radius * 3.4, width: width, height: radius * 3.4),
                         cornerRadius: width / 2)
            .applying(CGAffineTransform(translationX: center.x, y: center.y).rotated(by: 24 * .pi / 180))
        return rounded.union(stick)
    }
}

/// The Space Map chart: a broom whose bristles are the biggest items.
/// The wider the bristle, the more space the item takes.
struct BroomView: View {
    let slices: [BroomSlice]
    var showsLabels = true
    var highlighted: String?
    var onHover: (BroomSlice) -> Void = { _ in }
    var onOpen: (BroomSlice) -> Void = { _ in }
    var canTick: (FileNode) -> Bool = { _ in false }
    var isTicked: (FileNode) -> Bool = { _ in false }
    var onTick: (FileNode) -> Void = { _ in }

    @State private var spread = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Placed: Identifiable {
        let slice: BroomSlice
        let start: Double
        let end: Double
        var id: String { slice.id }
        var middle: Double { (start + end) / 2 }
    }

    /// Biggest on the left. Angles run clockwise from the right-hand side.
    private var placed: [Placed] {
        let weights = slices.map { Double(max($0.size, 1)) }
        let total = max(weights.reduce(0, +), 1)
        let floored = weights.map { max($0 / total, 0.018) } // keep tiny ones clickable
        let sum = floored.reduce(0, +)
        var end = 178.0
        return zip(slices, floored).map { slice, weight in
            let start = end - 176 * weight / sum
            defer { end = start }
            return Placed(slice: slice, start: start, end: end)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let outer = max(60, min(geo.size.width / 2 - 14, geo.size.height * 0.76))
            let hub = outer * 0.2
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height - outer - 14)
            let inner = hub + outer * 0.05

            ZStack {
                ForEach(placed) { item in
                    bristle(item, center: center, inner: inner, outer: outer)
                }
                HandleShape(center: center, radius: hub)
                    .fill(Theme.cream)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if showsLabels {
                    ForEach(placed) { item in
                        label(item, center: center, inner: inner, outer: outer)
                    }
                    .opacity(spread ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                MouseArea(
                    onMove: { point in
                        if let slice = slice(at: point, center: center, inner: inner, outer: outer),
                           slice.id != highlighted { onHover(slice) }
                    },
                    onClick: { point in
                        if let slice = slice(at: point, center: center, inner: inner, outer: outer) { onOpen(slice) }
                    },
                    menuItems: { point in
                        menuItems(for: slice(at: point, center: center, inner: inner, outer: outer))
                    })
                    .accessibilityHidden(true)
            }
        }
        .onAppear {
            if reduceMotion {
                spread = true
            } else {
                withAnimation(.spring(duration: 0.6, bounce: 0.18)) { spread = true }
            }
        }
    }

    private func bristle(_ item: Placed, center: CGPoint, inner: CGFloat, outer: CGFloat) -> some View {
        let isUp = highlighted == item.id
        let shape = BristleShape(start: spread ? item.start : 90 + (item.start - 90) * 0.25,
                                 end: spread ? item.end : 90 + (item.end - 90) * 0.25,
                                 center: center, inner: inner, outer: isUp ? outer + 10 : outer)
        return shape
            .fill(item.slice.color)
            .allowsHitTesting(false) // see slice(at:)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isUp)
            .accessibilityElement()
            .accessibilityLabel("\(item.slice.name), \(item.slice.size.formattedBytes)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen(item.slice) }
    }

    /// The bristle under a point. Worked out from the angle, because every
    /// bristle's view covers the whole chart and the top one would otherwise
    /// take every click.
    private func slice(at point: CGPoint, center: CGPoint, inner: CGFloat, outer: CGFloat) -> BroomSlice? {
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard distance >= inner, distance <= outer + 10 else { return nil }
        let degrees = atan2(dy, dx) * 180 / .pi
        return placed.first { degrees >= $0.start && degrees < $0.end }?.slice
    }

    /// Right-click menu for one bristle.
    private func menuItems(for slice: BroomSlice?) -> [MouseArea.MenuItem] {
        guard let node = slice?.node, !node.isSynthetic else { return [] }
        var items = [MouseArea.MenuItem(title: "Show in Finder") { revealInFinder(node.url) }]
        if canTick(node) {
            items.append(.init(title: isTicked(node) ? "Untick" : "Tick for the Trash") { onTick(node) })
        }
        return items
    }

    @ViewBuilder
    private func label(_ item: Placed, center: CGPoint, inner: CGFloat, outer: CGFloat) -> some View {
        let radians = item.middle * .pi / 180
        let span = (item.end - item.start) * .pi / 180
        let ticked = item.slice.node.map(isTicked) ?? false
        let name = (ticked ? "✓ " : "") + item.slice.name
        let roomy = span * outer * 0.68
        if roomy > 116 {
            let r = outer * 0.68
            VStack(spacing: 3) {
                Text(name)
                    .font(Theme.display(roomy > 230 ? 25 : 18))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
                Text(item.slice.size.formattedBytes).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Theme.ink)
            .frame(width: min(roomy - 14, 240))
            .position(x: center.x + r * cos(radians), y: center.y + r * sin(radians))
        } else if span * outer * 0.6 > 17 {
            // Not enough width to write across, so write along the bristle.
            let from = max(inner, 20 / span)
            let r = (from + outer) / 2
            HStack(spacing: 7) {
                Text(name).fontWeight(.heavy).lineLimit(1).truncationMode(.middle)
                Text(item.slice.size.formattedBytes).fontWeight(.semibold).fixedSize()
            }
            .font(.system(size: roomy > 50 ? 15 : 13))
            .foregroundStyle(Theme.ink)
            .frame(width: max(40, outer - from - 26))
            .rotationEffect(.degrees(item.middle < 90 ? item.middle : item.middle - 180))
            .position(x: center.x + r * cos(radians), y: center.y + r * sin(radians))
        }
    }
}

/// The broom sweeping from side to side, shown while scanning.
struct SweepingBroom: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            BroomView(slices: BroomSlice.decorative, showsLabels: false)
                .rotationEffect(.degrees(reduceMotion ? 0 : sin(t * 2.6) * 13), anchor: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Reports where the pointer moves and clicks. The broom needs exact points,
/// and SwiftUI's own tap and hover on overlapping bristles didn't deliver them.
struct MouseArea: NSViewRepresentable {
    struct MenuItem {
        let title: String
        let action: () -> Void
    }

    var onMove: (CGPoint) -> Void
    var onClick: (CGPoint) -> Void
    var menuItems: (CGPoint) -> [MenuItem]

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) { view.area = self }

    final class TrackingView: NSView {
        var area: MouseArea?
        private var pressed = false

        override var isFlipped: Bool { true } // same coordinates as SwiftUI
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect],
                                           owner: self))
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func mouseMoved(with event: NSEvent) { area?.onMove(point(event)) }
        override func mouseDown(with event: NSEvent) { pressed = true }

        override func mouseUp(with event: NSEvent) {
            defer { pressed = false }
            let p = point(event)
            if pressed, bounds.contains(p) { area?.onClick(p) }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let items = area?.menuItems(point(event)) ?? []
            guard !items.isEmpty else { return nil }
            let menu = NSMenu()
            for item in items {
                let entry = NSMenuItem(title: item.title, action: #selector(choose(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = item.action
                menu.addItem(entry)
            }
            return menu
        }

        @objc private func choose(_ sender: NSMenuItem) {
            (sender.representedObject as? () -> Void)?()
        }
    }
}
