import Foundation
import Observation
import AppKit

/// Finds and installs the command-line helpers some tools rely on (FFmpeg, yt-dlp) through Homebrew.
@MainActor @Observable
final class Dependencies {
    static let shared = Dependencies()

    nonisolated static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    private(set) var ffmpeg: URL?
    private(set) var ffprobe: URL?
    private(set) var ytdlp: URL?
    private(set) var brew: URL?
    var installing: Set<String> = []
    var lastInstallError: String?

    private init() { refresh() }

    func refresh() {
        let custom = SettingsStore.shared.customFFmpegPath
        if !custom.isEmpty, FileManager.default.isExecutableFile(atPath: custom) {
            ffmpeg = URL(fileURLWithPath: custom)
            let probe = URL(fileURLWithPath: custom).deletingLastPathComponent().appendingPathComponent("ffprobe")
            ffprobe = FileManager.default.isExecutableFile(atPath: probe.path) ? probe : Self.find("ffprobe")
        } else {
            ffmpeg = Self.find("ffmpeg")
            ffprobe = Self.find("ffprobe")
        }
        ytdlp = Self.find("yt-dlp")
        brew = Self.find("brew")
    }

    nonisolated static func find(_ name: String) -> URL? {
        for dir in searchPaths {
            let path = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    func isSatisfied(_ requirement: Requirement) -> Bool {
        switch requirement {
        case .ffmpeg: ffmpeg != nil
        case .ytdlp: ytdlp != nil
        case .appleIntelligence: AIAvailability.isAvailable
        case .internet: true
        }
    }

    func missing(for tool: Tool) -> [Requirement] {
        tool.requirements.filter { !isSatisfied($0) }.sorted { "\($0)" < "\($1)" }
    }

    /// Installs a Homebrew formula (ffmpeg, yt-dlp, sevenzip).
    func install(_ formula: String) async {
        guard let brew else {
            lastInstallError = "Homebrew isn't installed. Install it from brew.sh, then try again."
            return
        }
        installing.insert(formula)
        lastInstallError = nil
        defer { installing.remove(formula); refresh() }
        do {
            let out = try await ProcessRunner.run(brew, ["install", formula], environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"])
            if !out.succeeded { lastInstallError = out.errorSummary }
        } catch {
            lastInstallError = error.localizedDescription
        }
    }

    func chooseFFmpeg() {
        let panel = NSOpenPanel()
        panel.message = "Choose your ffmpeg binary"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        if panel.runModal() == .OK, let url = panel.url {
            SettingsStore.shared.customFFmpegPath = url.path
            refresh()
        }
    }

    nonisolated func requireFFmpeg() async throws -> URL {
        guard let url = await ffmpeg else { throw ToolError("FFmpeg isn't installed. Install it from the banner at the top of this tool.") }
        return url
    }
}
