import SwiftUI
import AppKit

/// A slim dock of favorite tools that floats on the edge of the screen, over any app.
/// Click a tool to open it, or drop files on it to start with those files. Toggle with ⌃⌥D.
@MainActor
final class DockController {
    static let shared = DockController()
    private var panel: FloatingPanel?

    static let itemSize: CGFloat = 44
    static let width: CGFloat = 60

    var isVisible: Bool { panel?.isVisible == true }

    /// Shows or hides the dock to match Settings.
    func refresh() {
        if SettingsStore.shared.dockEnabled { show() } else { panel?.orderOut(nil) }
    }

    func toggle() {
        if isVisible { panel?.orderOut(nil) } else { show() }
    }

    func show() {
        if panel == nil {
            let p = FloatingPanel(size: NSSize(width: Self.width, height: 200), radius: 16)
            p.hidesOnResignKey = false
            p.allowsKey = false
            p.level = .statusBar
            p.isMovableByWindowBackground = false
            p.setGlassContent(DockView().environment(AppState.shared), radius: 16)
            panel = p
        }
        reposition()
        panel?.orderFrontRegardless()
    }

    /// Sizes the dock to the number of favorites and pins it to the chosen screen edge.
    func reposition() {
        // The screen with the menu bar, so the dock doesn't follow keyboard focus to another display.
        guard let panel, let screen = NSScreen.screens.first else { return }
        let count = max(min(AppState.shared.favorites.count, 12), 1)
        let height = CGFloat(count) * (Self.itemSize + 6) + 92
        let frame = screen.visibleFrame
        let x = SettingsStore.shared.dockEdge == .right ? frame.maxX - Self.width - 8 : frame.minX + 8
        panel.setFrame(NSRect(x: x, y: frame.midY - height / 2, width: Self.width, height: height), display: true)
    }
}

private struct DockView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 6) {
            Button { WindowManager.shared.showMain() } label: {
                Circle().fill(Theme.brand).frame(width: 8, height: 8).frame(width: 30, height: 18)
            }
            .buttonStyle(.plain)
            .help("Open Toolnest")
            if state.favorites.isEmpty {
                Image(systemName: "star").foregroundStyle(.secondary).frame(width: DockController.itemSize, height: DockController.itemSize)
                    .help("Star tools in Toolnest to add them here")
            }
            ForEach(Array(state.favorites.prefix(12).enumerated()), id: \.element) { index, id in
                DockItem(tool: id.tool, number: index < 9 ? index + 1 : nil)
            }
            Rectangle().fill(Theme.panelStroke).frame(width: 28, height: 1).padding(.vertical, 2)
            Button { DispatchQueue.main.async { PickerPanelController.shared.show() } } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                    .frame(width: DockController.itemSize, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Search tools (⌃⌥Space)")
        }
        .padding(.vertical, 8)
        .frame(width: DockController.width)
        .frame(maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.panelStroke))
        .onChange(of: state.favorites) { _, _ in DockController.shared.reposition() }
    }
}

private struct DockItem: View {
    let tool: Tool
    let number: Int?
    @Environment(AppState.self) private var state
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(targeted ? Theme.brand.opacity(0.30) : (hovering ? Theme.rowHighlight : Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(targeted ? Theme.brand : Theme.panelStroke))
            .overlay {
                Image(systemName: tool.symbol).font(.system(size: 18)).foregroundStyle(.primary.opacity(0.9))
            }
            .frame(width: DockController.itemSize, height: DockController.itemSize)
            .scaleEffect(hovering || targeted ? 1.08 : 1)
            .animation(.spring(duration: 0.2), value: hovering || targeted)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { state.open(tool.id) }
            .help(number.map { "\(tool.name)  ⌃⌥\($0)" } ?? tool.name)
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                state.open(tool.id, files: urls)
                return true
            } isTargeted: { targeted = $0 }
            .contextMenu {
                Button("Open \(tool.name)") { state.open(tool.id) }
                Button("Remove from Dock") { state.toggleFavorite(tool.id) }
            }
    }
}
