import SwiftUI
import AVKit
import UniformTypeIdentifiers

private let videoTypes: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie]

/// Shared H.264 settings that play everywhere.
private let compatibleVideo = ["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "+faststart"]

struct CompressVideoTool: View {
    @State private var level = 1
    @State private var maxHeight = 0
    @State private var hevc = false
    private let crf = [23, 27, 31]

    var body: some View {
        let q = self.crf[level], maxHeight = self.maxHeight, hevc = self.hevc
        BatchTool(tool: .compressVideo, types: videoTypes, actionTitle: "Compress") {
            Picker("Compression", selection: $level) {
                Text("Light").tag(0); Text("Balanced").tag(1); Text("Strong").tag(2)
            }
            .pickerStyle(.segmented)
            Picker("Resolution", selection: $maxHeight) {
                Text("Keep original").tag(0)
                Text("1080p").tag(1080)
                Text("720p").tag(720)
                Text("480p").tag(480)
            }
            Toggle("Use HEVC (smaller files, needs a recent device to play)", isOn: $hevc)
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            var args = ["-i", url.path]
            if maxHeight > 0 { args += ["-vf", "scale=-2:'min(\(maxHeight),ih)'"] }
            if hevc {
                args += ["-c:v", "libx265", "-crf", "\(q + 4)", "-preset", "medium", "-tag:v", "hvc1", "-pix_fmt", "yuv420p"]
            } else {
                args += ["-c:v", "libx264", "-crf", "\(q)", "-preset", "medium", "-pix_fmt", "yuv420p"]
            }
            args += ["-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", out.file(for: url, ext: "mp4").path]
            try await FFmpeg.run(args, duration: duration, progress: progress)
        }
    }
}

struct ConvertVideoTool: View {
    @State private var format = "mp4"
    var body: some View {
        let format = self.format
        BatchTool(tool: .convertVideo, types: videoTypes, actionTitle: "Convert") {
            Picker("Format", selection: $format) {
                Text("MP4").tag("mp4"); Text("MOV").tag("mov"); Text("WebM").tag("webm"); Text("M4V").tag("m4v"); Text("MKV").tag("mkv")
            }
            .pickerStyle(.segmented)
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            let codec: [String] = format == "webm"
                ? ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-c:a", "libopus"]
                : compatibleVideo + ["-c:a", "aac", "-b:a", "160k"]
            try await FFmpeg.run(["-i", url.path] + codec + [out.file(for: url, ext: format).path], duration: duration, progress: progress)
        }
    }
}

/// Video preview with "set start / set end" controls.
struct TrimControls: View {
    let url: URL
    @Binding var start: String
    @Binding var end: String
    @State private var player = AVPlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VideoPlayer(player: player).frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                TextField("Start", text: $start).frame(width: 110)
                Button("Set Start") { start = Format.timecode(player.currentTime().seconds) }
                Spacer()
                TextField("End", text: $end).frame(width: 110)
                Button("Set End") { end = Format.timecode(player.currentTime().seconds) }
            }
            Text("Times are h:mm:ss or seconds. Leave End empty to keep everything after Start.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { player.replaceCurrentItem(with: AVPlayerItem(url: url)) }
        .onChange(of: url) { _, new in player.replaceCurrentItem(with: AVPlayerItem(url: new)) }
    }
}

struct TrimTool: View {
    let tool: ToolID
    let types: [UTType]
    let audioOnly: Bool
    @State private var files: [URL] = []
    @State private var start = "0:00:00.000"
    @State private var end = ""
    @State private var precise = true
    @State private var error: String?
    @Environment(JobCenter.self) private var jobs
    @Environment(AppState.self) private var state
    @Environment(Dependencies.self) private var deps

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FileInput(files: $files, types: types, multiple: false)
            if let url = files.first {
                if audioOnly {
                    OptionsCard(title: "Keep") {
                        TextField("Start", text: $start)
                        TextField("End", text: $end, prompt: Text("end of file"))
                    }
                } else {
                    TrimControls(url: url, start: $start, end: $end)
                    Toggle("Frame-accurate cut (re-encodes; off is instant but cuts at keyframes)", isOn: $precise)
                }
            }
            ErrorText(message: error)
            RunBar(title: "Trim", enabled: !files.isEmpty && deps.ffmpeg != nil, action: run)
            LastJobStatus(tool: tool)
        }
        .onAppear { let p = state.takePendingFiles(for: tool); if let f = p.first { files = [f] } }
    }

    private func run() {
        guard let url = files.first, let s = Format.parseTime(start) else { error = "Check the start time."; return }
        let e = end.isEmpty ? nil : Format.parseTime(end)
        if !end.isEmpty, e == nil || e! <= s { error = "The end time must be after the start time."; return }
        error = nil
        let precise = self.precise || self.audioOnly, audioOnly = self.audioOnly
        jobs.run(tool, title: "\(tool.tool.name): \(url.lastPathComponent)") { job, out in
            let total = await FFmpeg.duration(of: url)
            let length = (e ?? total ?? s) - s
            var args = ["-ss", String(s), "-i", url.path]
            if let e { args += ["-t", String(e - s)] }
            if !precise {
                args += ["-c", "copy", "-avoid_negative_ts", "make_zero"]
            } else if audioOnly {
                let ext = url.pathExtension.lowercased()
                args += ext == "wav" || ext == "aiff" || ext == "flac" ? [] : ["-c:a", "aac", "-b:a", "192k"]
            } else {
                args += compatibleVideo + ["-c:a", "aac", "-b:a", "160k"]
            }
            let ext = audioOnly ? (["wav", "aiff", "flac", "mp3"].contains(url.pathExtension.lowercased()) ? url.pathExtension : "m4a")
                                : (precise ? "mp4" : url.pathExtension)
            try await FFmpeg.run(args + [out.file(for: url, suffix: "trimmed", ext: ext).path], duration: length, progress: job.reporter)
        }
    }
}

struct ResizeVideoTool: View {
    @State private var preset = 1080
    @State private var width = 1280
    @State private var height = 720
    var body: some View {
        let preset = self.preset, width = self.width, height = self.height
        BatchTool(tool: .resizeVideo, types: videoTypes, actionTitle: "Resize") {
            Picker("Size", selection: $preset) {
                Text("4K").tag(2160); Text("1080p").tag(1080); Text("720p").tag(720); Text("480p").tag(480); Text("Custom").tag(0)
            }
            .pickerStyle(.segmented)
            if preset == 0 {
                TextField("Width", value: $width, format: .number)
                TextField("Height", value: $height, format: .number)
                Text("The video is fitted inside this size with black bars if the shape differs.").font(.caption).foregroundStyle(.secondary)
            }
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            let filter = preset == 0
                ? "scale=\(width):\(height):force_original_aspect_ratio=decrease,pad=\(width):\(height):(ow-iw)/2:(oh-ih)/2,setsar=1"
                : "scale=-2:\(preset)"
            try await FFmpeg.run(["-i", url.path, "-vf", filter] + compatibleVideo + ["-c:a", "copy", out.file(for: url, suffix: "\(preset == 0 ? "\(width)x\(height)" : "\(preset)p")", ext: "mp4").path],
                                 duration: duration, progress: progress)
        }
    }
}

struct CropRotateVideoTool: View {
    @State private var rotation = 0
    @State private var flipH = false
    @State private var flipV = false
    @State private var crop = "none"
    var body: some View {
        let rotation = self.rotation, flipH = self.flipH, flipV = self.flipV, crop = self.crop
        BatchTool(tool: .cropRotateVideo, types: videoTypes, actionTitle: "Apply") {
            Picker("Rotate", selection: $rotation) { Text("None").tag(0); Text("90° right").tag(90); Text("180°").tag(180); Text("90° left").tag(270) }
                .pickerStyle(.segmented)
            Toggle("Flip horizontally", isOn: $flipH)
            Toggle("Flip vertically", isOn: $flipV)
            Picker("Crop to", selection: $crop) {
                Text("No crop").tag("none"); Text("16:9").tag("16:9"); Text("9:16 (vertical)").tag("9:16"); Text("1:1 (square)").tag("1:1"); Text("4:5").tag("4:5"); Text("4:3").tag("4:3")
            }
        } each: { url, out, progress in
            var filters: [String] = []
            switch rotation {
            case 90: filters.append("transpose=1")
            case 180: filters.append("transpose=1,transpose=1")
            case 270: filters.append("transpose=2")
            default: break
            }
            if flipH { filters.append("hflip") }
            if flipV { filters.append("vflip") }
            if crop != "none" {
                let parts = crop.split(separator: ":").compactMap { Double($0) }
                let r = parts[0] / parts[1]
                filters.append("crop='if(gt(iw/ih,\(r)),ih*\(r),iw)':'if(gt(iw/ih,\(r)),ih,iw/\(r))'")
                filters.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
            }
            guard !filters.isEmpty else { throw ToolError("Choose a rotation, flip or crop first.") }
            let duration = await FFmpeg.duration(of: url)
            try await FFmpeg.run(["-i", url.path, "-vf", filters.joined(separator: ","), "-metadata:s:v", "rotate=0"] + compatibleVideo + ["-c:a", "copy", out.file(for: url, ext: "mp4").path],
                                 duration: duration, progress: progress)
        }
    }
}

struct ChangeSpeedTool: View {
    @State private var speed = 2.0
    @State private var keepAudio = true
    private let presets = [0.25, 0.5, 0.75, 1.25, 1.5, 2, 4, 8]
    var body: some View {
        let speed = self.speed, keepAudio = self.keepAudio
        BatchTool(tool: .changeSpeed, types: videoTypes, actionTitle: "Change Speed") {
            Picker("Speed", selection: $speed) { ForEach(presets, id: \.self) { Text("\($0.formatted())×").tag($0) } }
                .pickerStyle(.segmented)
            Toggle("Keep audio (pitch stays natural)", isOn: $keepAudio)
        } each: { url, out, progress in
            let duration = await FFmpeg.duration(of: url)
            let hasAudio = await FFmpeg.hasAudio(url)
            var args = ["-i", url.path, "-filter:v", String(format: "setpts=PTS/%.4f", speed)]
            if keepAudio && hasAudio && speed <= 16 {
                args += ["-filter:a", FFmpeg.atempoChain(speed), "-c:a", "aac", "-b:a", "160k"]
            } else {
                args += ["-an"]
            }
            try await FFmpeg.run(args + compatibleVideo + [out.file(for: url, suffix: "\(speed.formatted())x", ext: "mp4").path],
                                 duration: duration.map { $0 / speed }, progress: progress)
        }
    }
}

struct MergeVideosTool: View {
    var body: some View {
        BatchTool(tool: .mergeVideos, types: videoTypes, reorderable: true, minimumFiles: 2, actionTitle: "Merge",
                  prompt: "Drop clips in the order you want",
                  note: "Clips are scaled to match the first one.", all: { files, out, progress in
            guard let size = await FFmpeg.videoSize(of: files[0]) else { throw ToolError("Couldn't read \(files[0].lastPathComponent).") }
            let w = Int(size.width) / 2 * 2, h = Int(size.height) / 2 * 2
            var total = 0.0
            var inputs: [String] = []
            var chains: [String] = []
            var concat = ""
            for (i, url) in files.enumerated() {
                total += await FFmpeg.duration(of: url) ?? 0
                inputs += ["-i", url.path]
                chains.append("[\(i):v]scale=\(w):\(h):force_original_aspect_ratio=decrease,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p[v\(i)]")
                if await FFmpeg.hasAudio(url) {
                    chains.append("[\(i):a]aformat=sample_rates=48000:channel_layouts=stereo[a\(i)]")
                } else {
                    let d = await FFmpeg.duration(of: url) ?? 1
                    chains.append("anullsrc=r=48000:cl=stereo,atrim=duration=\(d)[a\(i)]")
                }
                concat += "[v\(i)][a\(i)]"
            }
            let graph = chains.joined(separator: ";") + ";\(concat)concat=n=\(files.count):v=1:a=1[v][a]"
            try await FFmpeg.run(inputs + ["-filter_complex", graph, "-map", "[v]", "-map", "[a]"] + compatibleVideo + ["-c:a", "aac", "-b:a", "160k",
                                 out.file(named: "Merged video", ext: "mp4").path], duration: total, progress: progress)
        })
    }
}

struct MuteVideoTool: View {
    var body: some View {
        BatchTool(tool: .muteVideo, types: videoTypes, actionTitle: "Mute", each: { url, out, progress in
            try await FFmpeg.run(["-i", url.path, "-c:v", "copy", "-an", out.file(for: url, suffix: "muted").path])
            progress(1)
        })
    }
}

struct ReplaceAudioTool: View {
    @State private var video: [URL] = []
    @State private var audio: [URL] = []
    @State private var mix = false
    @State private var originalVolume = 0.3
    @State private var loop = false
    @Environment(JobCenter.self) private var jobs
    @Environment(Dependencies.self) private var deps

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Video").font(.headline)
            FileInput(files: $video, types: videoTypes, multiple: false, prompt: "Drop the video")
            Text("New audio").font(.headline)
            FileInput(files: $audio, types: [.audio, .movie], multiple: false, prompt: "Drop music or narration")
            OptionsCard {
                Picker("Mode", selection: $mix) { Text("Replace the original").tag(false); Text("Mix with the original").tag(true) }
                    .pickerStyle(.segmented)
                if mix { HStack { Text("Original volume"); Slider(value: $originalVolume, in: 0...1) } }
                Toggle("Loop the new audio if it's shorter", isOn: $loop)
            }
            RunBar(title: "Create Video", enabled: !video.isEmpty && !audio.isEmpty && deps.ffmpeg != nil, action: run)
            LastJobStatus(tool: .replaceAudio)
        }
    }

    private func run() {
        guard let v = video.first, let a = audio.first else { return }
        let mix = self.mix, vol = originalVolume, loop = self.loop
        jobs.run(.replaceAudio, title: "Replace Audio: \(v.lastPathComponent)") { job, out in
            let duration = await FFmpeg.duration(of: v)
            var args = ["-i", v.path]
            args += loop ? ["-stream_loop", "-1", "-i", a.path] : ["-i", a.path]
            if mix, await FFmpeg.hasAudio(v) {
                args += ["-filter_complex", String(format: "[0:a]volume=%.2f[a0];[a0][1:a]amix=inputs=2:duration=first:dropout_transition=2[a]", vol),
                         "-map", "0:v", "-map", "[a]"]
            } else {
                args += ["-map", "0:v", "-map", "1:a"]
            }
            args += ["-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-shortest", out.file(for: v, suffix: "new audio", ext: "mp4").path]
            try await FFmpeg.run(args, duration: duration, progress: job.reporter)
        }
    }
}

struct BurnSubtitlesTool: View {
    @State private var video: [URL] = []
    @State private var subs: [URL] = []
    @State private var auto = false
    @State private var locale = Locale.current
    @State private var fontSize = 22
    @State private var boxed = true
    @Environment(JobCenter.self) private var jobs
    @Environment(Dependencies.self) private var deps

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Video").font(.headline)
            FileInput(files: $video, types: videoTypes, multiple: false, prompt: "Drop the video")
            Picker("Subtitles from", selection: $auto) {
                Text("An SRT file").tag(false)
                Text("Automatic transcription").tag(true)
            }
            .pickerStyle(.segmented)
            if auto {
                Picker("Spoken language", selection: $locale) {
                    ForEach(SpeechEngine.locales, id: \.identifier) { Text(Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier).tag($0) }
                }
            } else {
                FileInput(files: $subs, types: [.srt, UTType(filenameExtension: "vtt") ?? .plainText, UTType(filenameExtension: "ass") ?? .plainText], multiple: false, prompt: "Drop an .srt file")
            }
            OptionsCard(title: "Style") {
                Stepper("Text size \(fontSize)", value: $fontSize, in: 12...48)
                Toggle("Dark box behind text", isOn: $boxed)
            }
            RunBar(title: "Burn In", enabled: !video.isEmpty && (auto || !subs.isEmpty) && deps.ffmpeg != nil, action: run)
            LastJobStatus(tool: .burnSubtitles)
        }
    }

    private func run() {
        guard let v = video.first else { return }
        let srtInput = subs.first, auto = self.auto, locale = self.locale, size = fontSize, boxed = self.boxed
        jobs.run(.burnSubtitles, title: "Burn In Subtitles: \(v.lastPathComponent)") { job, out in
            var srt = srtInput
            if auto {
                job.note("Transcribing…")
                let segments = try await SpeechEngine.transcribe(v, locale: locale, progress: job.reporter.step(0, of: 2))
                let file = out.file(for: v, ext: "srt")
                try SpeechEngine.srt(SpeechEngine.cues(segments)).write(to: file, atomically: true, encoding: .utf8)
                srt = file
            }
            guard let srt else { return }
            job.note("Rendering video…")
            let style = "FontName=Helvetica,FontSize=\(size),PrimaryColour=&H00FFFFFF,OutlineColour=&H80000000,BorderStyle=\(boxed ? 4 : 1),BackColour=&H90000000,Outline=\(boxed ? 0 : 2),Shadow=0,MarginV=24"
            let filter = "subtitles='\(FFmpeg.filterPath(srt.path))':force_style='\(style)'"
            let duration = await FFmpeg.duration(of: v)
            try await FFmpeg.run(["-i", v.path, "-vf", filter] + compatibleVideo + ["-c:a", "copy", out.file(for: v, suffix: "subtitled", ext: "mp4").path],
                                 duration: duration, progress: auto ? job.reporter.step(1, of: 2) : job.reporter)
        }
    }
}

struct VideoToGIFTool: View {
    @State private var fps = 15
    @State private var width = 640
    @State private var start = ""
    @State private var length = ""
    var body: some View {
        let fps = self.fps, width = self.width, start = self.start, length = self.length
        BatchTool(tool: .videoToGIF, types: videoTypes, actionTitle: "Make GIF") {
            Picker("Width", selection: $width) { Text("320").tag(320); Text("480").tag(480); Text("640").tag(640); Text("800").tag(800); Text("1080").tag(1080) }
                .pickerStyle(.segmented)
            Picker("Frame rate", selection: $fps) { Text("10 fps").tag(10); Text("15 fps").tag(15); Text("24 fps").tag(24) }
                .pickerStyle(.segmented)
            TextField("Start (optional)", text: $start, prompt: Text("0:05"))
            TextField("Length in seconds (optional)", text: $length, prompt: Text("6"))
        } each: { url, out, progress in
            var args: [String] = []
            if let s = Format.parseTime(start), !start.isEmpty { args += ["-ss", String(s)] }
            args += ["-i", url.path]
            var duration = await FFmpeg.duration(of: url)
            if let l = Double(length), !length.isEmpty { args += ["-t", String(l)]; duration = l }
            let filter = "fps=\(fps),scale=\(width):-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=4"
            try await FFmpeg.run(args + ["-filter_complex", filter, "-loop", "0", out.file(for: url, ext: "gif").path], duration: duration, progress: progress)
        }
    }
}

struct ExtractFramesTool: View {
    @State private var every = 1.0
    @State private var format: ImageOps.OutputFormat = .png
    var body: some View {
        let every = self.every, format = self.format
        BatchTool(tool: .extractFrames, types: videoTypes, actionTitle: "Extract Frames") {
            Picker("Grab a frame every", selection: $every) {
                Text("0.5 s").tag(0.5); Text("1 s").tag(1.0); Text("2 s").tag(2.0); Text("5 s").tag(5.0); Text("10 s").tag(10.0); Text("30 s").tag(30.0)
            }
            .pickerStyle(.segmented)
            Picker("Format", selection: $format) { ForEach([ImageOps.OutputFormat.png, .jpeg, .heic]) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
        } each: { url, out, progress in
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let folder = try out.folder(named: url.baseName + " frames")
            let times = stride(from: 0.0, to: max(duration, 0.01), by: every).map { $0 }
            for (i, t) in times.enumerated() {
                try Task.checkCancellation()
                let (image, _) = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let name = String(format: "%@ %@.%@", url.baseName, Format.duration(t).replacingOccurrences(of: ":", with: "."), format.ext)
                try ImageOps.write(image, to: folder.appendingPathComponent(name), type: format.type, quality: format.isLossy ? 0.9 : nil)
                progress(Double(i + 1) / Double(times.count))
            }
        }
    }
}

struct MediaInfoTool: View {
    @State private var files: [URL] = []
    @State private var rows: [(String, String)] = []
    @State private var raw = ""
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FileInput(files: $files, types: [.movie, .audio, .video], multiple: false, prompt: "Drop a video or audio file")
            if !rows.isEmpty {
                Card { InfoGrid(rows: rows) }
            }
            if !raw.isEmpty {
                DisclosureGroup("Full details (ffprobe)") { CopyableText(text: raw, minHeight: 200) }
            }
        }
        .onChange(of: files) { _, new in Task { await inspect(new.first) } }
        .onAppear { if let f = state.takePendingFiles(for: .mediaInfo).first { files = [f] } }
    }

    private func inspect(_ url: URL?) async {
        rows = []; raw = ""
        guard let url else { return }
        let asset = AVURLAsset(url: url)
        var r: [(String, String)] = [("File", url.lastPathComponent), ("Size", Format.bytes(url.fileSize))]
        if let d = try? await asset.load(.duration) { r.append(("Duration", Format.duration(d.seconds))) }
        if let v = try? await asset.loadTracks(withMediaType: .video).first {
            if let size = await FFmpeg.videoSize(of: url) { r.append(("Resolution", "\(Int(size.width)) × \(Int(size.height))")) }
            if let fps = try? await v.load(.nominalFrameRate) { r.append(("Frame rate", String(format: "%.2f fps", fps))) }
            if let rate = try? await v.load(.estimatedDataRate) { r.append(("Video bitrate", "\(Int(rate / 1000)) kbps")) }
            if let desc = try? await v.load(.formatDescriptions).first { r.append(("Video codec", fourCC(CMFormatDescriptionGetMediaSubType(desc)))) }
        }
        if let a = try? await asset.loadTracks(withMediaType: .audio).first {
            if let desc = try? await a.load(.formatDescriptions).first {
                r.append(("Audio codec", fourCC(CMFormatDescriptionGetMediaSubType(desc))))
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    r.append(("Sample rate", "\(Int(asbd.mSampleRate)) Hz"))
                    r.append(("Channels", "\(asbd.mChannelsPerFrame)"))
                }
            }
            if let rate = try? await a.load(.estimatedDataRate) { r.append(("Audio bitrate", "\(Int(rate / 1000)) kbps")) }
        }
        if let meta = try? await asset.load(.commonMetadata) {
            for item in meta {
                if let key = item.commonKey?.rawValue, let value = try? await item.load(.stringValue) { r.append((key.capitalized, value)) }
            }
        }
        rows = r
        if let probe = Dependencies.shared.ffprobe,
           let out = try? await ProcessRunner.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path]) {
            raw = out.stdout
        }
    }

    private func fourCC(_ code: FourCharCode) -> String {
        let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((code >> $0) & 0xFF))) }
        let s = String(chars).trimmingCharacters(in: .whitespaces)
        let names = ["avc1": "H.264", "hvc1": "HEVC", "hev1": "HEVC", "ap4h": "ProRes 4444", "apcn": "ProRes 422", "vp09": "VP9", "av01": "AV1",
                     "aac": "AAC", "mp4a": "AAC", ".mp3": "MP3", "lpcm": "PCM", "alac": "Apple Lossless", "opus": "Opus", "ac-3": "Dolby Digital"]
        return names[s].map { "\($0) (\(s))" } ?? s
    }
}
