import SwiftUI
import Observation

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum DictationKey: String, CaseIterable, Identifiable {
    case rightOption, rightCommand, function
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rightOption: "Right Option ⌥"
        case .rightCommand: "Right Command ⌘"
        case .function: "Fn / 🌐"
        }
    }
    var keyCode: UInt16 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .function: 63
        }
    }
}

enum DockEdge: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

@Observable
final class SettingsStore {
    static let shared = SettingsStore()
    private let defaults = UserDefaults.standard

    var outputFolderPath: String { didSet { defaults.set(outputFolderPath, forKey: "outputFolderPath") } }
    var revealWhenDone: Bool { didSet { defaults.set(revealWhenDone, forKey: "revealWhenDone") } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() } }
    var customFFmpegPath: String { didSet { defaults.set(customFFmpegPath, forKey: "customFFmpegPath") } }
    var dictationKey: DictationKey { didSet { defaults.set(dictationKey.rawValue, forKey: "dictationKey") } }
    var dictationCleanup: Bool { didSet { defaults.set(dictationCleanup, forKey: "dictationCleanup") } }
    var clipboardEnabled: Bool { didSet { defaults.set(clipboardEnabled, forKey: "clipboardEnabled") } }
    var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "showInMenuBar") } }
    var dockEnabled: Bool { didSet { defaults.set(dockEnabled, forKey: "dockEnabled"); Task { @MainActor in DockController.shared.refresh() } } }
    var dockEdge: DockEdge { didSet { defaults.set(dockEdge.rawValue, forKey: "dockEdge"); Task { @MainActor in DockController.shared.refresh() } } }

    private init() {
        outputFolderPath = defaults.string(forKey: "outputFolderPath") ?? ""
        revealWhenDone = defaults.object(forKey: "revealWhenDone") as? Bool ?? true
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        customFFmpegPath = defaults.string(forKey: "customFFmpegPath") ?? ""
        dictationKey = DictationKey(rawValue: defaults.string(forKey: "dictationKey") ?? "") ?? .rightOption
        dictationCleanup = defaults.object(forKey: "dictationCleanup") as? Bool ?? false
        clipboardEnabled = defaults.object(forKey: "clipboardEnabled") as? Bool ?? false
        showInMenuBar = defaults.object(forKey: "showInMenuBar") as? Bool ?? true
        dockEnabled = defaults.object(forKey: "dockEnabled") as? Bool ?? true
        dockEdge = DockEdge(rawValue: defaults.string(forKey: "dockEdge") ?? "") ?? .right
    }

    /// Results go to "<Downloads or chosen folder>/Toolnest".
    var outputRoot: URL {
        if !outputFolderPath.isEmpty { return URL(fileURLWithPath: outputFolderPath, isDirectory: true) }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        return downloads.appendingPathComponent("Toolnest", isDirectory: true)
    }

    func applyAppearance() {
        DispatchQueue.main.async { NSApp.appearance = self.appearance.nsAppearance }
    }
}
