import SwiftUI
import Translation
import UniformTypeIdentifiers

struct TranscribeTool: View {
    @State private var locale = Locale.current
    @State private var txt = true
    @State private var srt = true
    @State private var vtt = false

    var body: some View {
        let locale = self.locale, txt = self.txt, srt = self.srt, vtt = self.vtt
        BatchTool(tool: .transcribe, types: [.audio, .movie, .video], actionTitle: "Transcribe", canRun: txt || srt || vtt,
                  note: "Runs offline on your Mac. Long files take a while.") {
            Picker("Spoken language", selection: $locale) {
                ForEach(SpeechEngine.locales, id: \.identifier) { Text(Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier).tag($0) }
            }
            Toggle("Text transcript (.txt)", isOn: $txt)
            Toggle("Subtitles (.srt)", isOn: $srt)
            Toggle("Web subtitles (.vtt)", isOn: $vtt)
        } each: { url, out, progress in
            let segments = try await SpeechEngine.transcribe(url, locale: locale, progress: progress)
            guard !segments.isEmpty else { throw ToolError("No speech was found in \(url.lastPathComponent).") }
            let cues = SpeechEngine.cues(segments)
            if txt { try SpeechEngine.plainText(segments).write(to: out.file(for: url, ext: "txt"), atomically: true, encoding: .utf8) }
            if srt { try SpeechEngine.srt(cues).write(to: out.file(for: url, ext: "srt"), atomically: true, encoding: .utf8) }
            if vtt { try SpeechEngine.vtt(cues).write(to: out.file(for: url, ext: "vtt"), atomically: true, encoding: .utf8) }
        }
    }
}

struct ExtractTextTool: View {
    @State private var files: [URL] = []
    @State private var result = ""
    @State private var working = false
    @State private var error: String?
    @Environment(AppState.self) private var state
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FileInput(files: $files, types: [.image, .pdf], prompt: "Drop images, screenshots or scanned PDFs")
            HStack {
                Button("Paste Image") {
                    if let img = NSImage(pasteboard: .general), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        result = (try? ImageOps.text(in: cg)) ?? ""
                    }
                }
                Button("Capture from Screen") { Task { if let t = await CaptureTextAction.run() { result = t } } }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Read Text") { read() }.buttonStyle(.borderedProminent).disabled(files.isEmpty || working)
                Button("Save as Text Files") { save() }.disabled(files.isEmpty)
            }
            ErrorText(message: error)
            if !result.isEmpty { CopyableText(text: result, minHeight: 220) }
            LastJobStatus(tool: .extractText)
        }
        .onAppear { let p = state.takePendingFiles(for: .extractText); if !p.isEmpty { files = p; read() } }
    }

    private func read() {
        let inputs = files
        working = true; error = nil
        Task.detached {
            var parts: [String] = []
            var failure: String?
            for url in inputs {
                do { parts.append(try DocumentText.read(url)) } catch { failure = error.localizedDescription }
            }
            let text = parts.joined(separator: "\n\n———\n\n")
            await MainActor.run {
                result = text; error = failure; working = false
            }
        }
    }

    private func save() {
        let inputs = files
        jobs.run(.extractText, title: "Extract Text: \(inputs.count) file\(inputs.count == 1 ? "" : "s")") { job, out in
            for (i, url) in inputs.enumerated() {
                try DocumentText.read(url).write(to: out.file(for: url, ext: "txt"), atomically: true, encoding: .utf8)
                job.report(Double(i + 1) / Double(inputs.count))
            }
        }
    }
}

struct SummarizeTool: View {
    @State private var text = ""
    @State private var files: [URL] = []
    @State private var style: AI.SummaryStyle = .keyPoints
    @State private var summary = ""
    @State private var working = false
    @State private var error: String?
    @Environment(Dependencies.self) private var deps
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextInputArea(text: $text, placeholder: "Paste text, or drop a document below", minHeight: 140)
            FileInput(files: $files, types: UTType.documents + [.image], multiple: false, prompt: "Drop a PDF, Word, text or Markdown file")
            OptionsCard {
                Picker("Format", selection: $style) { ForEach(AI.SummaryStyle.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
            }
            HStack {
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Summarize") { run() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled((text.isEmpty && files.isEmpty) || working || !deps.isSatisfied(.appleIntelligence))
            }
            ErrorText(message: error)
            if !summary.isEmpty { CopyableText(text: summary) }
        }
        .onAppear { let p = state.takePendingFiles(for: .summarize); if let f = p.first { files = [f] } }
    }

    private func run() {
        working = true; error = nil; summary = ""
        let file = files.first, pasted = text, style = self.style
        Task {
            do {
                let source = try await Task.detached { try file.map(DocumentText.read) ?? pasted }.value
                summary = try await AI.summarize(source, style: style)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

// MARK: - Translate (Apple's on-device Translation framework)

struct TranslateTool: View {
    @State private var source = ""
    @State private var output = ""
    @State private var files: [URL] = []
    @State private var from: String = "auto"
    @State private var to: String = Locale.current.language.languageCode?.identifier == "en" ? "es" : "en"
    @State private var configuration: TranslationSession.Configuration?
    @State private var working = false
    @State private var error: String?
    @Environment(JobCenter.self) private var jobs

    static let languages: [(String, String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("pt-BR", "Portuguese (Brazil)"),
        ("pt-PT", "Portuguese (Portugal)"), ("nl", "Dutch"), ("pl", "Polish"), ("ru", "Russian"), ("uk", "Ukrainian"), ("tr", "Turkish"),
        ("ar", "Arabic"), ("hi", "Hindi"), ("ja", "Japanese"), ("ko", "Korean"), ("zh-Hans", "Chinese (Simplified)"),
        ("zh-Hant", "Chinese (Traditional)"), ("th", "Thai"), ("vi", "Vietnamese"), ("id", "Indonesian"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("From", selection: $from) {
                    Text("Detect").tag("auto")
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                Button { if from != "auto" { let f = from, t = to, s = source, o = output; from = t; to = f; source = o; output = s } } label: { Image(systemName: "arrow.left.arrow.right") }
                    .buttonStyle(.borderless)
                Picker("To", selection: $to) { ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) } }
            }
            HStack(alignment: .top, spacing: 12) {
                TextInputArea(text: $source, placeholder: "Type or paste text", minHeight: 220)
                TextInputArea(text: $output, placeholder: "Translation", minHeight: 220)
            }
            HStack {
                Button("Copy Translation") { Clipboard.copy(output) }.disabled(output.isEmpty)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Translate") { start() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(source.isEmpty && files.isEmpty || working)
            }
            Divider()
            Text("Documents and subtitles").font(.headline)
            FileInput(files: $files, types: [.plainText, .srt, .markdown, UTType(filenameExtension: "vtt") ?? .plainText, .docx, .rtf, .pdf],
                      prompt: "Drop .srt subtitles or documents to translate (timing and line breaks are kept)")
            ErrorText(message: error)
            Text("The first time you use a language pair, macOS may ask to download it. After that it works offline.")
                .font(.caption).foregroundStyle(.secondary)
            LastJobStatus(tool: .translate)
        }
        .translationTask(configuration) { session in
            await translate(using: session)
        }
    }

    private func start() {
        error = nil
        let src: Locale.Language? = from == "auto" ? nil : Locale.Language(identifier: from)
        let target = Locale.Language(identifier: to)
        if configuration?.source == src && configuration?.target == target {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: src, target: target)
        }
    }

    private func translate(using session: TranslationSession) async {
        working = true
        defer { working = false }
        do {
            if !source.isEmpty {
                let paragraphs = source.components(separatedBy: "\n")
                output = try await Self.translateLines(paragraphs, session: session).joined(separator: "\n")
            }
            if !files.isEmpty {
                let inputs = files
                var results: [(URL, String)] = []
                for url in inputs {
                    if url.pathExtension.lowercased() == "srt" || url.pathExtension.lowercased() == "vtt" {
                        let raw = try String(contentsOf: url, encoding: .utf8)
                        results.append((url, try await Self.translateSubtitles(raw, session: session)))
                    } else {
                        let lines = try DocumentText.read(url).components(separatedBy: "\n")
                        results.append((url, try await Self.translateLines(lines, session: session).joined(separator: "\n")))
                    }
                }
                let lang = to
                jobs.run(.translate, title: "Translate \(inputs.count) file\(inputs.count == 1 ? "" : "s")") { _, out in
                    for (url, text) in results {
                        let ext = ["srt", "vtt", "md", "txt"].contains(url.pathExtension.lowercased()) ? url.pathExtension : "txt"
                        try text.write(to: out.file(for: url, suffix: lang, ext: ext), atomically: true, encoding: .utf8)
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Translates lines in batches, keeping empty lines in place.
    static func translateLines(_ lines: [String], session: TranslationSession) async throws -> [String] {
        var result = lines
        let indices = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        for batch in stride(from: 0, to: indices.count, by: 50).map({ Array(indices[$0..<min($0 + 50, indices.count)]) }) {
            let requests = batch.map { TranslationSession.Request(sourceText: lines[$0], clientIdentifier: String($0)) }
            for response in try await session.translations(from: requests) {
                if let id = response.clientIdentifier, let i = Int(id) { result[i] = response.targetText }
            }
        }
        return result
    }

    /// Translates only the text lines of SRT/VTT, keeping numbers and timings.
    static func translateSubtitles(_ text: String, session: TranslationSession) async throws -> String {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let isText: (String) -> Bool = { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.contains("-->") && Int(t) == nil && t != "WEBVTT"
        }
        let textIndices = lines.indices.filter { isText(lines[$0]) }
        let translated = try await translateLines(textIndices.map { lines[$0] }, session: session)
        for (k, i) in textIndices.enumerated() { lines[i] = translated[k] }
        return lines.joined(separator: "\n")
    }
}
