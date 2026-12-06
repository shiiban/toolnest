import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct MergePDFsTool: View {
    var body: some View {
        BatchTool(tool: .mergePDFs, types: [.pdf, .image], reorderable: true, minimumFiles: 2, actionTitle: "Merge",
                  prompt: "Drop PDFs and images in the order you want",
                  note: "Use the arrows to set the order.", all: { files, out, progress in
            let merged = PDFDocument()
            for (i, url) in files.enumerated() {
                try Task.checkCancellation()
                if url.conforms(to: [.pdf]) {
                    let doc = try PDFOps.open(url)
                    for p in 0..<doc.pageCount {
                        if let page = doc.page(at: p)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
                    }
                } else {
                    merged.insert(try PDFOps.imagePage(url), at: merged.pageCount)
                }
                progress(Double(i + 1) / Double(files.count))
            }
            try PDFOps.write(merged, to: out.file(named: "Merged", ext: "pdf"))
        })
    }
}

struct SplitPDFTool: View {
    @State private var mode = 0
    @State private var ranges = "1-3, 4-6"
    @State private var every = 1

    var body: some View {
        let mode = self.mode, ranges = self.ranges, every = self.every
        BatchTool(tool: .splitPDF, types: [.pdf], actionTitle: "Split") {
            Picker("Split into", selection: $mode) {
                Text("Every page").tag(0)
                Text("Every N pages").tag(1)
                Text("Custom ranges").tag(2)
            }
            .pickerStyle(.segmented)
            if mode == 1 { Stepper("Every \(every) page\(every == 1 ? "" : "s")", value: $every, in: 1...500) }
            if mode == 2 {
                TextField("Ranges", text: $ranges, prompt: Text("1-3, 4-6, 7-"))
                Text("Each comma-separated range becomes its own PDF.").font(.caption).foregroundStyle(.secondary)
            }
        } each: { url, out, progress in
            let doc = try PDFOps.open(url)
            let groups: [[Int]]
            switch mode {
            case 0: groups = (0..<doc.pageCount).map { [$0] }
            case 1: groups = stride(from: 0, to: doc.pageCount, by: every).map { Array($0..<min($0 + every, doc.pageCount)) }
            default: groups = try PageRanges.groups(ranges, pageCount: doc.pageCount)
            }
            let folder = try out.folder(named: url.baseName)
            for (i, group) in groups.enumerated() {
                let label = group.count == 1 ? "page \(group[0] + 1)" : "pages \(group.first! + 1)-\(group.last! + 1)"
                try PDFOps.write(PDFOps.subset(doc, pages: group), to: folder.appendingPathComponent("\(url.baseName) \(label).pdf"))
                progress(Double(i + 1) / Double(groups.count))
            }
        }
    }
}

struct DeletePagesTool: View {
    @State private var pages = ""
    var body: some View {
        let pages = self.pages
        BatchTool(tool: .deletePages, types: [.pdf], actionTitle: "Delete Pages", canRun: !pages.isEmpty) {
            TextField("Pages to delete", text: $pages, prompt: Text("2, 5-7"))
        } each: { url, out, _ in
            let doc = try PDFOps.open(url)
            let remove = Set(try PageRanges.parse(pages, pageCount: doc.pageCount))
            let keep = (0..<doc.pageCount).filter { !remove.contains($0) }
            guard !keep.isEmpty else { throw ToolError("That would delete every page of \(url.lastPathComponent).") }
            try PDFOps.write(PDFOps.subset(doc, pages: keep), to: out.file(for: url))
        }
    }
}

struct ExtractPagesTool: View {
    @State private var pages = ""
    @State private var separate = false
    var body: some View {
        let pages = self.pages, separate = self.separate
        BatchTool(tool: .extractPages, types: [.pdf], actionTitle: "Extract", canRun: !pages.isEmpty) {
            TextField("Pages to keep", text: $pages, prompt: Text("1, 3-4"))
            Toggle("Save each page as its own PDF", isOn: $separate)
        } each: { url, out, _ in
            let doc = try PDFOps.open(url)
            let selected = try PageRanges.parse(pages, pageCount: doc.pageCount)
            if separate {
                for p in selected {
                    try PDFOps.write(PDFOps.subset(doc, pages: [p]), to: out.file(for: url, suffix: "page \(p + 1)", ext: "pdf"))
                }
            } else {
                try PDFOps.write(PDFOps.subset(doc, pages: selected), to: out.file(for: url, suffix: "extract", ext: "pdf"))
            }
        }
    }
}

struct CompressPDFTool: View {
    @State private var level = 0
    var body: some View {
        let level = self.level
        BatchTool(tool: .compressPDF, types: [.pdf], actionTitle: "Compress") {
            Picker("Level", selection: $level) {
                Text("Balanced").tag(0)
                Text("Strong").tag(1)
                Text("Extreme").tag(2)
            }
            .pickerStyle(.segmented)
            Text(level == 0 ? "Recompresses images. Text stays sharp and selectable."
                 : "Turns each page into a compressed image. Much smaller, but text is no longer selectable.")
                .font(.caption).foregroundStyle(.secondary)
        } each: { url, out, progress in
            let dest = out.file(for: url)
            if level == 0 {
                let doc = try PDFOps.open(url)
                try PDFOps.write(doc, to: dest, options: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
            } else {
                let src = try PDFOps.cgDocument(url)
                let raster: (CGFloat, Double) = level == 1 ? (1.6, 0.6) : (1.1, 0.45)
                try PDFOps.rewrite(src, to: dest, rasterize: { _ in (scale: raster.0, jpegQuality: Optional(raster.1)) }, progress: progress)
            }
            if dest.fileSize >= url.fileSize {
                try FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: url, to: dest)
            }
        }
    }
}

struct AddPasswordTool: View {
    @State private var password = ""
    @State private var confirm = ""
    var body: some View {
        let password = self.password
        BatchTool(tool: .addPassword, types: [.pdf], actionTitle: "Protect",
                  canRun: !password.isEmpty && password == confirm,
                  note: password.isEmpty || password == confirm ? nil : "The passwords don't match.") {
            SecureField("Password", text: $password)
            SecureField("Confirm", text: $confirm)
        } each: { url, out, _ in
            let doc = try PDFOps.open(url)
            try PDFOps.write(doc, to: out.file(for: url, suffix: "protected", ext: "pdf"), options: [
                .userPasswordOption: password,
                .ownerPasswordOption: password,
            ])
        }
    }
}

struct RemovePasswordTool: View {
    @State private var password = ""
    var body: some View {
        let password = self.password
        BatchTool(tool: .removePassword, types: [.pdf], actionTitle: "Unlock",
                  note: "Only use this on PDFs you own or are allowed to unlock.") {
            SecureField("Current password", text: $password)
        } each: { url, out, _ in
            guard let doc = PDFDocument(url: url) else { throw ToolError("Couldn't open \(url.lastPathComponent).") }
            if doc.isLocked, !doc.unlock(withPassword: password) {
                throw ToolError("The password for \(url.lastPathComponent) is incorrect.")
            }
            let copy = PDFOps.subset(doc, pages: Array(0..<doc.pageCount))
            try PDFOps.write(copy, to: out.file(for: url, suffix: "unlocked", ext: "pdf"))
        }
    }
}

struct ImagesToPDFTool: View {
    @State private var pageSize = 0
    var body: some View {
        let pageSize = self.pageSize
        BatchTool(tool: .imagesToPDF, types: [.image], reorderable: true, actionTitle: "Create PDF",
                  prompt: "Drop photos or scans in page order") {
            Picker("Page size", selection: $pageSize) {
                Text("Fit each image").tag(0)
                Text("US Letter").tag(1)
                Text("A4").tag(2)
            }
            .pickerStyle(.segmented)
        } all: { files, out, progress in
            let doc = PDFDocument()
            for (i, url) in files.enumerated() {
                try Task.checkCancellation()
                if pageSize == 0 {
                    doc.insert(try PDFOps.imagePage(url), at: doc.pageCount)
                } else {
                    let paper = pageSize == 1 ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
                    let img = try ImageOps.load(url)
                    let landscape = img.size.width > img.size.height
                    let page = landscape ? CGSize(width: paper.height, height: paper.width) : paper
                    let margin: CGFloat = 24
                    let s = min((page.width - 2 * margin) / img.size.width, (page.height - 2 * margin) / img.size.height)
                    let drawn = CGSize(width: img.size.width * s, height: img.size.height * s)
                    let canvas = NSImage(size: page, flipped: false) { _ in
                        NSColor.white.setFill(); NSRect(origin: .zero, size: page).fill()
                        ImageOps.nsImage(img.image).draw(in: NSRect(x: (page.width - drawn.width) / 2, y: (page.height - drawn.height) / 2,
                                                                    width: drawn.width, height: drawn.height))
                        return true
                    }
                    if let p = PDFPage(image: canvas) { doc.insert(p, at: doc.pageCount) }
                }
                progress(Double(i + 1) / Double(files.count))
            }
            let name = files.count == 1 ? files[0].baseName : "Images"
            try PDFOps.write(doc, to: out.file(named: name, ext: "pdf"))
        }
    }
}

struct PDFToImagesTool: View {
    @State private var format: ImageOps.OutputFormat = .png
    @State private var dpi = 200.0
    var body: some View {
        let format = self.format, dpi = self.dpi
        BatchTool(tool: .pdfToImages, types: [.pdf], actionTitle: "Export Pages") {
            Picker("Format", selection: $format) {
                ForEach([ImageOps.OutputFormat.png, .jpeg, .heic]) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack { Text("Resolution"); Slider(value: $dpi, in: 72...400, step: 1); Text("\(Int(dpi)) dpi").monospacedDigit().frame(width: 64) }
        } each: { url, out, progress in
            let doc = try PDFOps.cgDocument(url)
            let folder = try out.folder(named: url.baseName)
            for i in 0..<doc.numberOfPages {
                try Task.checkCancellation()
                guard let page = doc.page(at: i + 1) else { continue }
                let image = try PDFOps.render(page, scale: dpi / 72)
                try ImageOps.write(image, to: folder.appendingPathComponent(String(format: "%@ page %03d.%@", url.baseName, i + 1, format.ext)),
                                   type: format.type, quality: format.isLossy ? 0.88 : nil)
                progress(Double(i + 1) / Double(doc.numberOfPages))
            }
        }
    }
}

struct CropPDFTool: View {
    @State private var top = 36.0
    @State private var bottom = 36.0
    @State private var left = 36.0
    @State private var right = 36.0
    var body: some View {
        let top = self.top, bottom = self.bottom, left = self.left, right = self.right
        BatchTool(tool: .cropPDF, types: [.pdf], actionTitle: "Crop") {
            Text("Margins to remove, in points (72 points = 1 inch)").font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("Top", value: $top, format: .number)
                TextField("Bottom", value: $bottom, format: .number)
                TextField("Left", value: $left, format: .number)
                TextField("Right", value: $right, format: .number)
            }
        } each: { url, out, _ in
            let doc = try PDFOps.open(url)
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let box = page.bounds(for: .cropBox)
                let rect = CGRect(x: box.minX + left, y: box.minY + bottom,
                                  width: box.width - left - right, height: box.height - top - bottom)
                guard rect.width > 20, rect.height > 20 else { throw ToolError("Those margins are bigger than page \(i + 1).") }
                page.setBounds(rect, for: .cropBox)
            }
            try PDFOps.write(doc, to: out.file(for: url, suffix: "cropped", ext: "pdf"))
        }
    }
}

struct SearchablePDFTool: View {
    var body: some View {
        BatchTool(tool: .searchablePDF, types: [.pdf], actionTitle: "Make Searchable",
                  note: "Recognizes text on your Mac and adds it as an invisible, selectable layer.", each: { url, out, progress in
            let doc = try PDFOps.open(url)
            progress(0.2)
            try PDFOps.write(doc, to: out.file(for: url, suffix: "searchable", ext: "pdf"), options: [.saveTextFromOCROption: true])
        })
    }
}

struct RedactPDFTool: View {
    @State private var terms = ""
    @State private var caseSensitive = false
    @State private var patterns: Set<String> = []
    private let presets: [(String, String)] = [
        ("Email addresses", #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
        ("Phone numbers", #"\+?\d[\d\s().-]{7,}\d"#),
        ("Card & account numbers", #"\b(?:\d[ -]?){12,19}\b"#),
        ("US Social Security numbers", #"\b\d{3}-\d{2}-\d{4}\b"#),
    ]

    var body: some View {
        let words = terms.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let regexes = presets.filter { patterns.contains($0.0) }.map(\.1)
        let caseSensitive = self.caseSensitive
        BatchTool(tool: .redactPDF, types: [.pdf], actionTitle: "Redact", canRun: !words.isEmpty || !regexes.isEmpty,
                  note: "Pages with matches become images, so the hidden text is really gone.") {
            TextField("Words or phrases (comma-separated)", text: $terms, prompt: Text("Jane Doe, Account 4411"))
            Toggle("Match case", isOn: $caseSensitive)
            ForEach(presets, id: \.0) { preset in
                Toggle(preset.0, isOn: Binding(get: { patterns.contains(preset.0) },
                                               set: { if $0 { patterns.insert(preset.0) } else { patterns.remove(preset.0) } }))
            }
        } each: { url, out, progress in
            let doc = try PDFOps.open(url)
            let cg = try PDFOps.cgDocument(url)
            var boxes: [Int: [CGRect]] = [:]
            let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
            for word in words {
                for sel in doc.findString(word, withOptions: options) {
                    for page in sel.pages {
                        let i = doc.index(for: page)
                        boxes[i, default: []].append(sel.bounds(for: page))
                    }
                }
            }
            for pattern in regexes {
                let regex = try NSRegularExpression(pattern: pattern)
                for i in 0..<doc.pageCount {
                    guard let page = doc.page(at: i), let text = page.string else { continue }
                    for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                        if let sel = page.selection(for: m.range) { boxes[i, default: []].append(sel.bounds(for: page)) }
                    }
                }
            }
            guard !boxes.isEmpty else { throw ToolError("Nothing matched in \(url.lastPathComponent), so nothing was redacted.") }
            try PDFOps.rewrite(cg, to: out.file(for: url, suffix: "redacted", ext: "pdf"),
                               rasterize: { index -> (scale: CGFloat, jpegQuality: Double?)? in boxes[index] == nil ? nil : (scale: 2.5, jpegQuality: nil) },
                               overlay: { index, ctx, _ in
                                   guard let rects = boxes[index], let page = cg.page(at: index + 1) else { return }
                                   let t = PDFOps.uprightTransform(page)
                                   ctx.setFillColor(.black)
                                   for r in rects { ctx.fill(r.applying(t).insetBy(dx: -1.5, dy: -1.5)) }
                               }, progress: progress)
        }
    }
}

// MARK: - Documents to PDF

struct MarkdownToPDFTool: View {
    @State private var a4 = false
    var body: some View {
        let a4 = self.a4
        BatchTool(tool: .markdownToPDF, types: [.markdown, .plainText], actionTitle: "Create PDF") {
            Picker("Paper", selection: $a4) { Text("US Letter").tag(false); Text("A4").tag(true) }
                .pickerStyle(.segmented)
        } each: { url, out, _ in
            let md = try String(contentsOf: url, encoding: .utf8)
            let html = DocumentText.markdownToHTML(md, title: url.baseName)
            let dest = out.file(for: url, ext: "pdf")
            try await MainActor.run { try DocumentText.htmlToPDF(html, url: dest, a4: a4) }
        }
    }
}

struct WordToPDFTool: View {
    @State private var a4 = false
    var body: some View {
        let a4 = self.a4
        BatchTool(tool: .wordToPDF, types: [.docx, .rtf, .rtfd, .odt, .plainText, .html, UTType(filenameExtension: "doc") ?? .data],
                  actionTitle: "Convert", note: "Uses the macOS text engine. Complex layouts may differ slightly from Word.") {
            Picker("Paper", selection: $a4) { Text("US Letter").tag(false); Text("A4").tag(true) }
                .pickerStyle(.segmented)
        } each: { url, out, _ in
            let dest = out.file(for: url, ext: "pdf")
            try await MainActor.run {
                let text = try DocumentText.attributed(url)
                try DocumentText.attributedToPDF(text, url: dest, a4: a4)
            }
        }
    }
}

struct WebToPDFTool: View {
    @State private var address = ""
    @State private var error: String?
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard(title: "Web page") {
                TextField("Address", text: $address, prompt: Text("https://example.com/article"))
                    .onSubmit(run)
                Text("Saves the whole page as one continuous PDF page, the way it looks in a browser.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ErrorText(message: error)
            RunBar(title: "Save as PDF", enabled: !address.isEmpty, action: run)
            LastJobStatus(tool: .webToPDF)
        }
    }

    private func run() {
        var text = address.trimmingCharacters(in: .whitespaces)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else { error = "That doesn't look like a web address."; return }
        error = nil
        jobs.run(.webToPDF, title: "Web Page to PDF: \(url.host ?? text)") { job, out in
            let data = try await MainActor.run { WebPDFRenderer() }.render(url: url)
            let name = (url.host ?? "page") + (url.path.count > 1 ? url.path.replacingOccurrences(of: "/", with: " ") : "")
            try data.write(to: out.file(named: name.trimmingCharacters(in: .whitespaces), ext: "pdf"))
        }
    }
}
