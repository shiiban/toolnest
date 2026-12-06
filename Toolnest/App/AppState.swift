import SwiftUI
import Observation

enum SidebarItem: Hashable {
    case home
    case category(ToolCategory)
    case jobs
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    private let defaults = UserDefaults.standard

    var sidebar: SidebarItem = .home { didSet { if oldValue != sidebar { openTool = nil } } }
    var openTool: ToolID?
    var search = ""
    private(set) var favorites: [ToolID]
    private(set) var recents: [ToolID]
    /// Files handed to a tool from Finder, the Dock icon or the picker.
    private var pendingFiles: [ToolID: [URL]] = [:]
    /// Files waiting for the user to choose a tool (from the "Open in Toolnest" service).
    var filesAwaitingTool: [URL] = []
    /// Bumped to move keyboard focus to the launcher's search field.
    var focusSearchToken = 0

    private init() {
        favorites = (defaults.stringArray(forKey: "favorites") ?? ["downloadVideo", "compressVideo", "removeBackground", "mergePDFs", "transcribe"])
            .compactMap(ToolID.init(rawValue:))
        recents = (defaults.stringArray(forKey: "recents") ?? []).compactMap(ToolID.init(rawValue:))
    }

    func open(_ id: ToolID, files: [URL] = []) {
        if !files.isEmpty { pendingFiles[id] = files }
        openTool = id
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        if recents.count > 8 { recents.removeLast(recents.count - 8) }
        defaults.set(recents.map(\.rawValue), forKey: "recents")
        WindowManager.shared.showMain()
    }

    func takePendingFiles(for id: ToolID) -> [URL] {
        pendingFiles.removeValue(forKey: id) ?? []
    }

    func isFavorite(_ id: ToolID) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: ToolID) {
        if let i = favorites.firstIndex(of: id) { favorites.remove(at: i) } else { favorites.append(id) }
        defaults.set(favorites.map(\.rawValue), forKey: "favorites")
    }

    /// Picks a sensible tool for files dropped on the Dock icon or sent from Finder.
    func handleIncoming(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        filesAwaitingTool = urls
        PickerPanelController.shared.show(files: urls)
    }
}
