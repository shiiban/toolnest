import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

// Developer tools: text in, text out, instant. The pure logic lives in `DevLogic` so it can be tested on its own.

enum DevLogic {
    // MARK: JSON

    static func formatJSON(_ text: String, minify: Bool, sortKeys: Bool) throws -> String {
        let data = Data(text.utf8)
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch let error as NSError {
            throw ToolError(jsonErrorMessage(error, text: text))
        }
        var options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        if !minify { options.insert(.prettyPrinted) }
        if sortKeys { options.insert(.sortedKeys) }
        let out = try JSONSerialization.data(withJSONObject: object, options: options)
        return String(decoding: out, as: UTF8.self)
    }

    /// "Invalid JSON at line 3, column 7: …" built from Foundation's error, which reports a character index.
    static func jsonErrorMessage(_ error: NSError, text: String) -> String {
        let detail = (error.userInfo[NSDebugDescriptionErrorKey] as? String) ?? error.localizedDescription
        // Foundation usually says "… around line 3, column 7." already.
        if detail.contains("line") { return "Invalid JSON: \(detail)" }
        if let index = error.userInfo["NSJSONSerializationErrorIndex"] as? Int {
            let (line, column) = lineColumn(in: text, utf8Offset: index)
            return "Invalid JSON at line \(line), column \(column): \(detail)"
        }
        return "Invalid JSON: \(detail)"
    }

    static func lineColumn(in text: String, utf8Offset: Int) -> (Int, Int) {
        var line = 1, column = 1, offset = 0
        for ch in text {
            if offset >= utf8Offset { break }
            offset += String(ch).utf8.count
            if ch.isNewline { line += 1; column = 1 } else { column += 1 }
        }
        return (line, column)
    }

    // MARK: Base64

    static func base64Encode(_ data: Data, urlSafe: Bool) -> String {
        var s = data.base64EncodedString()
        if urlSafe {
            s = s.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return s
    }

    /// Accepts standard or URL-safe Base64, with or without padding and line breaks.
    static func base64Decode(_ text: String) -> Data? {
        var s = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = s.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { s += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: s)
    }

    // MARK: Hashes

    enum HashKind: String, CaseIterable, Identifiable {
        case md5 = "MD5", sha1 = "SHA-1", sha256 = "SHA-256", sha512 = "SHA-512"
        var id: String { rawValue }
    }

    static func hashes(of data: Data) -> [HashKind: String] {
        [.md5: hex(Insecure.MD5.hash(data: data)), .sha1: hex(Insecure.SHA1.hash(data: data)),
         .sha256: hex(SHA256.hash(data: data)), .sha512: hex(SHA512.hash(data: data))]
    }

    /// Streams the file in 4 MB pieces so large files don't load into memory.
    static func hashes(ofFile url: URL) throws -> [HashKind: String] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256(), sha512 = SHA512()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            md5.update(data: chunk); sha1.update(data: chunk); sha256.update(data: chunk); sha512.update(data: chunk)
        }
        return [.md5: hex(md5.finalize()), .sha1: hex(sha1.finalize()), .sha256: hex(sha256.finalize()), .sha512: hex(sha512.finalize())]
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: UUID

    static func uuids(count: Int, uppercase: Bool, hyphens: Bool) -> [String] {
        (0..<max(1, min(count, 100))).map { _ in
            var s = UUID().uuidString
            if !hyphens { s = s.replacingOccurrences(of: "-", with: "") }
            return uppercase ? s : s.lowercased()
        }
    }

    // MARK: JWT

    struct JWT {
        var header: String
        var payload: String
        var claims: [String: Any]
        var hasSignature: Bool
    }

    static func decodeJWT(_ token: String) throws -> JWT {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "Bearer ", with: "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { throw ToolError("A JWT has three parts separated by dots: header.payload.signature.") }
        func json(_ part: Substring, _ name: String) throws -> (String, Any) {
            guard let data = base64Decode(String(part)) else { throw ToolError("The \(name) isn't valid Base64URL.") }
            guard let object = try? JSONSerialization.jsonObject(with: data) else { throw ToolError("The \(name) isn't valid JSON.") }
            let pretty = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return (String(decoding: pretty, as: UTF8.self), object)
        }
        let header = try json(parts[0], "header")
        let payload = try json(parts[1], "payload")
        return JWT(header: header.0, payload: payload.0, claims: payload.1 as? [String: Any] ?? [:],
                   hasSignature: parts.count > 2 && !parts[2].isEmpty)
    }

    // MARK: Timestamps

    /// Reads Unix seconds, Unix milliseconds or an ISO 8601 date.
    static func parseDate(_ text: String) -> Date? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let n = Double(s) {
            return Date(timeIntervalSince1970: abs(n) >= 100_000_000_000 ? n / 1000 : n)
        }
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime],
                                                       [.withFullDate, .withTime, .withColonSeparatorInTime], [.withFullDate]] {
            iso.formatOptions = options
            if let d = iso.date(from: s) { return d }
        }
        return nil
    }

    // MARK: Diff

    enum DiffKind { case same, added, removed }
    struct DiffLine: Identifiable { let id: Int; let kind: DiffKind; let text: String }

    static func diff(_ old: String, _ new: String, ignoreWhitespace: Bool) -> [DiffLine] {
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        func norm(_ s: String) -> String {
            ignoreWhitespace ? s.split(whereSeparator: \.isWhitespace).joined(separator: " ") : s
        }
        let difference = b.map(norm).difference(from: a.map(norm))
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var lines: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                lines.append(DiffLine(id: lines.count, kind: .removed, text: a[i])); i += 1
            } else if j < b.count, inserted.contains(j) {
                lines.append(DiffLine(id: lines.count, kind: .added, text: b[j])); j += 1
            } else if i < a.count, j < b.count {
                lines.append(DiffLine(id: lines.count, kind: .same, text: b[j])); i += 1; j += 1
            } else if i < a.count {
                lines.append(DiffLine(id: lines.count, kind: .removed, text: a[i])); i += 1
            } else {
                lines.append(DiffLine(id: lines.count, kind: .added, text: b[j])); j += 1
            }
        }
        return lines
    }

    // MARK: Regex

    struct RegexMatch: Identifiable {
        let id: Int
        let range: NSRange
        let text: String
        let groups: [String?]
    }

    static func regex(_ pattern: String, caseInsensitive: Bool, multiline: Bool, dotAll: Bool) throws -> NSRegularExpression {
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        if multiline { options.insert(.anchorsMatchLines) }
        if dotAll { options.insert(.dotMatchesLineSeparators) }
        do { return try NSRegularExpression(pattern: pattern, options: options) }
        catch { throw ToolError("That pattern isn't a valid regular expression.") }
    }

    static func matches(_ regex: NSRegularExpression, in text: String, limit: Int = 500) -> [RegexMatch] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).prefix(limit).enumerated().map { n, m in
            let groups: [String?] = (0..<m.numberOfRanges).dropFirst().map { g in
                let r = m.range(at: g)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            return RegexMatch(id: n, range: m.range, text: ns.substring(with: m.range), groups: groups)
        }
    }
}

// MARK: - Shared bits

private struct DevSegmented<T: Hashable>: View {
    let options: [(String, T)]
    @Binding var selection: T
    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.0) { Text($0.0).tag($0.1) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

private struct Monospaced: ViewModifier {
    func body(content: Content) -> some View { content.font(.system(.body, design: .monospaced)) }
}

// MARK: - JSON Formatter

struct JSONFormatterTool: View {
    @State private var input = ""
    @State private var minify = false
    @State private var sortKeys = false

    var body: some View {
        let result = Result { try DevLogic.formatJSON(input, minify: minify, sortKeys: sortKeys) }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DevSegmented(options: [("Pretty", false), ("Minify", true)], selection: $minify)
                Toggle("Sort keys", isOn: $sortKeys)
                Spacer()
                Button("Paste") { input = NSPasteboard.general.string(forType: .string) ?? input }
                Button("Clear") { input = "" }.disabled(input.isEmpty)
            }
            TextInputArea(text: $input, placeholder: "Paste JSON", minHeight: 180).modifier(Monospaced())
            if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch result {
                case .success(let text):
                    Label("Valid JSON", systemImage: "checkmark.circle").foregroundStyle(.green)
                    CopyableText(text: text, minHeight: 200).modifier(Monospaced())
                case .failure(let error):
                    ErrorText(message: error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Base64

struct Base64Tool: View {
    @State private var decode = false
    @State private var urlSafe = false
    @State private var input = ""
    @State private var fileOutput: String?
    @State private var message: String?

    var body: some View {
        let output: Result<String, ToolError> = {
            if decode {
                guard let data = DevLogic.base64Decode(input) else { return .failure(ToolError("That isn't valid Base64.")) }
                if let text = String(data: data, encoding: .utf8) { return .success(text) }
                return .failure(ToolError("Decoded \(Format.bytes(Int64(data.count))) of binary data. Use Save Decoded File…"))
            }
            return .success(DevLogic.base64Encode(Data(input.utf8), urlSafe: urlSafe))
        }()
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DevSegmented(options: [("Encode", false), ("Decode", true)], selection: $decode)
                if !decode { Toggle("URL-safe", isOn: $urlSafe) }
                Spacer()
                Button("Encode a File…") { encodeFile() }
                Button("Save Decoded File…") { saveDecoded() }
                    .disabled(!decode || DevLogic.base64Decode(input) == nil)
            }
            TextInputArea(text: $input, placeholder: decode ? "Paste Base64" : "Type or paste text", minHeight: 140).modifier(Monospaced())
            if let fileOutput {
                Text("File as Base64").font(.headline)
                CopyableText(text: fileOutput, minHeight: 120).modifier(Monospaced())
            } else if !input.isEmpty {
                switch output {
                case .success(let text): CopyableText(text: text, minHeight: 120).modifier(Monospaced())
                case .failure(let error): ErrorText(message: error.message)
                }
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        .onChange(of: input) { _, _ in fileOutput = nil; message = nil }
        .onChange(of: decode) { _, _ in fileOutput = nil; message = nil }
    }

    private func encodeFile() {
        guard let url = FilePicker.open(types: [], multiple: false).first else { return }
        guard url.fileSize <= 50 * 1024 * 1024, let data = try? Data(contentsOf: url) else {
            message = "Choose a file of 50 MB or less."; return
        }
        fileOutput = DevLogic.base64Encode(data, urlSafe: urlSafe)
        message = "\(url.lastPathComponent) · \(Format.bytes(Int64(data.count))) → \(fileOutput!.count) characters"
    }

    private func saveDecoded() {
        guard let data = DevLogic.base64Decode(input), let url = FilePicker.save(name: "decoded", type: nil) else { return }
        do {
            try data.write(to: url)
            message = "Saved \(Format.bytes(Int64(data.count))) to \(url.lastPathComponent)."
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Hash Generator

struct HashGeneratorTool: View {
    @State private var text = ""
    @State private var file: URL?
    @State private var fileHashes: [DevLogic.HashKind: String] = [:]
    @State private var hashing = false
    @State private var expected = ""
    @State private var error: String?

    var body: some View {
        let hashes = file == nil ? DevLogic.hashes(of: Data(text.utf8)) : fileHashes
        let want = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        VStack(alignment: .leading, spacing: 14) {
            if let file {
                Panel {
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22)
                        Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(Format.bytes(file.fileSize)).foregroundStyle(.secondary)
                        Spacer()
                        if hashing { ProgressView().controlSize(.small) }
                        Button("Use Text Instead") { self.file = nil; fileHashes = [:] }
                    }
                }
            } else {
                TextInputArea(text: $text, placeholder: "Type or paste text, or drop a file below", minHeight: 110)
                DropZone(types: [.item], multiple: false, prompt: "Drop a file to hash it", minHeight: 110) { urls in
                    if let url = urls.first { hashFile(url) }
                }
            }
            Panel {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    ForEach(DevLogic.HashKind.allCases) { kind in
                        let value = hashes[kind] ?? ""
                        GridRow {
                            Text(kind.rawValue).foregroundStyle(.secondary)
                            Text(value.isEmpty ? "—" : value).font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled).lineLimit(2)
                                .foregroundStyle(!want.isEmpty && value == want ? Color.green : .primary)
                            Button { Clipboard.copy(value) } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless).disabled(value.isEmpty).help("Copy")
                        }
                    }
                }
            }
            HStack {
                TextField("Expected hash (optional)", text: $expected).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                if !want.isEmpty, !hashes.isEmpty {
                    if let match = hashes.first(where: { $0.value == want }) {
                        Label("Matches \(match.key.rawValue)", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Label("No match", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
            }
            ErrorText(message: error)
        }
    }

    private func hashFile(_ url: URL) {
        file = url; fileHashes = [:]; hashing = true; error = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try DevLogic.hashes(ofFile: url) }
            await MainActor.run {
                guard self.file == url else { return }
                hashing = false
                switch result {
                case .success(let h): fileHashes = h
                case .failure(let e): error = e.localizedDescription
                }
            }
        }
    }
}

// MARK: - UUID Generator

struct UUIDGeneratorTool: View {
    @State private var count = 5
    @State private var uppercase = false
    @State private var hyphens = true
    @State private var output: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Stepper("How many: \(count)", value: $count, in: 1...100)
                Toggle("Uppercase", isOn: $uppercase)
                Toggle("Hyphens", isOn: $hyphens)
                Spacer()
                Button("Generate") { generate() }.buttonStyle(.borderedProminent).tint(Theme.brand)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            CopyableText(text: output.joined(separator: "\n"), minHeight: 200).modifier(Monospaced())
            Text("Version 4 (random) UUIDs.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: generate)
        .onChange(of: count) { _, _ in generate() }
        .onChange(of: uppercase) { _, _ in generate() }
        .onChange(of: hyphens) { _, _ in generate() }
    }

    private func generate() { output = DevLogic.uuids(count: count, uppercase: uppercase, hyphens: hyphens) }
}

// MARK: - JWT Decoder

struct JWTDecoderTool: View {
    @State private var token = ""

    var body: some View {
        let result = Result { try DevLogic.decodeJWT(token) }
        VStack(alignment: .leading, spacing: 14) {
            TextInputArea(text: $token, placeholder: "Paste a JWT (eyJhbGciOi…)", minHeight: 100).modifier(Monospaced())
            Label("Decoding only: the signature is not verified, so don't trust these claims for security decisions.",
                  systemImage: "exclamationmark.shield").font(.caption).foregroundStyle(.secondary)
            if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch result {
                case .success(let jwt):
                    let times = timeRows(jwt.claims)
                    if !times.isEmpty { Panel { InfoGrid(rows: times) } }
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading) { Text("Header").font(.headline); CopyableText(text: jwt.header, minHeight: 120).modifier(Monospaced()) }
                        VStack(alignment: .leading) { Text("Payload").font(.headline); CopyableText(text: jwt.payload, minHeight: 120).modifier(Monospaced()) }
                    }
                    if !jwt.hasSignature { Text("This token has no signature part.").font(.caption).foregroundStyle(.orange) }
                case .failure(let error):
                    ErrorText(message: error.localizedDescription)
                }
            }
        }
    }

    private func timeRows(_ claims: [String: Any]) -> [(String, String)] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium; formatter.timeStyle = .medium
        var rows: [(String, String)] = []
        for (key, label) in [("iat", "Issued"), ("nbf", "Valid from"), ("exp", "Expires")] {
            guard let n = (claims[key] as? NSNumber)?.doubleValue else { continue }
            let date = Date(timeIntervalSince1970: n)
            var text = "\(formatter.string(from: date))  (\(date.formatted(.relative(presentation: .named))))"
            if key == "exp" { text += date < Date() ? "  · expired" : "  · not expired" }
            if key == "nbf", date > Date() { text += "  · not valid yet" }
            rows.append((label, text))
        }
        return rows
    }
}

// MARK: - Timestamp Converter

struct TimestampConverterTool: View {
    @State private var input = String(Int(Date().timeIntervalSince1970))
    @State private var zoneID = TimeZone.current.identifier

    var body: some View {
        let date = DevLogic.parseDate(input)
        let zone = TimeZone(identifier: zoneID) ?? .current
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Unix time (seconds or ms) or ISO 8601 date", text: $input)
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                Button("Now") { input = String(Int(Date().timeIntervalSince1970)) }
            }
            Picker("Time zone", selection: $zoneID) {
                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
            }
            .frame(maxWidth: 360)
            if let date {
                Panel {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        ForEach(rows(date, zone: zone), id: \.0) { row in
                            GridRow {
                                Text(row.0).foregroundStyle(.secondary)
                                Text(row.1).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                Button { Clipboard.copy(row.1) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy")
                            }
                        }
                    }
                }
            } else if !input.trimmingCharacters(in: .whitespaces).isEmpty {
                ErrorText(message: "Enter Unix seconds (1733450000), milliseconds (1733450000000) or an ISO 8601 date (2026-12-06T12:00:00Z).")
            }
        }
    }

    private func rows(_ date: Date, zone: TimeZone) -> [(String, String)] {
        let utc = ISO8601DateFormatter()
        utc.formatOptions = [.withInternetDateTime]
        let local = ISO8601DateFormatter()
        local.formatOptions = [.withInternetDateTime]
        local.timeZone = zone
        let readable = DateFormatter()
        readable.dateStyle = .full; readable.timeStyle = .long; readable.timeZone = zone
        return [
            ("Unix seconds", String(Int(date.timeIntervalSince1970.rounded(.down)))),
            ("Unix milliseconds", String(Int64((date.timeIntervalSince1970 * 1000).rounded()))),
            ("ISO 8601 (UTC)", utc.string(from: date)),
            ("ISO 8601 (\(zone.abbreviation(for: date) ?? zone.identifier))", local.string(from: date)),
            ("Readable", readable.string(from: date)),
            ("Relative", date.formatted(.relative(presentation: .named))),
        ]
    }
}

// MARK: - Diff Checker

struct DiffCheckerTool: View {
    @State private var left = ""
    @State private var right = ""
    @State private var ignoreWhitespace = false

    var body: some View {
        let lines = DevLogic.diff(left, right, ignoreWhitespace: ignoreWhitespace)
        let added = lines.filter { $0.kind == .added }.count, removed = lines.filter { $0.kind == .removed }.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading) { Text("Original").font(.headline); TextInputArea(text: $left, placeholder: "Paste the original text", minHeight: 160).modifier(Monospaced()) }
                VStack(alignment: .leading) { Text("Changed").font(.headline); TextInputArea(text: $right, placeholder: "Paste the changed text", minHeight: 160).modifier(Monospaced()) }
            }
            HStack {
                Toggle("Ignore whitespace", isOn: $ignoreWhitespace)
                Spacer()
                if !left.isEmpty || !right.isEmpty {
                    Text(added == 0 && removed == 0 ? "No differences" : "+\(added)  −\(removed) lines")
                        .foregroundStyle(.secondary)
                }
            }
            if !left.isEmpty || !right.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            HStack(spacing: 8) {
                                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").frame(width: 12)
                                Text(line.text.isEmpty ? " " : line.text).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(.callout, design: .monospaced))
                            .padding(.horizontal, 8).padding(.vertical, 1)
                            .background(line.kind == .added ? Color.green.opacity(0.18) : line.kind == .removed ? Color.red.opacity(0.18) : .clear)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 6)
                }
                .frame(minHeight: 160, maxHeight: 420)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.panelStroke))
            }
        }
    }
}

// MARK: - Regex Tester

struct RegexTesterTool: View {
    @State private var pattern = ""
    @State private var sample = ""
    @State private var caseInsensitive = false
    @State private var multiline = false
    @State private var dotAll = false
    @State private var template = ""

    var body: some View {
        let compiled = pattern.isEmpty ? nil : Result { try DevLogic.regex(pattern, caseInsensitive: caseInsensitive, multiline: multiline, dotAll: dotAll) }
        let regex = try? compiled?.get()
        let matches = regex.map { DevLogic.matches($0, in: sample) } ?? []
        VStack(alignment: .leading, spacing: 14) {
            TextField("Pattern, e.g. (\\w+)@(\\w+)\\.com", text: $pattern)
                .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
            HStack(spacing: 16) {
                Toggle("Ignore case", isOn: $caseInsensitive)
                Toggle("^ $ match lines", isOn: $multiline)
                Toggle(". matches newline", isOn: $dotAll)
                Spacer()
                if regex != nil { Text("\(matches.count) match\(matches.count == 1 ? "" : "es")").foregroundStyle(.secondary) }
            }
            if case .failure(let error) = compiled { ErrorText(message: error.localizedDescription) }
            TextInputArea(text: $sample, placeholder: "Sample text to test against", minHeight: 120).modifier(Monospaced())
            if regex != nil, !sample.isEmpty {
                Text(highlighted(matches))
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                if !matches.isEmpty {
                    Panel {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(matches.prefix(100)) { m in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(m.id + 1)").foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                                    Text(m.text).font(.system(.callout, design: .monospaced)).lineLimit(1)
                                    ForEach(Array(m.groups.enumerated()), id: \.offset) { g, value in
                                        Text("$\(g + 1) \(value ?? "–")").font(.system(.caption, design: .monospaced))
                                            .padding(.horizontal, 5).background(Theme.rowHighlight, in: RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                            }
                        }
                    }
                }
                TextField("Replace with (optional), e.g. $2: $1", text: $template)
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                if let regex, !template.isEmpty {
                    CopyableText(text: regex.stringByReplacingMatches(in: sample, range: NSRange(location: 0, length: (sample as NSString).length), withTemplate: template),
                                 minHeight: 80).modifier(Monospaced())
                }
            }
        }
    }

    private func highlighted(_ matches: [DevLogic.RegexMatch]) -> AttributedString {
        var result = AttributedString(sample)
        for m in matches {
            guard let range = Range(m.range, in: sample),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].backgroundColor = Theme.brand.opacity(0.35)
        }
        return result
    }
}
