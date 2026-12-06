import SwiftUI
import AVFoundation
import Speech
import ApplicationServices

/// Hold a key, speak, release: the text is typed into whatever app is in front.
@MainActor @Observable
final class DictationController {
    static let shared = DictationController()

    var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "dictationEnabled"); installKeyMonitorIfEnabled() } }
    var locale: Locale = .current
    private(set) var isListening = false
    private(set) var liveText = ""
    private(set) var history: [String] = []
    var error: String?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var hud: FloatingPanel?

    private init() {
        enabled = UserDefaults.standard.bool(forKey: "dictationEnabled")
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func installKeyMonitorIfEnabled() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil; localMonitor = nil
        guard enabled else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        let key = SettingsStore.shared.dictationKey
        guard event.keyCode == key.keyCode else { return }
        let flag: NSEvent.ModifierFlags = switch key {
        case .rightOption: .option
        case .rightCommand: .command
        case .function: .function
        }
        let down = event.modifierFlags.contains(flag)
        if down && !isListening { begin() } else if !down && isListening { end() }
    }

    func begin() {
        error = nil
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            SFSpeechRecognizer.requestAuthorization { _ in }
            error = "Allow Speech Recognition for Toolnest, then try again."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            error = "Dictation isn't available for this language."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch {
            self.error = "Couldn't use the microphone: \(error.localizedDescription)"
            return
        }
        liveText = ""
        isListening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let result else { return }
            let text = result.bestTranscription.formattedString
            Task { @MainActor in self?.liveText = text }
        }
        showHUD()
    }

    func end() {
        guard isListening else { return }
        isListening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        Task {
            // Give the recognizer a moment to deliver the final words.
            try? await Task.sleep(for: .milliseconds(700))
            task?.cancel(); task = nil; request = nil
            hideHUD()
            var text = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            if SettingsStore.shared.dictationCleanup, AIAvailability.isAvailable {
                text = (try? await AI.tidyDictation(text)) ?? text
            }
            history.insert(text, at: 0)
            if history.count > 20 { history.removeLast() }
            Self.type(text)
        }
    }

    /// Pastes text into the frontmost app, then restores the clipboard.
    static func type(_ text: String) {
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard hasAccessibility else { return } // Text stays on the clipboard.
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let saved { pb.clearContents(); pb.setString(saved, forType: .string) }
        }
    }

    private func showHUD() {
        if hud == nil {
            let p = FloatingPanel(size: NSSize(width: 360, height: 70))
            p.setGlassContent(DictationHUD())
            p.ignoresMouseEvents = true
            hud = p
        }
        if let screen = NSScreen.main?.visibleFrame, let hud {
            hud.setFrameOrigin(NSPoint(x: screen.midX - hud.frame.width / 2, y: screen.minY + 60))
        }
        hud?.orderFrontRegardless()
    }

    private func hideHUD() { hud?.orderOut(nil) }
}

private struct DictationHUD: View {
    @State private var controller = DictationController.shared
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.title2).foregroundStyle(Theme.brand).symbolEffect(.variableColor.iterative)
            Text(controller.liveText.isEmpty ? "Listening…" : controller.liveText)
                .lineLimit(2).truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DictationTool: View {
    @State private var controller = DictationController.shared
    @State private var settings = SettingsStore.shared
    @State private var trusted = DictationController.hasAccessibility

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $controller.enabled) {
                        Text("Hold \(settings.dictationKey.title) anywhere to dictate").font(.headline)
                    }
                    .toggleStyle(.switch)
                    Text("Speak while holding the key. When you let go, the text is typed into the app you're using. Recognition happens on your Mac.")
                        .foregroundStyle(.secondary)
                }
            }
            OptionsCard {
                Picker("Key", selection: $settings.dictationKey) { ForEach(DictationKey.allCases) { Text($0.title).tag($0) } }
                Picker("Language", selection: $controller.locale) {
                    ForEach(SpeechEngine.locales, id: \.identifier) { Text(Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier).tag($0) }
                }
                Toggle("Tidy up punctuation and filler words with Apple Intelligence", isOn: $settings.dictationCleanup)
                    .disabled(!AIAvailability.isAvailable)
            }
            if !trusted {
                HStack {
                    Image(systemName: "hand.raised").foregroundStyle(.orange)
                    Text("To type into other apps, allow Toolnest under Accessibility. Until then the text is copied to your clipboard.")
                    Spacer()
                    Button("Allow…") { DictationController.requestAccessibility() }
                }
                .padding(12)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Button(controller.isListening ? "Stop" : "Try It Here") {
                    if controller.isListening { controller.end() } else { controller.begin() }
                }
                if controller.isListening { Text(controller.liveText.isEmpty ? "Listening…" : controller.liveText).foregroundStyle(.secondary) }
            }
            ErrorText(message: controller.error)
            if !controller.history.isEmpty {
                Text("Recent dictations").font(.headline)
                ForEach(Array(controller.history.enumerated()), id: \.offset) { _, t in
                    HStack { Text(t).lineLimit(2); Spacer(); Button("Copy") { Clipboard.copy(t) }.buttonStyle(.borderless) }
                }
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = DictationController.hasAccessibility }
        .onChange(of: settings.dictationKey) { _, _ in controller.installKeyMonitorIfEnabled() }
    }
}
