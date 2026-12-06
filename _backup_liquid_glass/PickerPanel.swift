import SwiftUI
import AppKit

/// Floating search panel opened with ⌃⌥Space from any app.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    convenience init(size: NSSize) {
        self.init(contentRect: NSRect(origin: .zero, size: size),
                  styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    func centerOnActiveScreen() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { center(); return }
        setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.midY - self.frame.height / 2 + frame.height * 0.12))
    }
}

@MainActor
final class PickerPanelController {
    static let shared = PickerPanelController()
    private var panel: FloatingPanel?
    private let model = PickerModel()

    func toggle() {
        if panel?.isVisible == true { panel?.orderOut(nil) } else { show() }
    }

    func show(files: [URL] = []) {
        model.reset(files: files)
        if panel == nil {
            let p = FloatingPanel(size: NSSize(width: 620, height: 440))
            p.contentView = NSHostingView(rootView: PickerView(model: model) { [weak self] tool in
                self?.choose(tool)
            }.environment(AppState.shared))
            panel = p
        }
        panel?.centerOnActiveScreen()
        panel?.makeKeyAndOrderFront(nil)
        model.focusToken += 1
    }

    private func choose(_ tool: ToolID) {
        panel?.orderOut(nil)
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
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(.secondary)
                TextField(model.files.isEmpty ? "Find a tool" : "What should Toolnest do with \(model.files.count == 1 ? model.files[0].lastPathComponent : "\(model.files.count) files")?",
                          text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { if results.indices.contains(model.selection) { onChoose(results[model.selection].id) } }
                    .onChange(of: model.query) { _, _ in model.selection = 0 }
            }
            .padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, tool in
                            HStack(spacing: 12) {
                                ToolIcon(tool: tool, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(tool.name).font(.body.weight(.medium))
                                    Text(tool.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if AppState.shared.isFavorite(tool.id) {
                                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.brandWarm)
                                }
                                Text(tool.category.title).font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(index == model.selection ? Theme.brand.opacity(0.16) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .onTapGesture { onChoose(tool.id) }
                            .id(index)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selection) { _, new in proxy.scrollTo(new) }
            }
            Divider()
            HStack(spacing: 14) {
                Text("↑↓ to move").font(.caption)
                Text("↩ to open").font(.caption)
                Text("esc to close").font(.caption)
                Spacer()
                Text("Toolnest").font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 9)
        }
        .background(.regularMaterial)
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
