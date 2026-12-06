import SwiftUI

struct DownloadVideoTool: View {
    @State private var links = ""
    @State private var quality = "best"
    @State private var subtitles = false
    @State private var subLang = "en"
    @Environment(JobCenter.self) private var jobs
    @Environment(Dependencies.self) private var deps

    private var urls: [String] {
        links.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map(String.init)
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard(title: "Links") {
                TextInputArea(text: $links, placeholder: "Paste one or more links from YouTube, X, TikTok, Instagram, Vimeo…", minHeight: 80)
                HStack {
                    Button("Paste") { links += (links.isEmpty ? "" : "\n") + (NSPasteboard.general.string(forType: .string) ?? "") }
                    Spacer()
                    Text("\(urls.count) link\(urls.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
            }
            OptionsCard {
                Picker("Quality", selection: $quality) {
                    Text("Best").tag("best"); Text("1080p").tag("1080"); Text("720p").tag("720"); Text("480p").tag("480"); Text("Audio only").tag("audio")
                }
                .pickerStyle(.segmented)
                Toggle("Download subtitles too", isOn: $subtitles)
                if subtitles { TextField("Subtitle language codes", text: $subLang, prompt: Text("en, es")) }
            }
            Text("Only download videos you have the right to save.").font(.caption).foregroundStyle(.secondary)
            RunBar(title: "Download", enabled: !urls.isEmpty && deps.ytdlp != nil, action: run)
            LastJobStatus(tool: .downloadVideo)
        }
    }

    private func run() {
        let list = urls, quality = self.quality, subtitles = self.subtitles, subLang = self.subLang
        guard let ytdlp = deps.ytdlp else { return }
        let ffmpegDir = deps.ffmpeg?.deletingLastPathComponent().path
        jobs.run(.downloadVideo, title: list.count == 1 ? "Download: \(list[0])" : "Download \(list.count) videos") { job, out in
            for (i, link) in list.enumerated() {
                try Task.checkCancellation()
                job.note("\(i + 1) of \(list.count): \(link)")
                let step = job.reporter.step(i, of: list.count)
                var args = ["--newline", "--no-playlist", "--restrict-filenames", "--no-mtime",
                            "-o", out.staging.appendingPathComponent("%(title).120B [%(id)s].%(ext)s").path]
                if let ffmpegDir { args += ["--ffmpeg-location", ffmpegDir] }
                switch quality {
                case "audio": args += ["-x", "--audio-format", "m4a"]
                case "best": args += ["-f", "bv*+ba/b", "--merge-output-format", "mp4"]
                default: args += ["-f", "bv*[height<=\(quality)]+ba/b[height<=\(quality)]", "--merge-output-format", "mp4"]
                }
                if subtitles { args += ["--write-subs", "--write-auto-subs", "--sub-langs", subLang.replacingOccurrences(of: " ", with: ""), "--convert-subs", "srt"] }
                args.append(link)
                let result = try await ProcessRunner.run(ytdlp, args, onStdout: { line in
                    // "[download]  42.3% of ..."
                    guard line.hasPrefix("[download]"), let pct = line.split(separator: " ").first(where: { $0.hasSuffix("%") }),
                          let v = Double(pct.dropLast()) else { return }
                    step(v / 100)
                })
                guard result.succeeded else {
                    let message = result.stderr.split(whereSeparator: \.isNewline).last(where: { $0.contains("ERROR") }).map(String.init) ?? result.errorSummary
                    throw ToolError(message.replacingOccurrences(of: "ERROR: ", with: ""))
                }
            }
        }
    }
}
