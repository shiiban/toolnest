import SwiftUI
import AVFoundation
import NaturalLanguage
import UniformTypeIdentifiers

enum CaptureTextAction {
    /// Lets you select part of the screen and copies the text in it.
    @MainActor @discardableResult
    static func run() async -> String? {
        guard let url = await ScreenCapture.capture(mode: .interactive) else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let image = try? ImageOps.load(url).image, let text = try? ImageOps.text(in: image), !text.isEmpty else {
            NSSound.beep()
            return nil
        }
        Clipboard.copy(text)
        return text
    }
}

struct CaptureTextTool: View {
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button { Task { if let t = await CaptureTextAction.run() { text = t } } } label: {
                    Label("Select Area on Screen", systemImage: "text.viewfinder").frame(minWidth: 200)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                Text("The text is copied to your clipboard. Also in the menu bar.").font(.caption).foregroundStyle(.secondary)
            }
            if !text.isEmpty { CopyableText(text: text) }
        }
    }
}

// MARK: - Text to Speech

@MainActor @Observable
final class SpeechSynth: NSObject, AVSpeechSynthesizerDelegate {
    let synth = AVSpeechSynthesizer()
    var speaking = false
    override init() { super.init(); synth.delegate = self }

    func speak(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = rate
        synth.speak(u)
        speaking = true
    }

    func stop() { synth.stopSpeaking(at: .immediate); speaking = false }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false }
    }
}

enum SpeechExport {
    /// Renders speech into an M4A file.
    static func write(_ text: String, voiceID: String?, rate: Float, to url: URL) async throws {
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        utterance.rate = rate
        let fileBox = Locked<AVAudioFile?>(nil)
        let failure = Locked<Error?>(nil)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let finished = Locked(false)
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if !finished.withLock({ d -> Bool in defer { d = true }; return d }) {
                        fileBox.withLock { $0 = nil } // closes the file
                        if let e = failure.current { cont.resume(throwing: e) } else { cont.resume() }
                    }
                    return
                }
                do {
                    try fileBox.withLock { file in
                        if file == nil {
                            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.format.sampleRate,
                                                           AVNumberOfChannelsKey: pcm.format.channelCount, AVEncoderBitRateKey: 128_000]
                            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                        }
                        try file?.write(from: pcm)
                    }
                } catch {
                    failure.withLock { $0 = error }
                }
            }
        }
        _ = synth
    }
}

struct TextToSpeechTool: View {
    @State private var text = ""
    @State private var files: [URL] = []
    @State private var voiceID = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())?.identifier ?? ""
    @State private var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    @State private var synth = SpeechSynth()
    @State private var error: String?
    @Environment(JobCenter.self) private var jobs

    private var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().sorted { ($0.language, $1.quality.rawValue, $0.name) < ($1.language, $0.quality.rawValue, $1.name) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextInputArea(text: $text, placeholder: "Type or paste text to read aloud", minHeight: 160)
            FileInput(files: $files, types: UTTypeList.readable, multiple: false, prompt: "Or drop a text, Word or PDF document")
            OptionsCard(title: "Voice") {
                Picker("Voice", selection: $voiceID) {
                    ForEach(voices, id: \.identifier) { v in
                        Text("\(v.name) · \(Locale.current.localizedString(forIdentifier: v.language) ?? v.language)\(v.quality == .premium ? " · Premium" : v.quality == .enhanced ? " · Enhanced" : "")").tag(v.identifier)
                    }
                }
                HStack {
                    Text("Speed")
                    Slider(value: $rate, in: AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate)
                }
                Text("Download more natural voices in System Settings › Accessibility › Spoken Content.").font(.caption).foregroundStyle(.secondary)
            }
            ErrorText(message: error)
            HStack {
                Button(synth.speaking ? "Stop" : "Listen") {
                    if synth.speaking { synth.stop() } else if let t = currentText() { synth.speak(String(t.prefix(5000)), voice: AVSpeechSynthesisVoice(identifier: voiceID), rate: rate) }
                }
                Spacer()
                Button("Save as Audio") { save() }.buttonStyle(.borderedProminent).disabled(text.isEmpty && files.isEmpty)
            }
            LastJobStatus(tool: .textToSpeech)
        }
    }

    private func currentText() -> String? {
        if let f = files.first {
            do { return try DocumentText.read(f) } catch { self.error = error.localizedDescription; return nil }
        }
        return text.isEmpty ? nil : text
    }

    private func save() {
        guard let content = currentText() else { return }
        let voice = voiceID, rate = self.rate, name = files.first?.baseName ?? "Speech"
        jobs.run(.textToSpeech, title: "Text to Speech: \(name)") { _, out in
            try await SpeechExport.write(content, voiceID: voice, rate: rate, to: out.file(named: name, ext: "m4a"))
        }
    }
}

enum UTTypeList {
    static let readable = [UTType.plainText, .markdown, .rtf, .docx, .odt, .pdf, .html]
}

// MARK: - Word Counter

struct WordCounterTool: View {
    @State private var text = ""

    var body: some View {
        let stats = Self.stats(text)
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                stat("Words", stats.words)
                stat("Characters", stats.characters)
                stat("Without spaces", stats.noSpaces)
                stat("Sentences", stats.sentences)
                stat("Paragraphs", stats.paragraphs)
                stat("Lines", stats.lines)
                statText("Reading time", Format.duration(Double(stats.words) / 238 * 60))
                statText("Speaking time", Format.duration(Double(stats.words) / 140 * 60))
            }
            TextInputArea(text: $text, placeholder: "Type or paste text", minHeight: 260)
            HStack {
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Clear") { text = "" }
                Spacer()
                if let lang = NLLanguageRecognizer.dominantLanguage(for: text), !text.isEmpty {
                    Text("Language: \(Locale.current.localizedString(forLanguageCode: lang.rawValue) ?? lang.rawValue)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func stat(_ title: String, _ value: Int) -> some View { statText(title, value.formatted()) }

    private func statText(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    struct Stats { var words = 0, characters = 0, noSpaces = 0, sentences = 0, paragraphs = 0, lines = 0 }

    static func stats(_ text: String) -> Stats {
        var s = Stats()
        guard !text.isEmpty else { return s }
        s.characters = text.count
        s.noSpaces = text.filter { !$0.isWhitespace }.count
        s.lines = text.components(separatedBy: .newlines).count
        s.paragraphs = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let words = NLTokenizer(unit: .word); words.string = text
        s.words = words.tokens(for: text.startIndex..<text.endIndex).count
        let sentences = NLTokenizer(unit: .sentence); sentences.string = text
        s.sentences = sentences.tokens(for: text.startIndex..<text.endIndex).count
        return s
    }
}

// MARK: - Case Converter

struct CaseConverterTool: View {
    @State private var text = ""

    enum Style: String, CaseIterable, Identifiable {
        case upper = "UPPER CASE", lower = "lower case", title = "Title Case", sentence = "Sentence case",
             camel = "camelCase", pascal = "PascalCase", snake = "snake_case", kebab = "kebab-case", constant = "CONSTANT_CASE"
        var id: String { rawValue }

        func apply(_ s: String) -> String {
            switch self {
            case .upper: return s.uppercased()
            case .lower: return s.lowercased()
            case .title:
                let small: Set<String> = ["a", "an", "the", "and", "but", "or", "for", "nor", "on", "at", "to", "by", "of", "in", "with"]
                var first = true
                return s.split(separator: " ", omittingEmptySubsequences: false).map { w -> String in
                    let lower = w.lowercased()
                    defer { first = false }
                    return (!first && small.contains(lower)) ? lower : lower.prefix(1).uppercased() + lower.dropFirst()
                }.joined(separator: " ")
            case .sentence:
                var result = "", capitalizeNext = true
                for ch in s.lowercased() {
                    if capitalizeNext, ch.isLetter { result += ch.uppercased(); capitalizeNext = false } else { result.append(ch) }
                    if ".!?\n".contains(ch) { capitalizeNext = true }
                }
                return result
            case .camel, .pascal, .snake, .kebab, .constant:
                return s.components(separatedBy: "\n").map { line -> String in
                    let words = Self.words(line)
                    switch self {
                    case .camel: return words.enumerated().map { $0 == 0 ? $1.lowercased() : $1.capitalized }.joined()
                    case .pascal: return words.map(\.capitalized).joined()
                    case .snake: return words.map { $0.lowercased() }.joined(separator: "_")
                    case .kebab: return words.map { $0.lowercased() }.joined(separator: "-")
                    default: return words.map { $0.uppercased() }.joined(separator: "_")
                    }
                }.joined(separator: "\n")
            }
        }

        /// Splits on spaces, punctuation and camelCase boundaries.
        static func words(_ s: String) -> [String] {
            var words: [String] = [], current = ""
            var previous: Character?
            for ch in s {
                if ch.isLetter || ch.isNumber {
                    if let p = previous, p.isLowercase, ch.isUppercase, !current.isEmpty { words.append(current); current = "" }
                    current.append(ch)
                } else if !current.isEmpty {
                    words.append(current); current = ""
                }
                previous = ch
            }
            if !current.isEmpty { words.append(current) }
            return words
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextInputArea(text: $text, placeholder: "Type or paste text", minHeight: 140)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                ForEach(Style.allCases) { style in
                    let converted = style.apply(text)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.rawValue).font(.caption).foregroundStyle(.secondary)
                            Text(converted.isEmpty ? "—" : converted).lineLimit(2).textSelection(.enabled)
                        }
                        Spacer()
                        Button { Clipboard.copy(converted) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).disabled(text.isEmpty).help("Copy")
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
}
