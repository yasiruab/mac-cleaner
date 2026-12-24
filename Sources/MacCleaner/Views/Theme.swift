import SwiftUI

/// Colours and type for the whole app, taken from the whisk-broom icon.
enum Theme {
    static let ground = Color(hex: 0x143A40)
    static let raised = Color(hex: 0x1C464D)
    static let line = Color(hex: 0x4D7478)
    static let cream = Color(hex: 0xFBF3E4)
    static let soft = Color(hex: 0xC5DADB)
    static let muted = Color(hex: 0xA9C6C7)
    /// Dark text used on top of the bright bristle colours.
    static let ink = Color(hex: 0x0C2A2F)

    static let coral = Color(hex: 0xFF7A59)
    static let amber = Color(hex: 0xFFB545)
    static let yellow = Color(hex: 0xF7E08A)
    static let mint = Color(hex: 0x7FD6B2)
    static let blue = Color(hex: 0x5BB8D9)
    static let lilac = Color(hex: 0xC3AEF0)
    static let grey = Color(hex: 0x9DB8B8)

    /// Bristle colours, biggest item first. Grey is kept for "Everything else".
    static let bristles = [coral, amber, yellow, mint, blue, lilac]

    static func display(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Rounded button. `.filled` is for the main action on a screen.
struct PillButtonStyle: ButtonStyle {
    var filled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(filled ? Theme.ink : Theme.cream)
            .padding(.horizontal, 18)
            .frame(height: 38)
            .background {
                if filled {
                    Capsule().fill(Theme.amber)
                } else {
                    Capsule().strokeBorder(Theme.line, lineWidth: 2)
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

/// A tick box that shows ticked, partly ticked or empty.
struct TickBox: View {
    enum Mark { case on, some, off }
    let mark: Mark
    var fill: Color = Theme.amber
    var tick: Color = Theme.ink
    var border: Color = Theme.muted

    var body: some View {
        ZStack {
            if mark == .off {
                RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 2)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(fill)
                Image(systemName: mark == .on ? "checkmark" : "minus")
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(tick)
            }
        }
        .frame(width: 20, height: 20)
        .contentShape(Rectangle())
    }
}

/// Tick box used at the start of a list row.
struct RowTick: View {
    @Binding var isOn: Bool
    let name: String
    let blockedReason: String?

    var body: some View {
        Button { isOn.toggle() } label: {
            TickBox(mark: isOn ? .on : .off)
        }
        .buttonStyle(.plain)
        .disabled(blockedReason != nil)
        .opacity(blockedReason == nil ? 1 : 0.3)
        .help(blockedReason.map { "Can't be moved to the Trash: \($0)" } ?? "Tick to move this to the Trash")
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "Ticked" : "Not ticked")
    }
}

/// Centred message for screens with nothing to show.
struct EmptyNote<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            BroomView(slices: BroomSlice.decorative, showsLabels: false)
                .frame(width: 260, height: 190)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Text(title).font(Theme.display(24))
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(Theme.soft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyNote where Actions == EmptyView {
    init(title: String, message: String) {
        self.init(title: title, message: message) { EmptyView() }
    }
}
