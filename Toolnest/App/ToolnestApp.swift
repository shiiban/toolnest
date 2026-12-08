import SwiftUI

@main
struct ToolnestApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = SettingsStore.shared

    var body: some Scene {
        Settings {
            SettingsView()
                .environment(AppState.shared)
                .environment(Dependencies.shared)
        }
        .commands {
            CommandGroup(after: .appInfo) { UpdateToolnestButton() }
            CommandGroup(replacing: .newItem) {
                Button("Open Toolnest Window") { WindowManager.shared.showMain() }
                    .keyboardShortcut("n")
                Button("Find a Tool…") { PickerPanelController.shared.show() }
                    .keyboardShortcut("k")
            }
            CommandMenu("Tools") {
                Button("All Tools") {
                    if PickerPanelController.shared.handleCategoryShortcut(0) { return }
                    AppState.shared.sidebar = .home; WindowManager.shared.showMain()
                }
                    .keyboardShortcut("0")
                Divider()
                ForEach(ToolCategory.allCases) { category in
                    Button(category.title) {
                        // While the search panel has the keyboard, open the category there instead.
                        if PickerPanelController.shared.handleCategoryShortcut(category.shortcutNumber) { return }
                        AppState.shared.sidebar = .category(category)
                        WindowManager.shared.showMain()
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(category.shortcutNumber)")), modifiers: .command)
                }
                Divider()
                Button("Background Jobs") { AppState.shared.sidebar = .jobs; WindowManager.shared.showMain() }
                    .keyboardShortcut("j")
            }
        }

        MenuBarExtra("Toolnest", systemImage: "shippingbox", isInserted: $settings.showInMenuBar) {
            MenuBarContent()
        }
    }
}
