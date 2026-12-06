import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            HelpersSettings().tabItem { Label("Helpers", systemImage: "shippingbox") }
            ShortcutSettings().tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 520)
        .padding(20)
    }
}

private struct GeneralSettings: View {
    @State private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section("Results") {
                LabeledContent("Save to") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(settings.outputRoot.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        HStack {
                            Button("Choose…") {
                                if let url = FilePicker.folder(message: "Choose where Toolnest saves results") {
                                    settings.outputFolderPath = url.path
                                }
                            }
                            Button("Use Downloads") { settings.outputFolderPath = "" }
                                .disabled(settings.outputFolderPath.isEmpty)
                        }
                    }
                }
                Toggle("Show results in Finder when a job finishes", isOn: $settings.revealWhenDone)
                Text("Each run gets its own dated folder. The folder appears only after the whole batch succeeds, and originals are never changed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Show Toolnest in the menu bar", isOn: $settings.showInMenuBar)
                Toggle("Show Toolnest in the Dock", isOn: $settings.showDockIcon)
            }
            Section("Startup") {
                Toggle("Start Toolnest when you log in", isOn: $settings.launchAtLogin)
                Toggle("Open the Toolnest window when it starts", isOn: $settings.openWindowAtLaunch)
                Text("With the window closed, Toolnest keeps running quietly: press ⌃⌥Space from any app, or use the Tool Dock and menu-bar icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct HelpersSettings: View {
    @Environment(Dependencies.self) private var deps

    var body: some View {
        Form {
            Section("FFmpeg (video and audio tools)") {
                status(deps.ffmpeg)
                HStack {
                    Button("Install with Homebrew") { Task { await deps.install("ffmpeg") } }
                        .disabled(deps.brew == nil || deps.installing.contains("ffmpeg"))
                    Button("Choose Binary…") { deps.chooseFFmpeg() }
                    if !SettingsStore.shared.customFFmpegPath.isEmpty {
                        Button("Reset") { SettingsStore.shared.customFFmpegPath = ""; deps.refresh() }
                    }
                }
            }
            Section("yt-dlp (Download Video)") {
                status(deps.ytdlp)
                Button(deps.ytdlp == nil ? "Install with Homebrew" : "Update with Homebrew") {
                    Task { await deps.install("yt-dlp") }
                }
                .disabled(deps.brew == nil || deps.installing.contains("yt-dlp"))
            }
            Section("Homebrew") {
                status(deps.brew)
                if deps.brew == nil {
                    Link("Get Homebrew at brew.sh", destination: URL(string: "https://brew.sh")!)
                }
            }
            if !deps.installing.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Installing \(deps.installing.sorted().joined(separator: ", "))…") }
            }
            if let error = deps.lastInstallError {
                Text(error).foregroundStyle(.red).font(.caption).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .onAppear { deps.refresh() }
    }

    private func status(_ url: URL?) -> some View {
        HStack {
            Image(systemName: url == nil ? "xmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(url == nil ? Color.secondary : Color.green)
            Text(url?.path ?? "Not found").foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

private struct ShortcutSettings: View {
    @State private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section("Global shortcuts") {
                LabeledContent("Search tools from any app", value: "⌃⌥Space")
                LabeledContent("Show or hide the Tool Dock", value: "⌃⌥D")
                LabeledContent("Open favorite 1 … 9", value: "⌃⌥1 … ⌃⌥9")
                LabeledContent("Open clipboard history", value: "⌃⌥V")
                LabeledContent("Jump to a category", value: "⌘1 … ⌘8")
            }
            Section("Tool Dock") {
                Toggle("Show a dock of favorite tools on the screen edge", isOn: $settings.dockEnabled)
                Picker("Screen edge", selection: $settings.dockEdge) {
                    ForEach(DockEdge.allCases) { Text($0.title).tag($0) }
                }
                Text("Click a tool to open it, or drop files on it to start right away. Star tools to add them; the first nine also get ⌃⌥1 … ⌃⌥9.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Dictation") {
                Picker("Hold to dictate", selection: $settings.dictationKey) {
                    ForEach(DictationKey.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Tidy up dictated text with Apple Intelligence", isOn: $settings.dictationCleanup)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.dictationKey) { _, _ in DictationController.shared.installKeyMonitorIfEnabled() }
    }
}
