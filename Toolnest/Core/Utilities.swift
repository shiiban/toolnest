import AppKit
import UniformTypeIdentifiers

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension URL {
    var baseName: String { deletingPathExtension().lastPathComponent }

    func conforms(to types: [UTType]) -> Bool {
        if types.isEmpty { return true }
        if hasDirectoryPath, types.contains(.folder) { return true }
        guard let t = (try? resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: pathExtension) else { return false }
        return types.contains { t.conforms(to: $0) }
    }

    var isDirectory: Bool {
        (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    var fileSize: Int64 {
        Int64((try? resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

extension UTType {
    static let srt = UTType(filenameExtension: "srt") ?? .plainText
    static let markdown = UTType(filenameExtension: "md") ?? .plainText
    static let webP = UTType("org.webmproject.webp") ?? UTType(filenameExtension: "webp") ?? .image
    static let docx = UTType(filenameExtension: "docx") ?? .data
    static let odt = UTType(filenameExtension: "odt") ?? .data
    static let documents: [UTType] = [.plainText, .rtf, .rtfd, .html, .pdf, .markdown, .docx, .odt]
}

enum FilePicker {
    @MainActor
    static func open(types: [UTType], multiple: Bool = true, directories: Bool = false, message: String? = nil) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories || types.contains(where: { $0 != .folder })
        if !types.isEmpty, !directories { panel.allowedContentTypes = types }
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor
    static func folder(message: String? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func save(name: String, type: UTType?) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        if let type { panel.allowedContentTypes = [type] }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum Clipboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

enum Format {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "1:02.5" → 62.5, "75" → 75, "1:00:00" → 3600
    static func parseTime(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for p in parts {
            guard let v = Double(p) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    static func timecode(_ seconds: Double) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%d:%02d:%02d.%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    static func srtTime(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}

enum PageRanges {
    /// Parses "1-3, 5, 8-" into zero-based page indices (sorted, unique). Pages are 1-based in the text.
    static func parse(_ text: String, pageCount: Int) throws -> [Int] {
        var result = Set<Int>()
        for raw in text.split(separator: ",") {
            let part = raw.trimmingCharacters(in: .whitespaces)
            if part.isEmpty { continue }
            if part.contains("-") {
                let bounds = part.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                let lo = bounds[0].isEmpty ? 1 : Int(bounds[0])
                let hi = bounds.count > 1 && !bounds[1].isEmpty ? Int(bounds[1]) : pageCount
                guard let lo, let hi, lo >= 1, hi >= lo else { throw ToolError("“\(part)” is not a valid page range.") }
                for p in lo...min(hi, pageCount) { result.insert(p - 1) }
            } else {
                guard let p = Int(part), p >= 1, p <= pageCount else { throw ToolError("Page “\(part)” doesn't exist (the PDF has \(pageCount) pages).") }
                result.insert(p - 1)
            }
        }
        guard !result.isEmpty else { throw ToolError("Enter the pages to use, for example 1-3, 5.") }
        return result.sorted()
    }

    /// Splits "1-3, 4-6" into groups (one output file per group).
    static func groups(_ text: String, pageCount: Int) throws -> [[Int]] {
        try text.split(separator: ",").map { try parse(String($0), pageCount: pageCount) }
    }
}

enum Temp {
    static func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Toolnest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func file(ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("toolnest-\(UUID().uuidString).\(ext)")
    }
}

enum AppSupport {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Toolnest", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}

/// Thread-safe box for values mutated from callbacks.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body(&value)
    }
    var current: Value { withLock { $0 } }
}
