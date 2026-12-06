import AppKit
import SwiftUI
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsStore.shared.applyAppearance()
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        HotKeyCenter.shared.register(id: HotKeyCenter.openPicker, keyCode: kVK_Space, modifiers: controlKey | optionKey) {
            PickerPanelController.shared.toggle()
        }
        HotKeyCenter.shared.register(id: HotKeyCenter.clipboard, keyCode: kVK_ANSI_V, modifiers: controlKey | optionKey) {
            ClipboardPanelController.shared.toggle()
        }
        HotKeyCenter.shared.register(id: HotKeyCenter.dock, keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey) {
            MainActor.assumeIsolated { DockController.shared.toggle() }
        }
        let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, key) in digitKeys.enumerated() {
            HotKeyCenter.shared.register(id: HotKeyCenter.favoriteBase + UInt32(i), keyCode: key, modifiers: controlKey | optionKey) {
                MainActor.assumeIsolated {
                    let favs = AppState.shared.favorites
                    if favs.indices.contains(i) { AppState.shared.open(favs[i]) }
                }
            }
        }

        Task { @MainActor in
            if SettingsStore.shared.clipboardEnabled { ClipboardHistory.shared.start() }
            DictationController.shared.installKeyMonitorIfEnabled()
            SettingsStore.shared.applyActivationPolicy()
            // Start quietly unless asked otherwise; the very first launch always shows the window.
            let defaults = UserDefaults.standard
            let firstLaunch = !defaults.bool(forKey: "hasLaunchedBefore")
            defaults.set(true, forKey: "hasLaunchedBefore")
            if firstLaunch || SettingsStore.shared.openWindowAtLaunch {
                WindowManager.shared.showMain()
            }
            DockController.shared.refresh()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            WindowManager.shared.showMain()
            DockController.shared.refresh()
        }
        return true
    }

    /// Files dropped on the Dock icon or opened with Toolnest.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppState.shared.handleIncoming(urls) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = MainActor.assumeIsolated { JobCenter.shared.active.count }
        guard running > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "\(running) job\(running == 1 ? " is" : "s are") still running"
        alert.informativeText = "Quitting now stops them and discards their unfinished results."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

@MainActor
final class WindowManager {
    static let shared = WindowManager()
    private var window: NSWindow?

    func showMain() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainView()
                .environment(AppState.shared)
                .environment(JobCenter.shared)
                .environment(Dependencies.shared))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentViewController: hosting)
            w.title = "Toolnest"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isOpaque = false
            w.backgroundColor = .clear
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 960, height: 660))
            w.contentMinSize = NSSize(width: 820, height: 540)
            w.center()
            w.setFrameAutosaveName("ToolnestMain")
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
