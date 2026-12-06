import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

private let mediaTypes: [UTType] = [.audio, .movie, .video]

struct CleanAudioTool: View {
    @State private var strength = 1
    @State private var normalize = true
    var body: some View {
        let strength = self.strength, normalize = self.normalize
        BatchTool(tool: .cleanAudio, types: mediaTypes, actionTitle: "Clean Up",
                  note: "Runs entirely on your Mac. Videos keep their picture.") {
            Picker("Noise reduction", selection: $strength) { Text("Gentle").tag(0); Text("Standard").tag(1); Text("Strong").tag(2) }
                .pickerStyle(.segmented)
            Toggle("Even out the volume", isOn: $normalize)
        } each: { url, out, progress in
            let nr = [12, 20, 30][strength]
            var chain = ["highpass=f=80", "lowpass=f=14000", "afftdn=nr=\(nr):nf=-30:tn=1", "anlmdn=s=\(["0.0005", "0.001", "0.002"][strength])"]
            if strength > 0 { chain.append("agate=threshold=0.008:ratio=2:attack=10:release=250") }
            if normalize { chain.append("loudnorm=I=-16:TP=-1.5:LRA=11") }
            let filter = chain.joined(separator: ",")
            let duration = await FFmpeg.duration(of: url)
            let isVideo = url.conforms(to: [.movie, .video])
            let dest = out.file(for: url, suffix: "clean", ext: isVideo ? "mp4" : "m4a")
            var args = ["-i", url.path, "-af", filter]
            args += isVideo ? ["-c:v", "copy", "-c:a", "aac", "-b:a", "192k"] : ["-vn", "-c:a", "aac", "-b:a", "192k"]
            try await FFmpeg.run(args + [dest.path], duration: duration, progress: progress)
        }
    }
}

struct ExtractAudioTool: View {
    @State private var format = "m4a"
    var body: some View {
        let format = self.format
        BatchTool(tool: .extractAudio, types: [.movie, .video], actionTitle: "Extract") {
            Picker("Format", selection: $format) { Text("M4A").tag("m4a"); Text("MP3").tag("mp3"); Text("WAV").tag("wav"); Text("FLAC").tag("flac") }
                .pickerStyle(.segmented)
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            try await FFmpeg.run(["-i", url.path, "-vn"] + AudioFormats.codec(format) + [out.file(for: url, ext: format).path], duration: duration, progress: progress)
        }
    }
}

struct ConvertAudioTool: View {
    @State private var format = "mp3"
    var body: some View {
        let format = self.format
        BatchTool(tool: .convertAudio, types: mediaTypes, actionTitle: "Convert") {
            Picker("Format", selection: $format) {
                Text("MP3").tag("mp3"); Text("M4A").tag("m4a"); Text("WAV").tag("wav"); Text("FLAC").tag("flac"); Text("AIFF").tag("aiff")
            }
            .pickerStyle(.segmented)
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            try await FFmpeg.run(["-i", url.path, "-vn"] + AudioFormats.codec(format) + [out.file(for: url, ext: format).path], duration: duration, progress: progress)
        }
    }
}

enum AudioFormats {
    static func codec(_ format: String) -> [String] {
        switch format {
        case "mp3": ["-c:a", "libmp3lame", "-q:a", "2"]
        case "m4a": ["-c:a", "aac", "-b:a", "192k"]
        case "wav": ["-c:a", "pcm_s16le"]
        case "flac": ["-c:a", "flac"]
        case "aiff": ["-c:a", "pcm_s16be"]
        default: []
        }
    }
}

// MARK: - Record Audio

@MainActor @Observable
final class AudioRecorderModel: NSObject, AVAudioRecorderDelegate {
    var recorder: AVAudioRecorder?
    var level: Float = 0
    var started: Date?
    var error: String?
    private var timer: Timer?

    var isRecording: Bool { recorder?.isRecording == true }

    func start() async {
        error = nil
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        guard granted else { error = "Allow microphone access for Toolnest in System Settings › Privacy & Security › Microphone."; return }
        let url = Temp.file(ext: "m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            r.delegate = self
            guard r.record() else { throw ToolError("Couldn't start recording.") }
            recorder = r
            started = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let r = self.recorder else { return }
                    r.updateMeters()
                    self.level = max(0, (r.averagePower(forChannel: 0) + 60) / 60)
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() -> URL? {
        timer?.invalidate(); timer = nil
        guard let r = recorder else { return nil }
        r.stop()
        recorder = nil
        started = nil
        level = 0
        return r.url
    }
}

struct RecordAudioTool: View {
    @State private var model = AudioRecorderModel()
    @State private var transcribe = true
    @State private var locale = Locale.current
    @State private var transcript = ""
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack(spacing: 18) {
                    Button {
                        if model.isRecording { finish() } else { Task { await model.start() } }
                    } label: {
                        Image(systemName: model.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(model.isRecording ? Color.red : Theme.brand))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.space, modifiers: [])
                    VStack(alignment: .leading, spacing: 8) {
                        if let started = model.started {
                            TimelineView(.periodic(from: started, by: 0.5)) { ctx in
                                Text(Format.duration(ctx.date.timeIntervalSince(started))).font(.title.monospacedDigit())
                            }
                            ProgressView(value: Double(model.level)).tint(Theme.brand)
                        } else {
                            Text("Press to record").font(.title3)
                            Text("Space bar starts and stops.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            OptionsCard {
                Toggle("Transcribe when I stop", isOn: $transcribe)
                if transcribe {
                    Picker("Language", selection: $locale) {
                        ForEach(SpeechEngine.locales, id: \.identifier) { Text(Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier).tag($0) }
                    }
                }
            }
            ErrorText(message: model.error)
            if !transcript.isEmpty { CopyableText(text: transcript) }
            LastJobStatus(tool: .recordAudio)
        }
    }

    private func finish() {
        guard let file = model.stop() else { return }
        let transcribe = self.transcribe, locale = self.locale
        jobs.run(.recordAudio, title: "Voice Note") { job, out in
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let name = "Voice Note \(f.string(from: Date()))"
            let audio = out.file(named: name, ext: "m4a")
            try FileManager.default.moveItem(at: file, to: audio)
            if transcribe {
                job.note("Transcribing…")
                let segments = try await SpeechEngine.transcribe(audio, locale: locale, progress: job.reporter)
                let text = SpeechEngine.plainText(segments)
                try text.write(to: out.file(named: name, ext: "txt"), atomically: true, encoding: .utf8)
                await MainActor.run { transcript = text }
            }
        }
    }
}
