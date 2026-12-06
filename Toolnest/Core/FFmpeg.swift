import Foundation
import AVFoundation

enum FFmpeg {
    /// Runs ffmpeg with progress reporting. `duration` (seconds) lets us turn out_time into a fraction.
    static func run(_ args: [String], duration: Double? = nil, progress: Reporter? = nil) async throws {
        let ffmpeg = try await Dependencies.shared.requireFFmpeg()
        let full = ["-hide_banner", "-nostdin", "-y", "-progress", "pipe:1", "-nostats"] + args
        let out = try await ProcessRunner.run(ffmpeg, full, onStdout: { line in
            guard let progress, let duration, duration > 0 else { return }
            if line.hasPrefix("out_time_us=") || line.hasPrefix("out_time_ms=") {
                let value = line.split(separator: "=").last.flatMap { Double($0) } ?? 0
                progress((value / 1_000_000 / duration).clamped(0, 1))
            }
        })
        guard out.succeeded else {
            let interesting = out.stderr.split(whereSeparator: \.isNewline)
                .filter { !$0.hasPrefix("  ") && !$0.contains("built with") && !$0.contains("configuration:") }
                .suffix(3).joined(separator: "\n")
            throw ToolError(interesting.isEmpty ? "FFmpeg failed." : interesting)
        }
    }

    /// Duration in seconds, using AVFoundation first and ffprobe as a fallback.
    static func duration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.isNumeric, d.seconds > 0 { return d.seconds }
        guard let probe = await Dependencies.shared.ffprobe,
              let out = try? await ProcessRunner.run(probe, ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", url.path]) else { return nil }
        return Double(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func videoSize(of url: URL) async -> CGSize? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let r = CGRect(origin: .zero, size: size).applying(transform)
        return CGSize(width: abs(r.width), height: abs(r.height))
    }

    static func hasAudio(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        if let tracks = try? await asset.loadTracks(withMediaType: .audio) { return !tracks.isEmpty }
        return true
    }

    /// Escapes a path for use inside an ffmpeg filter argument (e.g. subtitles=...).
    static func filterPath(_ path: String) -> String {
        var s = path.replacingOccurrences(of: "\\", with: "\\\\")
        s = s.replacingOccurrences(of: ":", with: "\\:")
        s = s.replacingOccurrences(of: "'", with: "\\'")
        s = s.replacingOccurrences(of: ",", with: "\\,")
        s = s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return s
    }

    /// Builds an atempo chain for any speed (atempo accepts 0.5…2.0 per stage).
    static func atempoChain(_ speed: Double) -> String {
        var remaining = speed
        var parts: [String] = []
        while remaining > 2.0 { parts.append("atempo=2.0"); remaining /= 2.0 }
        while remaining < 0.5 { parts.append("atempo=0.5"); remaining /= 0.5 }
        parts.append(String(format: "atempo=%.4f", remaining))
        return parts.joined(separator: ",")
    }
}
