import SwiftUI
import NaturalLanguage
import UniformTypeIdentifiers

/// On-device semantic file search using Apple's sentence embeddings.
@MainActor @Observable
final class SemanticIndex {
    static let shared = SemanticIndex()

    struct Entry: Codable {
        let path: String
        let modified: Date
        let snippet: String
        let vectors: [[Double]]
    }

    struct Hit: Identifiable {
        let id = UUID()
        let url: URL
        let score: Double
        let snippet: String
    }

    private(set) var folders: [String]
    private(set) var entries: [String: Entry] = [:]
    private(set) var indexing = false
    private(set) var progress = 0.0
    private(set) var status = ""

    private var storeURL: URL { AppSupport.directory.appendingPathComponent("search-index.json") }

    private init() {
        folders = UserDefaults.standard.stringArray(forKey: "searchFolders") ?? []
        if let data = try? Data(contentsOf: storeURL), let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        }
    }

    var isAvailable: Bool { NLEmbedding.sentenceEmbedding(for: .english) != nil }

    func addFolder(_ url: URL) {
        guard !folders.contains(url.path) else { return }
        folders.append(url.path)
        UserDefaults.standard.set(folders, forKey: "searchFolders")
        reindex()
    }

    func removeFolder(_ path: String) {
        folders.removeAll { $0 == path }
        UserDefaults.standard.set(folders, forKey: "searchFolders")
        entries = entries.filter { key, _ in folders.contains { key.hasPrefix($0) } }
        save()
    }

    func reindex() {
        guard !indexing else { return }
        indexing = true
        progress = 0
        let folders = folders
        let existing = entries
        Task.detached(priority: .utility) {
            let files = Self.collect(folders)
            var updated: [String: Entry] = [:]
            for (i, url) in files.enumerated() {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if let old = existing[url.path], old.modified == modified {
                    updated[url.path] = old
                } else if let entry = Self.makeEntry(url, modified: modified) {
                    updated[url.path] = entry
                }
                if i % 10 == 0 {
                    let p = Double(i) / Double(max(files.count, 1)), name = url.lastPathComponent
                    await MainActor.run { self.progress = p; self.status = name }
                }
            }
            let final = updated
            await MainActor.run {
                self.entries = final
                self.indexing = false
                self.progress = 1
                self.status = "\(final.count) files indexed"
                self.save()
            }
        }
    }

    func search(_ query: String, limit: Int = 30) -> [Hit] {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .english),
              let q = embedding.vector(for: query.lowercased()) else { return [] }
        let words = query.lowercased().split(separator: " ")
        return entries.values.compactMap { e -> Hit? in
            let best = e.vectors.map { Self.cosine(q, $0) }.max() ?? 0
            // Small boost for literal keyword matches in the name or text.
            let name = (e.path as NSString).lastPathComponent.lowercased()
            let literal = words.contains { name.contains($0) || e.snippet.lowercased().contains($0) } ? 0.08 : 0
            let score = best + literal
            return score > 0.25 ? Hit(url: URL(fileURLWithPath: e.path), score: score, snippet: e.snippet) : nil
        }
        .sorted { $0.score > $1.score }
        .prefix(limit).map { $0 }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: storeURL) }
    }

    // MARK: Background helpers

    nonisolated static let supported: [UTType] = [.plainText, .pdf, .rtf, .image, .markdown, .docx, .html]

    nonisolated static func collect(_ folders: [String]) -> [URL] {
        var result: [URL] = []
        for folder in folders {
            let e = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let url = e?.nextObject() as? URL {
                guard url.conforms(to: supported), url.fileSize < 80_000_000 else { continue }
                result.append(url)
                if result.count > 20_000 { return result }
            }
        }
        return result
    }

    nonisolated static func makeEntry(_ url: URL, modified: Date) -> Entry? {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .english) else { return nil }
        var text = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        if url.conforms(to: [.image]) {
            if let img = try? ImageOps.load(url).image {
                let thumb = (try? ImageOps.resize(img, to: CGSize(width: 1024, height: 1024 * Double(img.height) / Double(max(img.width, 1))))) ?? img
                text += ". " + ImageOps.classify(thumb).joined(separator: ", ")
                text += ". " + ((try? ImageOps.text(in: thumb)) ?? "").prefix(400)
            }
        } else if url.conforms(to: [.pdf]) {
            text += ". " + ((try? PDFOps.text(url, ocrFallback: false, maxPages: 5)) ?? "").prefix(4000)
        } else {
            text += ". " + ((try? DocumentText.read(url)) ?? "").prefix(4000)
        }
        let chunks = AI.chunk(text, size: 600).prefix(8)
        let vectors = chunks.compactMap { embedding.vector(for: $0.lowercased()) }
        guard !vectors.isEmpty else { return nil }
        let snippet = String(text.replacingOccurrences(of: "\n", with: " ").prefix(180))
        return Entry(path: url.path, modified: modified, snippet: snippet, vectors: vectors)
    }

    nonisolated static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
    }
}

struct SearchFilesTool: View {
    @State private var index = SemanticIndex.shared
    @State private var query = ""
    @State private var hits: [SemanticIndex.Hit] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Describe what you're looking for, like “receipt from the hotel in Lisbon” or “dog on a beach”", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit { hits = index.search(query) }
            if index.folders.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Choose folders to search").font(.headline)
                        Text("Toolnest reads documents and photos in these folders and builds a private index on your Mac. Nothing leaves your computer.")
                            .foregroundStyle(.secondary)
                        Button("Add Folder…") { if let u = FilePicker.folder() { index.addFolder(u) } }.buttonStyle(.borderedProminent)
                    }
                }
            }
            ForEach(hits) { hit in
                HStack(alignment: .top, spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: hit.url.path)).resizable().frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hit.url.lastPathComponent).font(.body.weight(.medium))
                        Text(hit.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        Text(hit.url.deletingLastPathComponent().path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Open") { NSWorkspace.shared.open(hit.url) }
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([hit.url]) }
                }
                .buttonStyle(.borderless)
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            }
            if !query.isEmpty && hits.isEmpty && !index.entries.isEmpty {
                Text("Press Return to search \(index.entries.count) indexed files.").foregroundStyle(.secondary)
            }
            if !index.folders.isEmpty {
                DisclosureGroup("Indexed folders (\(index.entries.count) files)") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(index.folders, id: \.self) { f in
                            HStack {
                                Image(systemName: "folder")
                                Text(f).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Remove") { index.removeFolder(f) }.buttonStyle(.borderless)
                            }
                        }
                        HStack {
                            Button("Add Folder…") { if let u = FilePicker.folder() { index.addFolder(u) } }
                            Button("Rebuild Index") { index.reindex() }.disabled(index.indexing)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            if index.indexing {
                ProgressView(value: index.progress) { Text("Indexing… \(index.status)").font(.caption) }
            }
            Text("Search Files uses Apple's English sentence model. Other languages work best with exact words.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
