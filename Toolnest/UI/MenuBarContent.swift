import SwiftUI

struct MenuBarContent: View {
    @State private var awake = KeepAwake.shared
    @State private var jobs = JobCenter.shared
    @State private var recorder = ScreenRecorder.shared

    var body: some View {
        if recorder.isRecording {
            Button("Stop Screen Recording") { recorder.stop() }
            Divider()
        }
        Button("Open Toolnest") { WindowManager.shared.showMain() }
        Button("Find a Tool…  ⌃⌥Space") { PickerPanelController.shared.show() }
        Button("Clipboard History…  ⌃⌥V") { ClipboardPanelController.shared.show() }
        Button("Show or Hide Tool Dock  ⌃⌥D") { DockController.shared.toggle() }
        Divider()
        if !jobs.active.isEmpty {
            Text("\(jobs.active.count) job\(jobs.active.count == 1 ? "" : "s") running")
            Button("Show Jobs") { AppState.shared.sidebar = .jobs; WindowManager.shared.showMain() }
            Divider()
        }
        Menu(awake.isActive ? "Keep Awake: \(awake.statusText)" : "Keep Awake") {
            ForEach(KeepAwake.presets, id: \.1) { preset in
                Button(preset.0) { awake.start(minutes: preset.1) }
            }
            if awake.isActive {
                Divider()
                Button("Turn Off") { awake.stop() }
            }
        }
        Button("Capture Text from Screen") { Task { await CaptureTextAction.run() } }
        Button("Pick a Color") { ColorSampler.sample() }
        Button("Eject All Disks") { Task { await EjectAll.run() } }
        Divider()
        UpdateToolnestButton()
        SettingsLink { Text("Settings…") }
        Button("Quit Toolnest") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// "Update Toolnest…" — shared by the menu-bar extra and the app menu.
struct UpdateToolnestButton: View {
    @State private var updater = Updater.shared

    var body: some View {
        Button(updater.isUpdating ? "Updating Toolnest…" : "Update Toolnest…") { updater.run() }
            .disabled(!updater.isAvailable || updater.isUpdating)
            .help(updater.isAvailable ? "Get the latest version from GitHub, rebuild and reopen"
                                      : "Needs the GitHub copy at ~/Developer/Toolnest")
    }
}
