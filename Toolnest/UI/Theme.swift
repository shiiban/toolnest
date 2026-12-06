import SwiftUI
import AppKit

enum Theme {
    static let brand = Color(red: 0.13, green: 0.78, blue: 0.68)        // nest teal (bright for dark glass)
    static let brandWarm = Color(red: 0.98, green: 0.69, blue: 0.29)    // straw amber

    static let coral = Color(red: 0.96, green: 0.42, blue: 0.36)
    static let violet = Color(red: 0.55, green: 0.42, blue: 0.96)
    static let amber = Color(red: 0.93, green: 0.62, blue: 0.13)
    static let rose = Color(red: 0.89, green: 0.29, blue: 0.40)
    static let teal = Color(red: 0.07, green: 0.65, blue: 0.58)
    static let blue = Color(red: 0.24, green: 0.43, blue: 0.87)
    static let sand = Color(red: 0.62, green: 0.53, blue: 0.40)
    static let slate = Color(red: 0.40, green: 0.46, blue: 0.56)

    static let cardRadius: CGFloat = 14
    /// Subtle fill used for panels on top of the glass window.
    static let panel = Color.primary.opacity(0.045)
    static let panelStroke = Color.primary.opacity(0.10)
    static let rowHighlight = Color.primary.opacity(0.10)
}

/// Monochrome tool glyph, used in lists and headers.
struct ToolIcon: View {
    let tool: Tool
    var size: CGFloat = 34

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Theme.panel)
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Theme.panelStroke))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: tool.symbol)
                    .font(.system(size: size * 0.46, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.85))
            }
    }
}

/// A translucent panel, the basic building block of tool screens.
struct Panel<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.panelStroke))
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Panel { content } }
}

/// Small key-cap, like ⌘1 or ↵.
struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.panelStroke))
    }
}

/// Behind-window blur so the whole app reads as one sheet of glass.
struct WindowGlass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// Soft color glow in the window background (teal and amber, Toolnest's colors).
struct AmbientGlow: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.brand.opacity(0.22)).frame(width: 520).blur(radius: 140).offset(x: -320, y: -160)
            Circle().fill(Theme.brandWarm.opacity(0.16)).frame(width: 460).blur(radius: 150).offset(x: 360, y: 240)
        }
        .allowsHitTesting(false)
    }
}
