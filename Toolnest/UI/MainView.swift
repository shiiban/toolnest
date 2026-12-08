import SwiftUI

/// One window: a search-first launcher that turns into the tool screen.
struct MainView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ZStack {
            WindowGlass().ignoresSafeArea()
            AmbientGlow()
            Group {
                if let tool = state.openTool {
                    ToolHostView(tool: tool.tool).id(tool)
                } else {
                    LauncherView()
                }
            }
            .padding(.top, 28) // room for the traffic lights
        }
        .frame(minWidth: 820, minHeight: 540)
    }
}

// MARK: - Launcher

enum LauncherRow: Identifiable, Hashable {
    case header(String)
    case category(ToolCategory)
    case tool(ToolID)
    case jobs

    var id: String {
        switch self {
        case .header(let t): "h-\(t)"
        case .category(let c): "c-\(c.rawValue)"
        case .tool(let t): "t-\(t.rawValue)"
        case .jobs: "jobs"
        }
    }

    var selectable: Bool { if case .header = self { false } else { true } }
}

struct LauncherView: View {
    @Environment(AppState.self) private var state
    @Environment(JobCenter.self) private var jobs
    @FocusState private var searchFocused: Bool
    @State private var selection = 0

    private var scopeCategory: ToolCategory? {
        if case .category(let c) = state.sidebar { return c }
        return nil
    }

    private var rows: [LauncherRow] {
        let q = state.search.trimmingCharacters(in: .whitespaces)
        if state.sidebar == .jobs { return [] }
        if !q.isEmpty {
            var results = ToolCatalog.search(q)
            if let c = scopeCategory { results = results.filter { $0.category == c } }
            if let first = state.filesAwaitingTool.first {
                let kind = FileKind(first)
                results = results.filter { kind.suits($0) } + results.filter { !kind.suits($0) }
            }
            return results.map { .tool($0.id) }
        }
        if let c = scopeCategory {
            return [.header(c.title)] + ToolCatalog.tools(in: c).map { .tool($0.id) }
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
        r.append(.header("Activity"))
        r.append(.jobs)
        return r
    }

    var body: some View {
        @Bindable var state = state
        let rows = rows
        VStack(spacing: 14) {
            searchBar(rows: rows)
            if state.sidebar == .jobs {
                JobsView()
                    .glassPanel()
            } else {
                list(rows)
            }
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 18)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .onAppear { searchFocused = true; selection = firstSelectable(rows) }
        .onChange(of: state.search) { _, _ in selection = firstSelectable(self.rows) }
        .onChange(of: state.sidebar) { _, _ in selection = firstSelectable(self.rows); searchFocused = true }
        .onChange(of: state.focusSearchToken) { _, _ in searchFocused = true }
        .onKeyPress(.downArrow) { move(1, rows); return .handled }
        .onKeyPress(.upArrow) { move(-1, rows); return .handled }
        .onKeyPress(.escape) { back(); return .handled }
    }

    // MARK: Pieces

    private func searchBar(rows: [LauncherRow]) -> some View {
        @Bindable var state = state
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(.secondary)
            if let c = scopeCategory {
                scopeChip(c.title, symbol: c.symbol)
            } else if state.sidebar == .jobs {
                scopeChip("Jobs", symbol: "clock.arrow.circlepath")
            }
            if !state.filesAwaitingTool.isEmpty {
                scopeChip(state.filesAwaitingTool.count == 1 ? state.filesAwaitingTool[0].lastPathComponent : "\(state.filesAwaitingTool.count) files",
                          symbol: "doc")
            }
            TextField(scopeCategory.map { "Search \($0.title)" } ?? "Search tools", text: $state.search)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($searchFocused)
                .onSubmit { activate(rows) }
                .onKeyPress(.delete) {
                    // Backspace on an empty field leaves the category, like removing a tag.
                    guard state.search.isEmpty, state.sidebar != .home else { return .ignored }
                    state.sidebar = .home
                    return .handled
                }
            HStack(spacing: 4) { KeyCap(text: "↑"); KeyCap(text: "↓"); KeyCap(text: "↵") }
            Divider().frame(height: 20)
            Button { state.sidebar = state.sidebar == .jobs ? .home : .jobs } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "clock.arrow.circlepath")
                    if !jobs.active.isEmpty {
                        Circle().fill(Theme.brand).frame(width: 7, height: 7).offset(x: 3, y: -2)
                    }
                }
            }
            .buttonStyle(.borderless).help("Jobs ⌘J")
            SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.borderless).help("Settings ⌘,")
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .glassPanel(radius: 16)
    }

    private func scopeChip(_ title: String, symbol: String) -> some View {
        Button { state.sidebar = .home; state.filesAwaitingTool = [] } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Theme.rowHighlight, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help("Back to all tools")
    }

    private func list(_ rows: [LauncherRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if rows.isEmpty {
                        Text("No tools match “\(state.search)”.").foregroundStyle(.secondary).padding(14)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, selected: index == selection)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = index; open(row) }
                            .onHover { if $0 && row.selectable { selection = index } }
                    }
                }
                .padding(7)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selection) { _, new in withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(new) } }
        }
        .glassPanel(radius: 16)
    }

    @ViewBuilder
    private func rowView(_ row: LauncherRow, selected: Bool) -> some View {
        switch row {
        case .header(let title):
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
        case .category(let c):
            RowChrome(selected: selected) {
                Image(systemName: c.symbol).frame(width: 22).foregroundStyle(.primary.opacity(0.8))
                Text(c.title).font(.system(size: 14))
                Text("\(ToolCatalog.tools(in: c).count) tools").font(.system(size: 12)).foregroundStyle(.tertiary)
                Spacer()
                Text("⌘\(c.shortcutNumber)").font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
            }
        case .tool(let id):
            let tool = id.tool
            RowChrome(selected: selected) {
                Image(systemName: tool.symbol).frame(width: 22).foregroundStyle(.primary.opacity(0.8))
                Text(tool.name).font(.system(size: 14))
                Text(tool.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if state.sidebar == .home && !state.search.isEmpty || scopeCategory == nil && state.search.isEmpty == false {
                    Text(tool.category.title).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Button { state.toggleFavorite(id) } label: {
                    Image(systemName: state.isFavorite(id) ? "star.fill" : "star").font(.system(size: 11))
                        .foregroundStyle(state.isFavorite(id) ? Theme.brandWarm : Color.secondary.opacity(selected ? 0.8 : 0))
                }
                .buttonStyle(.plain)
                .help(state.isFavorite(id) ? "Remove from Favorites" : "Add to Favorites")
            }
        case .jobs:
            RowChrome(selected: selected) {
                Image(systemName: "clock.arrow.circlepath").frame(width: 22).foregroundStyle(.primary.opacity(0.8))
                Text("Jobs").font(.system(size: 14))
                Text(jobs.active.isEmpty ? "Everything that ran recently" : "\(jobs.active.count) running")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if !jobs.active.isEmpty { ProgressView().controlSize(.small) }
                Text("⌘J").font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "shippingbox.fill").foregroundStyle(Theme.brand)
            Text("Toolnest").font(.system(size: 12, weight: .semibold))
            Text("· \(ToolCatalog.all.count) tools · results go to Downloads/Toolnest").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            KeyCap(text: "⌃"); KeyCap(text: "⌥"); KeyCap(text: "Space")
            Text("from any app").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
    }

    // MARK: Behaviour

    private func firstSelectable(_ rows: [LauncherRow]) -> Int {
        rows.firstIndex(where: \.selectable) ?? 0
    }

    private func move(_ delta: Int, _ rows: [LauncherRow]) {
        guard !rows.isEmpty else { return }
        var i = selection
        repeat { i += delta } while rows.indices.contains(i) && !rows[i].selectable
        if rows.indices.contains(i) { selection = i }
    }

    private func activate(_ rows: [LauncherRow]) {
        guard rows.indices.contains(selection) else { return }
        open(rows[selection])
    }

    private func open(_ row: LauncherRow) {
        switch row {
        case .header: break
        case .category(let c): state.search = ""; state.sidebar = .category(c)
        case .tool(let id):
            let files = state.filesAwaitingTool
            state.filesAwaitingTool = []
            state.search = ""
            state.open(id, files: files)
        case .jobs: state.sidebar = .jobs
        }
    }

    private func back() {
        if !state.search.isEmpty { state.search = "" }
        else if state.sidebar != .home { state.sidebar = .home }
        else if !state.filesAwaitingTool.isEmpty { state.filesAwaitingTool = [] }
        else { NSApp.keyWindow?.orderOut(nil) }
    }
}

private struct RowChrome<Content: View>: View {
    let selected: Bool
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(selected ? Theme.rowHighlight : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(Theme.brand).frame(width: 3, height: 16).offset(x: 2) }
            }
    }
}

extension View {
    /// Frosted panel on the glass window.
    func glassPanel(radius: CGFloat = 14) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.panelStroke))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

// MARK: - Tool screen

/// Header bar plus the tool's own view.
struct ToolHostView: View {
    let tool: Tool
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button { state.openTool = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Back to tools (Esc)")
                Image(systemName: tool.symbol).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.8))
                Text(tool.name).font(.system(size: 15, weight: .semibold))
                Text(tool.summary).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(tool.category.title).font(.system(size: 12)).foregroundStyle(.tertiary)
                Button { state.toggleFavorite(tool.id) } label: {
                    Image(systemName: state.isFavorite(tool.id) ? "star.fill" : "star")
                        .foregroundStyle(state.isFavorite(tool.id) ? Theme.brandWarm : .secondary)
                }
                .buttonStyle(.borderless)
                .help("Favorite")
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .glassPanel(radius: 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    RequirementBanner(tool: tool)
                    ToolViewFactory.view(for: tool.id)
                }
                .padding(.bottom, 20)
            }
            .scrollIndicators(.automatic)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 4)
    }
}
