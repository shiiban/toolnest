import SwiftUI
import ScreenCaptureKit
import AVFoundation

@MainActor @Observable
final class ScreenRecorder: NSObject {
    static let shared = ScreenRecorder()

    enum State: Equatable { case idle, picking, recording(Date), finishing }
    var state: State = .idle
    var error: String?
    var captureAudio = true
    var captureMicrophone = false
    var showCursor = true
    var lastRecording: URL?

    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var fileURL: URL?
    private var finishContinuation: CheckedContinuation<Void, Never>?

    var isRecording: Bool { if case .recording = state { true } else { false } }

    /// Opens the system picker so you can choose a display, window or app.
    func pickAndRecord() {
        error = nil
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay, .singleWindow, .singleApplication]
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        state = .picking
        picker.present()
    }

    func recordMainDisplay() {
        error = nil
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
                    throw ToolError("No display found.")
                }
                let mine = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
                let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
                try await start(filter: filter)
            } catch {
                self.fail(error)
            }
        }
    }

    private func start(filter: SCContentFilter) async throws {
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(filter.contentRect.width * scale) / 2 * 2
        config.height = Int(filter.contentRect.height * scale) / 2 * 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = showCursor
        config.capturesAudio = captureAudio
        config.captureMicrophone = captureMicrophone
        config.excludesCurrentProcessAudio = true
        config.queueDepth = 6

        let url = Temp.file(ext: "mov")
        let recConfig = SCRecordingOutputConfiguration()
        recConfig.outputURL = url
        recConfig.outputFileType = .mov
        recConfig.videoCodecType = .hevc
        let output = SCRecordingOutput(configuration: recConfig, delegate: self)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addRecordingOutput(output)
        try await stream.startCapture()
        self.stream = stream
        self.output = output
        self.fileURL = url
        state = .recording(Date())
    }

    func stop() {
        guard let stream, isRecording else { return }
        state = .finishing
        Task {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                self.finishContinuation = cont
                Task { try? await stream.stopCapture() }
                // Safety net in case the delegate never fires.
                Task { try? await Task.sleep(for: .seconds(5)); self.resumeFinish() }
            }
            self.stream = nil
            self.output = nil
            guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else {
                state = .idle
                return
            }
            state = .idle
            JobCenter.shared.run(.recordScreen, title: "Screen Recording") { _, out in
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                let dest = out.file(named: "Screen Recording \(f.string(from: Date()))", ext: "mov")
                try FileManager.default.moveItem(at: url, to: dest)
                await MainActor.run { ScreenRecorder.shared.lastRecording = dest }
            }
        }
    }

    private func resumeFinish() {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    private func fail(_ error: Error) {
        self.error = error.localizedDescription
        state = .idle
        stream = nil
        output = nil
    }
}

extension ScreenRecorder: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            picker.remove(self)
            picker.isActive = false
            if self.state == .picking { self.state = .idle }
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            picker.remove(self)
            picker.isActive = false
            guard self.state == .picking else { return }
            do { try await self.start(filter: filter) } catch { self.fail(error) }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.fail(error) }
    }
}

extension ScreenRecorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if self.state == .finishing { self.resumeFinish() } else { self.fail(error) }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.resumeFinish() }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            self.error = error.localizedDescription
            self.resumeFinish()
        }
    }
}

struct RecordScreenTool: View {
    @State private var recorder = ScreenRecorder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard {
                Toggle("Record system sound", isOn: $recorder.captureAudio)
                Toggle("Record my microphone", isOn: $recorder.captureMicrophone)
                Toggle("Show the pointer", isOn: $recorder.showCursor)
            }
            switch recorder.state {
            case .idle:
                HStack {
                    Button { recorder.pickAndRecord() } label: { Label("Choose What to Record…", systemImage: "rectangle.dashed") }
                        .controlSize(.large)
                    Button { recorder.recordMainDisplay() } label: { Label("Record Entire Screen", systemImage: "record.circle") }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
            case .picking:
                HStack { ProgressView().controlSize(.small); Text("Choose a display, window or app in the picker…") }
            case .recording(let since):
                HStack(spacing: 14) {
                    Circle().fill(.red).frame(width: 12, height: 12)
                    TimelineView(.periodic(from: since, by: 1)) { ctx in
                        Text(Format.duration(ctx.date.timeIntervalSince(since))).font(.title2.monospacedDigit())
                    }
                    Spacer()
                    Button { recorder.stop() } label: { Label("Stop Recording", systemImage: "stop.fill") }
                        .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
                        .keyboardShortcut(".", modifiers: .command)
                }
                Text("Stop from here, the menu bar icon, or with ⌘. while Toolnest is in front.").font(.caption).foregroundStyle(.secondary)
            case .finishing:
                HStack { ProgressView().controlSize(.small); Text("Saving the recording…") }
            }
            ErrorText(message: recorder.error)
            Text("The first time, macOS asks you to allow Screen Recording for Toolnest in System Settings › Privacy & Security.")
                .font(.caption).foregroundStyle(.secondary)
            LastJobStatus(tool: .recordScreen)
        }
    }
}
