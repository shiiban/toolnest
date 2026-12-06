import AVFoundation
import Speech

enum SpeechEngine {
    struct Segment: Sendable {
        let text: String
        let start: Double
        let duration: Double
        var end: Double { start + duration }
    }

    static func authorize() async throws {
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw ToolError("Toolnest needs Speech Recognition access. Turn it on in System Settings › Privacy & Security › Speech Recognition.")
        }
    }

    static var locales: [Locale] {
        SFSpeechRecognizer.supportedLocales().sorted {
            (Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) <
            (Locale.current.localizedString(forIdentifier: $1.identifier) ?? $1.identifier)
        }
    }

    /// Converts any audio/video file into an M4A the recognizer can read.
    static func audioFile(for url: URL) async throws -> URL {
        if ["m4a", "wav", "aiff", "aif", "caf", "mp3"].contains(url.pathExtension.lowercased()) { return url }
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ToolError("Couldn't read the audio in \(url.lastPathComponent).")
        }
        let tmp = Temp.file(ext: "m4a")
        try await export.export(to: tmp, as: .m4a)
        return tmp
    }

    /// Transcribes a file on device. Reports progress from partial results.
    static func transcribe(_ url: URL, locale: Locale, progress: Reporter = .none) async throws -> [Segment] {
        try await authorize()
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw ToolError("Speech recognition isn't available for \(locale.identifier).")
        }
        let audio = try await audioFile(for: url)
        defer { if audio != url { try? FileManager.default.removeItem(at: audio) } }
        let duration = await FFmpeg.duration(of: audio) ?? 0

        let request = SFSpeechURLRecognitionRequest(url: audio)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        let taskBox = Locked<SFSpeechRecognitionTask?>(nil)
        let done = Locked(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[Segment], Error>) in
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result {
                        let segments = result.bestTranscription.segments
                        if duration > 0, let last = segments.last {
                            progress(((last.timestamp + last.duration) / duration).clamped(0, 0.99))
                        }
                        if result.isFinal {
                            let finished = done.withLock { d -> Bool in defer { d = true }; return d }
                            if !finished {
                                cont.resume(returning: segments.map { Segment(text: $0.substring, start: $0.timestamp, duration: $0.duration) })
                            }
                            return
                        }
                    }
                    if let error {
                        let finished = done.withLock { d -> Bool in defer { d = true }; return d }
                        if !finished {
                            let nsError = error as NSError
                            // 1110 = no speech detected
                            if nsError.code == 1110 { cont.resume(returning: []) } else { cont.resume(throwing: error) }
                        }
                    }
                }
                taskBox.withLock { $0 = task }
            }
        } onCancel: {
            taskBox.current?.cancel()
        }
    }

    static func plainText(_ segments: [Segment]) -> String {
        var text = ""
        var previousEnd = 0.0
        for s in segments {
            if !text.isEmpty {
                text += (s.start - previousEnd > 1.5) ? "\n\n" : " "
            }
            text += s.text
            previousEnd = s.end
        }
        return text
    }

    struct Cue { var start: Double; var end: Double; var text: String }

    /// Groups word segments into readable subtitle cues.
    static func cues(_ segments: [Segment], maxDuration: Double = 5, maxChars: Int = 84) -> [Cue] {
        var cues: [Cue] = []
        var current: Cue?
        for s in segments {
            if var c = current {
                let gap = s.start - c.end
                if gap > 0.8 || s.end - c.start > maxDuration || c.text.count + s.text.count + 1 > maxChars {
                    cues.append(c)
                    current = Cue(start: s.start, end: s.end, text: s.text)
                } else {
                    c.text += " " + s.text
                    c.end = s.end
                    current = c
                }
            } else {
                current = Cue(start: s.start, end: s.end, text: s.text)
            }
        }
        if let current { cues.append(current) }
        return cues
    }

    static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { i, c in
            "\(i + 1)\n\(Format.srtTime(c.start)) --> \(Format.srtTime(max(c.end, c.start + 0.5)))\n\(wrap(c.text))\n"
        }.joined(separator: "\n")
    }

    static func vtt(_ cues: [Cue]) -> String {
        "WEBVTT\n\n" + cues.map { c in
            "\(Format.srtTime(c.start).replacingOccurrences(of: ",", with: ".")) --> \(Format.srtTime(max(c.end, c.start + 0.5)).replacingOccurrences(of: ",", with: "."))\n\(wrap(c.text))\n"
        }.joined(separator: "\n")
    }

    /// Splits long cue text into two lines.
    private static func wrap(_ text: String) -> String {
        guard text.count > 42 else { return text }
        let words = text.split(separator: " ")
        var first = "", i = 0
        while i < words.count, first.count + words[i].count < text.count / 2 + 4 { first += (first.isEmpty ? "" : " ") + words[i]; i += 1 }
        return first + "\n" + words[i...].joined(separator: " ")
    }

    /// Parses an SRT file into cues.
    static func parseSRT(_ text: String) -> [Cue] {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let parts = lines[timeIndex].components(separatedBy: "-->").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let s = srtSeconds(parts[0]), let e = srtSeconds(parts[1]) else { return nil }
            return Cue(start: s, end: e, text: lines[(timeIndex + 1)...].joined(separator: "\n"))
        }
    }

    private static func srtSeconds(_ s: String) -> Double? {
        Format.parseTime(s.replacingOccurrences(of: ",", with: ".").components(separatedBy: " ").first ?? s)
    }
}
