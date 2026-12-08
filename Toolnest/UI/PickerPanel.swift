import SwiftUI
import AppKit

/// Borderless floating panel with a rounded glass background, shown over any app.
final class FloatingPanel: NSPanel {
    var hidesOnResignKey = false
    var allowsKey = true
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
    /// Sees ⌘-key presses before the main menu does; return true to swallow the event.
    var keyHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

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

    /// True while the search panel is open and has the keyboard, so ⌘0–⌘8 belong to it.
    var ownsKeyboard: Bool { panel?.isVisible == true && panel?.isKeyWindow == true }

    /// ⌘1–⌘9 opens a category inside the panel, ⌘0 goes back to all categories.
    @discardableResult
    func handleCategoryShortcut(_ number: Int) -> Bool {
        guard ownsKeyboard else { return false }
        if number == 0 { model.leaveScope(); return true }
        guard let c = ToolCategory.allCases.first(where: { $0.shortcutNumber == number }) else { return false }
        model.enter(c)
        return true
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
            let p = FloatingPanel(size: NSSize(width: 660, height: 500))
            p.setGlassContent(PickerView(model: model) { [weak self] tool in
                self?.choose(tool)
            }.environment(AppState.shared))
            p.keyHandler = { [weak self] event in
                guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      let chars = event.charactersIgnoringModifiers, let n = Int(chars), (0...9).contains(n) else { return false }
                return MainActor.assumeIsolated { self?.handleCategoryShortcut(n) ?? false }
            }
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
    var scope: ToolCategory?
    var focusToken = 0

    func reset(files: [URL]) {
        query = ""
        scope = nil
        self.files = files
        selection = firstSelectable
    }

    /// Categories first, then Favorites and Recent; a search or a chosen category lists tools.
    var rows: [LauncherRow] {
        let state = AppState.shared
        let q = query.trimmingCharacters(in: .whitespaces)
        var tools: [Tool]? = nil
        if !q.isEmpty {
            tools = ToolCatalog.search(q).filter { scope == nil || $0.category == scope }
        } else if let scope {
            tools = ToolCatalog.tools(in: scope)
        } else if let first = files.first {
            let kind = FileKind(first)
            tools = ToolCatalog.all.filter { kind.suits($0) }
        }
        if var tools {
            if let first = files.first {
                let kind = FileKind(first)
                tools = tools.filter { kind.suits($0) } + tools.filter { !kind.suits($0) }
            }
            var r: [LauncherRow] = []
            if q.isEmpty { r.append(.header(scope?.title ?? "Suggested for this file")) }
            return r + tools.map { .tool($0.id) }
        }
        var r: [LauncherRow] = ToolCategory.allCases.map { .category($0) }
        if !state.favorites.isEmpty {
            r.append(.header("Favorites"))
            r += state.favorites.map { .tool($0) }
        }
        let recent = state.recents.filter { !state.favorites.contains($0) }.prefix(5)
        if !recent.isEmpty {
            r.append(.header("Recent"))
            r += recent.map { .tool($0) }
        }
        return r
    }

    var firstSelectable: Int { rows.firstIndex(where: \.selectable) ?? 0 }

    func move(_ delta: Int) {
        let rows = rows
        var i = selection
        repeat { i += delta } while rows.indices.contains(i) && !rows[i].selectable
        if rows.indices.contains(i) { selection = i }
    }

    func enter(_ category: ToolCategory) {
        scope = category
        query = ""
        selection = firstSelectable
    }

    func leaveScope() {
        scope = nil
        query = ""
        selection = firstSelectable
    }
}

struct PickerView: View {
    @Bindable var model: PickerModel
    let onChoose: (ToolID) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let rows = model.rows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(.secondary)
                if let scope = model.scope {
                    Button { model.leaveScope() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: scope.symbol).font(.system(size: 11))
                            Text(scope.title).font(.system(size: 13, weight: .medium))
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.rowHighlight, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Back to all categories")
                }
                TextField(placeholder, text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .focused($focused)
                    .onSubmit { activate(rows) }
                    .onChange(of: model.query) { _, _ in model.selection = model.firstSelectable }
                    .onKeyPress(.delete) {
                        guard model.query.isEmpty, model.scope != nil else { return .ignored }
                        model.leaveScope()
                        return .handled
                    }
                KeyCap(text: "esc")
            }
            .padding(.horizontal, 18).frame(height: 56)
            Rectangle().fill(Theme.panelStroke).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if rows.isEmpty {
                            Text("No tools match “\(model.query)”.").foregroundStyle(.secondary).padding(12)
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            rowView(row, selected: index == model.selection)
                                .id(index)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selection = index; activate(rows) }
                                .onHover { if $0 && row.selectable { model.selection = index } }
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
                KeyCap(text: "↵"); Text(model.scope == nil && model.query.isEmpty ? "open" : "run").padding(.trailing, 8)
                KeyCap(text: "⌘1–9"); Text("category")
                Spacer()
                Circle().fill(Theme.brand).frame(width: 6, height: 6)
                Text("Toolnest").fontWeight(.semibold)
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 34)
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.panelStroke))
        .onKeyPress(.downArrow) { model.move(1); return .handled }
        .onKeyPress(.upArrow) { model.move(-1); return .handled }
        .onKeyPress(.escape) {
            // First Esc clears the search or leaves the category; the next one closes the panel.
            guard !model.query.isEmpty || model.scope != nil else { return .ignored }
            if !model.query.isEmpty { model.query = "" } else { model.leaveScope() }
            return .handled
        }
        .onKeyPress(characters: .decimalDigits, phases: .down) { press in
            guard press.modifiers.contains(.command), let n = Int(press.characters),
                  let c = ToolCategory.allCases.first(where: { $0.shortcutNumber == n }) else { return .ignored }
            model.enter(c)
            return .handled
        }
        .onAppear { focused = true }
        .onChange(of: model.focusToken) { _, _ in focused = true }
    }

    private var placeholder: String {
        if let scope = model.scope { return "Search \(scope.title)" }
        if model.files.isEmpty { return "Search tools" }
        return "What should Toolnest do with \(model.files.count == 1 ? model.files[0].lastPathComponent : "\(model.files.count) files")?"
    }

    private func activate(_ rows: [LauncherRow]) {
        guard rows.indices.contains(model.selection) else { return }
        switch rows[model.selection] {
        case .category(let c): model.enter(c)
        case .tool(let id): onChoose(id)
        case .header, .jobs: break
        }
    }

    @ViewBuilder
    private func rowView(_ row: LauncherRow, selected: Bool) -> some View {
        switch row {
        case .header(let title):
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
        case .category(let c):
            PickerRow(selected: selected) {
                Image(systemName: c.symbol).font(.system(size: 14)).frame(width: 20).foregroundStyle(.primary.opacity(0.85))
                Text(c.title).font(.system(size: 13.5, weight: .medium))
                Spacer(minLength: 8)
                Text("⌘\(c.shortcutNumber)").font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
            }
        case .tool(let id):
            let tool = id.tool
            PickerRow(selected: selected) {
                Image(systemName: tool.symbol).font(.system(size: 14)).frame(width: 20).foregroundStyle(.primary.opacity(0.85))
                Text(tool.name).font(.system(size: 13.5, weight: .medium))
                Text(tool.summary).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                if let n = AppState.shared.favorites.firstIndex(of: id), n < 9 {
                    KeyCap(text: "⌃⌥\(n + 1)")
                } else if model.scope == nil && !model.query.isEmpty {
                    Text(tool.category.title).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Image(systemName: AppState.shared.isFavorite(id) ? "star.fill" : "star").font(.system(size: 10))
                    .foregroundStyle(AppState.shared.isFavorite(id) ? Theme.brandWarm : Color.secondary.opacity(selected ? 0.7 : 0))
                    .onTapGesture { AppState.shared.toggleFavorite(id) }
            }
        case .jobs:
            EmptyView()
        }
    }
}

private struct PickerRow<Content: View>: View {
    let selected: Bool
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 12).frame(height: 36)
            .background(selected ? Theme.rowHighlight : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(Theme.brand).frame(width: 3, height: 14).offset(x: 2) }
            }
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
