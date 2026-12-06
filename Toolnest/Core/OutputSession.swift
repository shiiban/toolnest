import Foundation

/// Collects a tool's results in a private staging folder, then moves them into a dated folder
/// in the output location only after the whole batch succeeds. Originals are never touched.
final class OutputSession: @unchecked Sendable {
    let toolName: String
    let staging: URL
    private let lock = NSLock()
    private var used = Set<String>()

    init(tool: ToolID) throws {
        toolName = tool.tool.name
        staging = try Temp.directory()
    }

    /// A unique file URL in the staging folder, named after the input.
    func file(for input: URL, suffix: String? = nil, ext: String? = nil) -> URL {
        let name = input.baseName + (suffix.map { " \($0)" } ?? "")
        return file(named: name, ext: ext ?? input.pathExtension)
    }

    func file(named name: String, ext: String) -> URL {
        lock.lock(); defer { lock.unlock() }
        var candidate = ext.isEmpty ? name : "\(name).\(ext)"
        var n = 2
        while used.contains(candidate.lowercased()) {
            candidate = ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)"
            n += 1
        }
        used.insert(candidate.lowercased())
        return staging.appendingPathComponent(candidate)
    }

    /// A subfolder inside staging (e.g. for frames of one video).
    func folder(named name: String) throws -> URL {
        let url = file(named: name, ext: "")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Moves everything into "<output>/Toolnest/<date> <tool>/" and returns that folder.
    @discardableResult
    func finish() throws -> URL {
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        guard !items.isEmpty else {
            try? fm.removeItem(at: staging)
            throw ToolError("Nothing was produced.")
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let root = SettingsStore.shared.outputRoot
        var dest = root.appendingPathComponent("\(formatter.string(from: Date())) \(toolName)", isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = root.appendingPathComponent("\(formatter.string(from: Date())) \(toolName) \(n)", isDirectory: true)
            n += 1
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: dest)
        return items.count == 1 ? dest.appendingPathComponent(items[0].lastPathComponent) : dest
    }

    func discard() {
        try? FileManager.default.removeItem(at: staging)
    }
}

extension JobCenter {
    /// Convenience: runs `work` with a fresh OutputSession and finishes or discards it.
    @discardableResult
    func run(_ tool: ToolID, title: String? = nil, work: @escaping @Sendable (Job, OutputSession) async throws -> Void) -> Job {
        start(tool, title: title) { job in
            let out = try OutputSession(tool: tool)
            do {
                try await work(job, out)
                return try out.finish()
            } catch {
                out.discard()
                throw error
            }
        }
    }
}
