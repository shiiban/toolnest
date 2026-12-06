import AppKit

/// "Update Toolnest…": runs scripts/update-toolnest.sh from the local GitHub checkout.
/// The script pulls, builds, quits this app, installs the new copy to Applications and reopens it.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    static let scriptURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Developer/Toolnest/scripts/update-toolnest.sh")
    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/ToolnestBuild/update.log")

    private(set) var isUpdating = false
    var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: Self.scriptURL.path) }

    func run() {
        guard isAvailable, !isUpdating else { return }
        isUpdating = true
        try? FileManager.default.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: Self.logURL.path, contents: nil)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [Self.scriptURL.path]
        var env = ProcessInfo.processInfo.environment
        env["TOOLNEST_FROM_APP"] = "1"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        // Output goes to a file, not a pipe: the script outlives this app when it reinstalls it.
        if let log = try? FileHandle(forWritingTo: Self.logURL) {
            process.standardOutput = log
            process.standardError = log
        }
        process.terminationHandler = { p in
            let status = p.terminationStatus
            Task { @MainActor in Updater.shared.finished(status: status) }
        }
        do {
            try process.run()
        } catch {
            isUpdating = false
            alert(title: "Couldn't start the update", text: error.localizedDescription)
        }
    }

    /// Only reached if the script ends while this copy is still running, which means it failed
    /// (on success the script quits this app first).
    private func finished(status: Int32) {
        isUpdating = false
        let output = (try? String(contentsOf: Self.logURL, encoding: .utf8)) ?? ""
        let tail = output.split(separator: "\n").suffix(12).joined(separator: "\n")
        if status == 0 {
            alert(title: "Toolnest is up to date", text: tail)
        } else {
            alert(title: "Update failed", text: tail.isEmpty ? "No output. See \(Self.logURL.path)." : tail)
        }
    }

    private func alert(title: String, text: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
