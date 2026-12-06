import SwiftUI

enum Theme {
    static let brand = Color(red: 0.45, green: 0.58, blue: 1.0)         // soft periwinkle accent
    static let brandWarm = Color(red: 0.98, green: 0.78, blue: 0.42)    // star / highlight

    static let coral = Color(red: 0.96, green: 0.42, blue: 0.36)
    static let violet = Color(red: 0.55, green: 0.42, blue: 0.96)
    static let amber = Color(red: 0.93, green: 0.62, blue: 0.13)
    static let rose = Color(red: 0.89, green: 0.29, blue: 0.40)
    static let teal = Color(red: 0.07, green: 0.65, blue: 0.58)
    static let blue = Color(red: 0.24, green: 0.43, blue: 0.87)
    static let sand = Color(red: 0.62, green: 0.53, blue: 0.40)
    static let slate = Color(red: 0.40, green: 0.46, blue: 0.56)

    // Ambient glows behind the glass.
    static let glowBlue = Color(red: 0.20, green: 0.36, blue: 0.98)
    static let glowViolet = Color(red: 0.56, green: 0.28, blue: 0.96)
    static let glowEmber = Color(red: 0.88, green: 0.36, blue: 0.24)

    /// Fill for cards and fields that sit on top of a glass panel.
    static let inset = Color.primary.opacity(0.055)
    static let insetStroke = Color.primary.opacity(0.09)
    static let rowHover = Color.primary.opacity(0.07)
    static let rowSelected = Color.primary.opacity(0.12)

    /// Blue → lavender → peach, for headline accents.
    static let headline = LinearGradient(colors: [Color(red: 0.55, green: 0.65, blue: 1.0),
                                                  Color(red: 0.78, green: 0.66, blue: 1.0),
                                                  Color(red: 1.0, green: 0.74, blue: 0.62)],
                                         startPoint: .leading, endPoint: .trailing)

    static let cardRadius: CGFloat = 14
    static let panelRadius: CGFloat = 20
}

/// Dark, softly lit backdrop with coloured glows that the glass panels pick up.
struct AuraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let strength = scheme == .dark ? 1.0 : 0.45
            ZStack {
                scheme == .dark ? Color(red: 0.065, green: 0.065, blue: 0.085) : Color(red: 0.94, green: 0.94, blue: 0.97)
                Group {
                    Circle().fill(Theme.glowBlue.opacity(0.55))
                        .frame(width: w * 0.55, height: w * 0.55)
                        .position(x: w * 0.10, y: h * 0.48)
                    Circle().fill(Theme.glowViolet.opacity(0.50))
                        .frame(width: w * 0.50, height: w * 0.50)
                        .position(x: w * 0.92, y: h * 0.30)
                    Ellipse().fill(Theme.glowEmber.opacity(0.42))
                        .frame(width: w * 0.70, height: h * 0.55)
                        .position(x: w * 0.55, y: h * 1.02)
                }
                .blur(radius: 110)
                .opacity(strength)
                // A faint diagonal light beam.
                LinearGradient(colors: [.clear, .white.opacity(scheme == .dark ? 0.07 : 0.25), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 140, height: h * 1.6)
                    .rotationEffect(.degrees(14))
                    .position(x: w * 0.30, y: h * 0.5)
                    .blur(radius: 24)
            }
            .compositingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

extension View {
    /// Liquid Glass panel with a hairline edge.
    func glassPanel(radius: CGFloat = Theme.panelRadius) -> some View {
        self
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false))
    }

    /// Subtle inner card for content sitting on a glass panel.
    func insetCard(radius: CGFloat = 12) -> some View {
        self
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.insetStroke))
    }
}

/// Monochrome line icon for a tool.
struct ToolIcon: View {
    let tool: Tool
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: tool.symbol)
            .font(.system(size: size * 0.56, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
    }
}

/// Keyboard key cap, e.g. ⌃ ⌥ Space.
struct KeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }
}

/// The bright capsule used for each tool's main action.
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(enabled ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(enabled ? AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.75 : 0.92))
                                               : AnyShapeStyle(Color.primary.opacity(0.10))))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Small round glass icon button used in top bars.
struct BarIconButton: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background(Circle().fill(hovering ? Theme.rowHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetCard(radius: Theme.cardRadius)
    }
}
