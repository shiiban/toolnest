import SwiftUI
import AppKit
import PDFKit
import NaturalLanguage
import UniformTypeIdentifiers

// MARK: - Scan Document (Continuity Camera)

@MainActor @Observable
final class ScanModel {
    var document = PDFDocument()
    var pageCount = 0
    var version = 0

    func add(pdf data: Data) {
        guard let incoming = PDFDocument(data: data) else { return }
        for i in 0..<incoming.pageCount {
            if let page = incoming.page(at: i) { document.insert(page, at: document.pageCount) }
        }
        changed()
    }

    func add(image: NSImage) {
        guard let page = PDFPage(image: image) else { return }
        document.insert(page, at: document.pageCount)
        changed()
    }

    func remove(at index: Int) {
        guard index < document.pageCount else { return }
        document.removePage(at: index)
        changed()
    }

    func clear() { document = PDFDocument(); changed() }

    private func changed() { pageCount = document.pageCount; version += 1 }
}

/// An invisible view that takes part in the Services/Continuity Camera chain and receives what the iPhone sends.
final class ContinuityCameraView: NSView, NSServicesMenuRequestor {
    var onReceive: ((NSPasteboard) -> Void)?
    override var acceptsFirstResponder: Bool { true }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if let returnType, NSImage.imageTypes.contains(returnType.rawValue) || returnType == .pdf, sendType == nil {
            return self
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func readSelection(from pboard: NSPasteboard) -> Bool {
        onReceive?(pboard)
        return true
    }

    /// Shows the system's "Import from iPhone or iPad" menu (Take Photo, Scan Documents) under the button.
    func showImportMenu(from sender: NSView) {
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        let item = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        menu.addItem(item)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }
}

private struct ContinuityCameraButton: NSViewRepresentable {
    let onReceive: (NSPasteboard) -> Void

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let catcher = ContinuityCameraView()
        catcher.onReceive = onReceive
        let button = NSButton(title: "Scan with iPhone or iPad…", target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        button.bezelStyle = .push
        button.controlSize = .large
        button.image = NSImage(systemSymbolName: "iphone.rear.camera", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        context.coordinator.catcher = catcher
        for v in [catcher, button] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            button.topAnchor.constraint(equalTo: container.topAnchor),
            button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            catcher.widthAnchor.constraint(equalToConstant: 1), catcher.heightAnchor.constraint(equalToConstant: 1),
            catcher.leadingAnchor.constraint(equalTo: container.leadingAnchor), catcher.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        return container
    }

    func updateNSView(_ view: NSView, context: Context) { context.coordinator.catcher?.onReceive = onReceive }
    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject {
        weak var catcher: ContinuityCameraView?
        @objc func tap(_ sender: NSButton) { catcher?.showImportMenu(from: sender) }
    }
}

struct ScanDocumentTool: View {
    @State private var model = ScanModel()
    @State private var searchable = true
    @State private var name = "Scan"
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel {
                HStack(spacing: 14) {
                    ContinuityCameraButton { pb in receive(pb) }.fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Choose Scan Documents, then photograph each page with your iPhone or iPad.")
                        Text("Needs the iPhone or iPad nearby, signed in to the same Apple Account, with Wi-Fi and Bluetooth on.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if model.pageCount == 0 {
                DropZone(types: [.pdf, .image], prompt: "Or drop scans and photos here", minHeight: 160) { urls in
                    for url in urls {
                        if url.conforms(to: [.pdf]), let data = try? Data(contentsOf: url) { model.add(pdf: data) }
                        else if let image = NSImage(contentsOf: url) { model.add(image: image) }
                    }
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(0..<model.pageCount, id: \.self) { i in
                            VStack(spacing: 4) {
                                if let page = model.document.page(at: i) {
                                    Image(nsImage: page.thumbnail(of: NSSize(width: 150, height: 200), for: .mediaBox))
                                        .resizable().scaledToFit().frame(height: 180)
                                        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                                }
                                HStack {
                                    Text("Page \(i + 1)").font(.caption).foregroundStyle(.secondary)
                                    Button { model.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove page")
                                }
                            }
                        }
                    }
                    .padding(8)
                    .id(model.version)
                }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                OptionsCard(title: "Save") {
                    TextField("File name", text: $name)
                    Toggle("Make the text searchable and selectable (OCR)", isOn: $searchable)
                }
                HStack {
                    Button("Start Over") { model.clear() }
                    Spacer()
                    Button("Save PDF (\(model.pageCount) page\(model.pageCount == 1 ? "" : "s"))") { save() }
                        .buttonStyle(.borderedProminent).tint(Theme.brand).controlSize(.large)
                }
            }
            LastJobStatus(tool: .scanDocument)
        }
    }

    private func receive(_ pb: NSPasteboard) {
        if let data = pb.data(forType: .pdf) {
            model.add(pdf: data)
        } else if let images = pb.readObjects(forClasses: [NSImage.self]) as? [NSImage] {
            images.forEach(model.add(image:))
        }
    }

    private func save() {
        guard let data = model.document.dataRepresentation() else { return }
        let ocr = searchable
        let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Scan" : name
        jobs.run(.scanDocument, title: "Scan Document: \(base)") { job, out in
            let dest = out.file(named: base, ext: "pdf")
            if ocr {
                job.note("Recognizing text…")
                guard let doc = PDFDocument(data: data) else { throw ToolError("Couldn't read the scanned pages.") }
                try PDFOps.write(doc, to: dest, options: [.saveTextFromOCROption: true])
            } else {
                try data.write(to: dest)
            }
        }
    }
}

// MARK: - Fill & Flatten Forms

private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .clear
        v.document = document
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) { if v.document !== document { v.document = document } }
}

enum PDFFlatten {
    /// Redraws every page, annotations and filled-in fields included, into a new PDF with no live form fields.
    @MainActor
    static func flatten(_ doc: PDFDocument) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { throw ToolError("Couldn't create the PDF.") }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ToolError("Couldn't create the PDF.") }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let rotated = abs(page.rotation) % 180 == 90
            var pageBox = CGRect(x: 0, y: 0, width: rotated ? bounds.height : bounds.width, height: rotated ? bounds.width : bounds.height)
            let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            page.draw(with: .mediaBox, to: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    static func fieldCount(_ doc: PDFDocument) -> Int {
        (0..<doc.pageCount).reduce(0) { sum, i in
            sum + (doc.page(at: i)?.annotations.filter { $0.type == "Widget" }.count ?? 0)
        }
    }
}

struct FillFormsTool: View {
    @State private var file: URL?
    @State private var document: PDFDocument?
    @State private var fields = 0
    @State private var error: String?
    @Environment(JobCenter.self) private var jobs
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let document, let file {
                HStack {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(fields > 0 ? "· \(fields) fields" : "· no form fields found").foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose Another…") { choose() }
                }
                PDFKitView(document: document)
                    .frame(minHeight: 460)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                HStack {
                    Text("Click a field to type in it. Flattening turns fields into plain page content so they can't be changed.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save Filled Copy") { save(flatten: false) }
                    Button("Save Flattened Copy") { save(flatten: true) }
                        .buttonStyle(.borderedProminent).tint(Theme.brand)
                }
            } else {
                DropZone(types: [.pdf], multiple: false, prompt: "Drop a PDF form", minHeight: 260) { urls in
                    if let url = urls.first { load(url) }
                }
            }
            ErrorText(message: error)
            LastJobStatus(tool: .fillForms)
        }
        .onAppear {
            if let url = state.takePendingFiles(for: .fillForms).first(where: { $0.conforms(to: [.pdf]) }) { load(url) }
        }
    }

    private func choose() { if let url = FilePicker.open(types: [.pdf], multiple: false).first { load(url) } }

    private func load(_ url: URL) {
        do {
            let doc = try PDFOps.open(url)
            document = doc; file = url; error = nil
            fields = PDFFlatten.fieldCount(doc)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(flatten: Bool) {
        guard let document, let file else { return }
        do {
            let data: Data
            if flatten { data = try PDFFlatten.flatten(document) }
            else if let d = document.dataRepresentation() { data = d }
            else { throw ToolError("Couldn't save the form.") }
            jobs.run(.fillForms, title: "\(flatten ? "Flatten" : "Fill") Form: \(file.lastPathComponent)") { _, out in
                try data.write(to: out.file(for: file, suffix: flatten ? "flattened" : "filled", ext: "pdf"))
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Convert Documents

enum DocFormat: String, CaseIterable, Identifiable {
    case docx, rtf, rtfd, odt, html, txt, pdf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .docx: "Word (DOCX)"
        case .rtf: "Rich Text (RTF)"
        case .rtfd: "RTFD (with images)"
        case .odt: "OpenDocument (ODT)"
        case .html: "Web page (HTML)"
        case .txt: "Plain text (TXT)"
        case .pdf: "PDF"
        }
    }
    var documentType: NSAttributedString.DocumentType? {
        switch self {
        case .docx: .officeOpenXML
        case .rtf: .rtf
        case .rtfd: .rtfd
        case .odt: .openDocument
        case .html: .html
        case .txt: .plain
        case .pdf: nil
        }
    }

    static let inputTypes: [UTType] = [.docx, .rtf, .rtfd, .odt, .html, .plainText, .markdown,
                                       UTType(filenameExtension: "doc") ?? .data, UTType(filenameExtension: "wordml") ?? .data]

    @MainActor
    static func convert(_ url: URL, to format: DocFormat, dest: URL, a4: Bool) throws {
        let text: NSAttributedString
        if url.conforms(to: [.plainText]) || ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) {
            let s = try String(contentsOf: url, encoding: .utf8)
            text = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        } else {
            text = try DocumentText.attributed(url)
        }
        guard let type = format.documentType else {
            try DocumentText.attributedToPDF(text, url: dest, a4: a4)
            return
        }
        let range = NSRange(location: 0, length: text.length)
        var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
        if format == .txt || format == .html { attributes[.characterEncoding] = String.Encoding.utf8.rawValue }
        if format == .rtfd {
            let wrapper = try text.fileWrapper(from: range, documentAttributes: attributes)
            try wrapper.write(to: dest, options: .atomic, originalContentsURL: nil)
        } else {
            let data = try text.data(from: range, documentAttributes: attributes)
            try data.write(to: dest)
        }
    }
}

struct ConvertDocumentsTool: View {
    @State private var format: DocFormat = .docx
    @State private var a4 = false
    var body: some View {
        let format = self.format, a4 = self.a4
        BatchTool(tool: .convertDocuments, types: DocFormat.inputTypes, actionTitle: "Convert",
                  note: "Uses the macOS text engine: text, styles, lists, tables and images carry over; complex page layouts may shift.") {
            Picker("Convert to", selection: $format) { ForEach(DocFormat.allCases) { Text($0.title).tag($0) } }
            if format == .pdf {
                Picker("Paper", selection: $a4) { Text("US Letter").tag(false); Text("A4").tag(true) }.pickerStyle(.segmented)
            }
        } each: { url, out, _ in
            if url.pathExtension.lowercased() == format.rawValue { throw ToolError("\(url.lastPathComponent) is already \(format.title).") }
            let dest = out.file(for: url, ext: format.rawValue)
            try await MainActor.run { try DocFormat.convert(url, to: format, dest: dest, a4: a4) }
        }
    }
}

// MARK: - Ask a Document

struct DocPassage: Identifiable, Sendable {
    let id: Int
    let page: Int?
    let text: String
}

enum DocumentQA {
    /// Splits the document into ~900-character passages, remembering the PDF page each came from.
    static func passages(_ url: URL) throws -> [DocPassage] {
        var pages: [(Int?, String)] = []
        if url.conforms(to: [.pdf]) {
            let doc = try PDFOps.open(url)
            let cg = try? PDFOps.cgDocument(url)
            for i in 0..<doc.pageCount {
                var text = doc.page(at: i)?.string ?? ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20, let cg, let page = cg.page(at: i + 1),
                   let image = try? PDFOps.render(page, scale: 2) {
                    text = (try? ImageOps.text(in: image)) ?? ""
                }
                pages.append((i + 1, text))
            }
        } else {
            pages.append((nil, try DocumentText.read(url)))
        }
        var result: [DocPassage] = []
        for (page, text) in pages {
            for chunk in AI.chunk(text, size: 900) where chunk.trimmingCharacters(in: .whitespacesAndNewlines).count > 30 {
                result.append(DocPassage(id: result.count, page: page, text: chunk))
            }
        }
        guard !result.isEmpty else { throw ToolError("No readable text was found in this document.") }
        return result
    }

    /// Ranks passages by meaning (sentence embeddings) plus shared words, so names and numbers still count.
    static func rank(_ passages: [DocPassage], question: String, top: Int = 4) -> [DocPassage] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(passages.prefix(5).map(\.text).joined(separator: " "))
        let embedding = recognizer.dominantLanguage.flatMap { NLEmbedding.sentenceEmbedding(for: $0) } ?? NLEmbedding.sentenceEmbedding(for: .english)
        let qVector = embedding?.vector(for: question.lowercased())
        let qWords = words(question)
        let scored = passages.map { p -> (DocPassage, Double) in
            var score = 0.0
            if let embedding, let qVector, let v = embedding.vector(for: String(p.text.prefix(1500)).lowercased()) {
                score += SemanticIndex.cosine(qVector, v)
            }
            if !qWords.isEmpty {
                score += 0.6 * Double(qWords.intersection(words(p.text)).count) / Double(qWords.count)
            }
            return (p, score)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(top).map(\.0).sorted { $0.id < $1.id }
    }

    static func words(_ text: String) -> Set<String> {
        let stop: Set<String> = ["the", "a", "an", "of", "to", "in", "is", "are", "and", "or", "what", "which", "who", "how", "when",
                                 "does", "do", "for", "on", "with", "this", "that", "it", "be", "by", "as", "at", "from", "was", "were"]
        return Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !stop.contains($0) })
    }

    static func answer(_ question: String, passages: [DocPassage]) async throws -> String {
        let context = passages.enumerated().map { i, p in
            "[\(i + 1)]\(p.page.map { " (page \($0))" } ?? "") \(p.text)"
        }.joined(separator: "\n\n")
        return try await AI.respond(
            instructions: "You answer questions about a document using only the numbered excerpts provided. Cite the excerpts you used like [1] or [2]. If the excerpts don't contain the answer, say you couldn't find it in the document. Answer in the language of the question. Be concise.",
            prompt: "EXCERPTS:\n\(context)\n\nQUESTION: \(question)")
    }
}

struct AskDocumentTool: View {
    struct Exchange: Identifiable { let id = UUID(); let question: String; var answer: String?; var sources: [DocPassage]; var error: String? }

    @State private var files: [URL] = []
    @State private var passages: [DocPassage] = []
    @State private var loading = false
    @State private var question = ""
    @State private var history: [Exchange] = []
    @State private var asking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FileInput(files: $files, types: [.pdf, .plainText, .rtf, .docx, .odt, .html, .markdown], multiple: false,
                      prompt: "Drop a PDF, Word, text or Markdown file", minHeight: 150)
            if loading { HStack { ProgressView().controlSize(.small); Text("Reading the document…").foregroundStyle(.secondary) } }
            if !passages.isEmpty {
                HStack {
                    TextField("Ask a question about this document", text: $question)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                        .onSubmit(ask)
                    Button("Ask", action: ask).buttonStyle(.borderedProminent).tint(Theme.brand).controlSize(.large)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || asking)
                }
                ForEach(history.reversed()) { ex in
                    Panel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ex.question).font(.headline)
                            if let answer = ex.answer {
                                Text(answer).textSelection(.enabled)
                                HStack { Spacer(); Button("Copy") { Clipboard.copy(answer) }.buttonStyle(.link) }
                            } else if let e = ex.error {
                                ErrorText(message: e)
                            } else {
                                HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(.secondary) }
                            }
                            if !ex.sources.isEmpty {
                                DisclosureGroup("Sources") {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(Array(ex.sources.enumerated()), id: \.offset) { i, p in
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("[\(i + 1)]" + (p.page.map { " Page \($0)" } ?? "")).font(.caption.weight(.semibold))
                                                Text("“\(p.text.replacingOccurrences(of: "\n", with: " ").prefix(320))…”")
                                                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                            }
                                        }
                                    }
                                    .padding(.top, 4)
                                }
                                .font(.callout)
                            }
                        }
                    }
                }
                Text("Answers come from Apple Intelligence on your Mac, using the passages that best match your question. Check important answers against the sources.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ErrorText(message: error)
        }
        .onChange(of: files) { _, new in load(new.first) }
    }

    private func load(_ url: URL?) {
        passages = []; history = []; error = nil
        guard let url else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try DocumentQA.passages(url) }
            await MainActor.run {
                loading = false
                switch result {
                case .success(let p): passages = p
                case .failure(let e): error = e.localizedDescription
                }
            }
        }
    }

    private func ask() {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !asking else { return }
        let top = DocumentQA.rank(passages, question: q)
        let exchange = Exchange(question: q, answer: nil, sources: top, error: nil)
        history.append(exchange)
        question = ""
        asking = true
        Task {
            let result = await Result { try await DocumentQA.answer(q, passages: top) }
            if let i = history.firstIndex(where: { $0.id == exchange.id }) {
                switch result {
                case .success(let a): history[i].answer = a
                case .failure(let e): history[i].error = e.localizedDescription
                }
            }
            asking = false
        }
    }
}

extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
