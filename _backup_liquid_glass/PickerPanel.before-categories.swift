import SwiftUI
import AppKit

/// Borderless floating panel with a rounded glass background, shown over any app.
final class FloatingPanel: NSPanel {
    var hidesOnResignKey = false
    var allowsKey = true
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    convenience init(size: NSSize, radius: CGFloat = 18) {
        self.init(contentRect: NSRect(origin: .zero, size: size),
                  styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                  backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    /// Puts SwiftUI content on a rounded behind-window blur.
    func setGlassContent<V: View>(_ view: V, radius: CGFloat = 18) {
        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.maskImage = .roundedMask(radius: radius)
        let host = NSHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            host.topAnchor.constraint(equalTo: fx.topAnchor),
            host.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        contentView = fx
    }

    override func resignKey() {
        super.resignKey()
        if hidesOnResignKey { orderOut(nil) }
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    static var activeScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    func centerOnActiveScreen() {
        guard let frame = Self.activeScreen?.visibleFrame else { center(); return }
        setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.midY - self.frame.height / 2 + frame.height * 0.12))
    }
}

extension NSImage {
    /// Stretchable rounded-rect mask for NSVisualEffectView.
    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// ⌃⌥Space: a Spotlight-style "Search tools" panel over whatever app is in front.
@MainActor
final class PickerPanelController {
    static let shared = PickerPanelController()
    private var panel: FloatingPanel?
    private let model = PickerModel()
    private var outsideMonitor: Any?
    private var localMonitor: Any?

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    /// Hides the panel and stops watching for outside clicks. Safe to call when already hidden.
    func hide() {
        panel?.orderOut(nil)
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    func show(files: [URL] = []) {
        model.reset(files: files)
        if panel == nil {
            let p = FloatingPanel(size: NSSize(width: 640, height: 430))
            p.setGlassContent(PickerView(model: model) { [weak self] tool in
                self?.choose(tool)
            }.environment(AppState.shared))
            panel = p
        }
        panel?.centerOnActiveScreen()
        panel?.makeKeyAndOrderFront(nil)
        model.focusToken += 1
        // Close on a click anywhere else: other apps (global) or Toolnest's own windows (local).
        if outsideMonitor == nil {
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.hide() }
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.panel?.isVisible != true { self.hide() }          // closed by Esc: just drop the monitors
                    else if event.window !== self.panel { self.hide() }
                }
                return event
            }
        }
    }

    private func choose(_ tool: ToolID) {
        hide()
        AppState.shared.open(tool, files: model.files)
        AppState.shared.filesAwaitingTool = []
    }
}

@MainActor @Observable
final class PickerModel {
    var query = ""
    var selection = 0
    var files: [URL] = []
    var focusToken = 0

    func reset(files: [URL]) {
        query = ""
        selection = 0
        self.files = files
    }

    var results: [Tool] {
        let base: [Tool]
        if query.isEmpty {
            let state = AppState.shared
            let pinned = (state.favorites + state.recents).reduce(into: [ToolID]()) { if !$0.contains($1) { $0.append($1) } }
            base = pinned.map(\.tool) + ToolCatalog.all.filter { !pinned.contains($0.id) }
        } else {
            base = ToolCatalog.search(query)
        }
        guard let first = files.first else { return base }
        // When files were handed in, list tools that accept them first.
        let kind = FileKind(first)
        return base.filter { kind.suits($0) } + base.filter { !kind.suits($0) }
    }
}

struct PickerView: View {
    @Bindable var model: PickerModel
    let onChoose: (ToolID) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(.secondary)
                TextField(model.files.isEmpty ? "Search tools" : "What should Toolnest do with \(model.files.count == 1 ? model.files[0].lastPathComponent : "\(model.files.count) files")?",
                          text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .focused($focused)
                    .onSubmit { if results.indices.contains(model.selection) { onChoose(results[model.selection].id) } }
                    .onChange(of: model.query) { _, _ in model.selection = 0 }
                KeyCap(text: "esc")
            }
            .padding(.horizontal, 18).frame(height: 56)
            Rectangle().fill(Theme.panelStroke).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if model.query.isEmpty && model.files.isEmpty {
                            Text("Favorites & recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
                        }
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, tool in
                            HStack(spacing: 10) {
                                Image(systemName: tool.symbol).font(.system(size: 14)).frame(width: 20)
                                    .foregroundStyle(.primary.opacity(0.85))
                                Text(tool.name).font(.system(size: 13.5, weight: .medium))
                                Text(tool.summary).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                if let n = AppState.shared.favorites.firstIndex(of: tool.id), n < 9 {
                                    KeyCap(text: "⌃⌥\(n + 1)")
                                } else {
                                    Text(tool.category.title).font(.system(size: 11)).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(index == model.selection ? Theme.rowHighlight : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(alignment: .leading) {
                                if index == model.selection { Capsule().fill(Theme.brand).frame(width: 3, height: 14).offset(x: 2) }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { onChoose(tool.id) }
                            .id(index)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.never)
                .onChange(of: model.selection) { _, new in proxy.scrollTo(new) }
            }
            Rectangle().fill(Theme.panelStroke).frame(height: 1)
            HStack(spacing: 6) {
                KeyCap(text: "↑"); KeyCap(text: "↓"); Text("move").padding(.trailing, 8)
                KeyCap(text: "↵"); Text("open")
                Spacer()
                Circle().fill(Theme.brand).frame(width: 6, height: 6)
                Text("Toolnest").fontWeight(.semibold)
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 34)
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.panelStroke))
        .onKeyPress(.downArrow) { model.selection = min(model.selection + 1, max(results.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { model.selection = max(model.selection - 1, 0); return .handled }
        .onAppear { focused = true }
        .onChange(of: model.focusToken) { _, _ in focused = true }
    }
}

/// Rough classification of an incoming file so the picker can suggest the right tools.
struct FileKind {
    let category: Set<ToolCategory>
    init(_ url: URL) {
        if url.conforms(to: [.movie]) { category = [.video, .audio, .ai] }
        else if url.conforms(to: [.audio]) { category = [.audio, .ai] }
        else if url.conforms(to: [.pdf]) { category = [.pdf, .ai] }
        else if url.conforms(to: [.image]) { category = [.images, .ai, .pdf] }
        else if url.isDirectory { category = [.files] }
        else { category = [.files, .pdf, .text] }
    }
    func suits(_ tool: Tool) -> Bool { category.contains(tool.category) }
}
