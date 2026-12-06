import SwiftUI

struct MainView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ZStack {
            AuraBackground()
            GlassEffectContainer(spacing: 12) {
                Group {
                    if let tool = state.openTool {
                        ToolHostView(tool: tool.tool)
                            .id(tool)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    } else {
                        LauncherView()
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 38)          // room for the window's traffic lights
            .padding(.bottom, 16)
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.18), value: state.openTool)
        .onChange(of: state.search) { _, new in
            if !new.isEmpty { state.openTool = nil; if state.sidebar != .home { state.sidebar = .home } }
        }
    }
}

// MARK: - Launcher (search + category list)

struct LauncherView: View {
    @Environment(AppState.self) private var state
    @Environment(JobCenter.self) private var jobs
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 12) {
            // Search bar
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.secondary)
                TextField("Search \(ToolCatalog.all.count) tools", text: $state.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($searchFocused)
                if !state.search.isEmpty {
                    BarIconButton(symbol: "xmark.circle.fill", help: "Clear") { state.search = "" }
                        .foregroundStyle(.secondary)
                }
                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Settings")
            }
            .padding(.horizontal, 20)
            .frame(height: 58)
            .glassPanel(radius: 18)

            // List panel
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        content
                    }
                    .padding(10)
                }
                .scrollIndicators(.hidden)
                Divider().opacity(0.5)
                LauncherFooter()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassPanel()
        }
        .frame(maxWidth: 880)
        .frame(maxWidth: .infinity)
        .onAppear { searchFocused = true }
    }

    @ViewBuilder
    private var content: some View {
        if !state.search.isEmpty {
            let results = ToolCatalog.search(state.search)
            ListSectionHeader(title: "Results", detail: "\(results.count)")
            if results.isEmpty {
                ContentUnavailableView.search(text: state.search)
                    .padding(.vertical, 40)
            } else {
                ForEach(results) { ToolRow(tool: $0, showCategory: true) }
            }
        } else {
            switch state.sidebar {
            case .home:
                ForEach(ToolCategory.allCases) { CategoryRow(category: $0) }
                JobsRow()
                if !state.favorites.isEmpty {
                    ListSectionHeader(title: "Favorites")
                    ForEach(state.favorites.map(\.tool)) { ToolRow(tool: $0) }
                }
                let recents = state.recents.filter { !state.isFavorite($0) }
                if !recents.isEmpty {
                    ListSectionHeader(title: "Recent")
                    ForEach(recents.prefix(5).map(\.tool)) { ToolRow(tool: $0) }
                }
            case .category(let c):
                CategoryHeader(category: c)
                ForEach(ToolCatalog.tools(in: c)) { ToolRow(tool: $0) }
            case .jobs:
                JobsView()
            }
        }
    }
}

private struct LauncherFooter: View {
    var body: some View {
        HStack(spacing: 6) {
            KeyCap(label: "⌃"); KeyCap(label: "⌥"); KeyCap(label: "Space")
            Text("opens Toolnest from any app").font(.caption)
            Spacer()
            Text("Drop files on any tool. Your originals stay untouched.").font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
}

struct ListSectionHeader: View {
    let title: String
    var detail: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let detail { Text(detail).foregroundStyle(.tertiary) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.top, 16).padding(.bottom, 4)
    }
}

/// Hover-highlighted list row.
struct LauncherRow<Leading: View, Trailing: View>: View {
    let action: () -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                leading
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? Theme.rowHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

private struct CategoryRow: View {
    let category: ToolCategory
    @Environment(AppState.self) private var state

    var body: some View {
        LauncherRow(action: { state.sidebar = .category(category) }) {
            Image(systemName: category.symbol)
                .font(.system(size: 18))
                .frame(width: 26)
            Text(category.title).font(.system(size: 16))
            Text("\(ToolCatalog.tools(in: category).count)")
                .font(.subheadline).foregroundStyle(.tertiary)
        } trailing: {
            Text("⌘\(category.shortcutNumber)").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct JobsRow: View {
    @Environment(AppState.self) private var state
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        LauncherRow(action: { state.sidebar = .jobs }) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 18))
                .frame(width: 26)
            Text("Jobs").font(.system(size: 16))
            if !jobs.active.isEmpty {
                ProgressView().controlSize(.small)
                Text("\(jobs.active.count) running").font(.subheadline).foregroundStyle(.secondary)
            }
        } trailing: {
            Text("⌘J").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct CategoryHeader: View {
    let category: ToolCategory
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 10) {
            BarIconButton(symbol: "chevron.left", help: "All Tools") { state.sidebar = .home }
                .keyboardShortcut("[", modifiers: .command)
            Image(systemName: category.symbol).font(.system(size: 18))
            Text(category.title).font(.title3.weight(.semibold))
            Text("\(ToolCatalog.tools(in: category).count) tools").foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.top, 4).padding(.bottom, 8)
    }
}

struct ToolRow: View {
    let tool: Tool
    var showCategory = false
    @Environment(AppState.self) private var state
    @State private var hovering = false

    var body: some View {
        LauncherRow(action: { state.open(tool.id) }) {
            ToolIcon(tool: tool, size: 26)
            Text(tool.name).font(.system(size: 16))
            Text(tool.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        } trailing: {
            if showCategory {
                Text(tool.category.title).font(.caption).foregroundStyle(.tertiary)
            }
            Button { state.toggleFavorite(tool.id) } label: {
                Image(systemName: state.isFavorite(tool.id) ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(state.isFavorite(tool.id) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || state.isFavorite(tool.id) ? 1 : 0)
            .help(state.isFavorite(tool.id) ? "Remove from Favorites" : "Add to Favorites")
        }
        .onHover { hovering = $0 }
    }
}

// MARK: - Tool page

/// Tools that lay out their own glass panes (like BatchTool) set this so the host doesn't wrap them.
struct ProvidesOwnPanelsKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Top bar + requirement banner around each tool's own view.
struct ToolHostView: View {
    let tool: Tool
    @Environment(AppState.self) private var state
    @State private var ownPanels = false

    var body: some View {
        VStack(spacing: 12) {
            // Top bar
            HStack(spacing: 10) {
                BarIconButton(symbol: "chevron.left", help: "Back") { state.openTool = nil }
                    .keyboardShortcut("[", modifiers: .command)
                ToolIcon(tool: tool, size: 26)
                Text(tool.name).font(.system(size: 15, weight: .semibold))
                Text(tool.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                BarIconButton(symbol: state.isFavorite(tool.id) ? "pin.fill" : "pin",
                              help: state.isFavorite(tool.id) ? "Remove from Favorites" : "Add to Favorites") {
                    state.toggleFavorite(tool.id)
                }
                BarIconButton(symbol: "clock.arrow.circlepath", help: "Jobs") {
                    state.openTool = nil; state.sidebar = .jobs
                }
                BarIconButton(symbol: "xmark", help: "Close") {
                    state.openTool = nil; state.sidebar = .home
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .glassPanel(radius: 18)

            RequirementBanner(tool: tool)

            GeometryReader { geo in
                ScrollView {
                    ToolViewFactory.view(for: tool.id)
                        .padding(ownPanels ? 0 : 22)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background {
                            if !ownPanels {
                                Color.clear.glassPanel()
                            }
                        }
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .scrollIndicators(.automatic)
                .onPreferenceChange(ProvidesOwnPanelsKey.self) { ownPanels = $0 }
            }
        }
    }
}
