import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - Organize PDF

struct OrganizePDFTool: View {
    struct PageItem: Identifiable, Equatable {
        let id = UUID()
        let source: Int
        var rotation: Int = 0
        let thumbnail: NSImage?
    }

    @State private var file: URL?
    @State private var pages: [PageItem] = []
    @State private var dragging: PageItem.ID?
    @Environment(JobCenter.self) private var jobs
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let file {
                HStack {
                    Image(systemName: "doc.richtext")
                    Text(file.lastPathComponent).font(.headline)
                    Text("\(pages.count) pages").foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose Another…") { choose() }
                    Button("Reset") { load(file) }
                }
                Text("Drag pages to reorder them. Hover a page to rotate or remove it.")
                    .font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 14)], spacing: 14) {
                    ForEach(pages) { item in
                        PageTile(item: item, number: (pages.firstIndex(of: item) ?? 0) + 1,
                                 rotate: { delta in rotate(item.id, by: delta) },
                                 remove: { pages.removeAll { $0.id == item.id } })
                            .opacity(dragging == item.id ? 0.4 : 1)
                            .draggable(item.id.uuidString) {
                                PageTile(item: item, number: 0, rotate: { _ in }, remove: {}).frame(width: 110)
                            }
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first, let id = UUID(uuidString: raw),
                                      let from = pages.firstIndex(where: { $0.id == id }),
                                      let to = pages.firstIndex(where: { $0.id == item.id }) else { return false }
                                withAnimation { pages.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
                                return true
                            }
                    }
                }
                RunBar(title: "Save PDF", enabled: !pages.isEmpty, action: save)
                LastJobStatus(tool: .organizePDF)
            } else {
                DropZone(types: [.pdf], multiple: false, prompt: "Drop a PDF to organize") { urls in
                    if let u = urls.first { load(u) }
                }
            }
        }
        .onAppear {
            if let u = state.takePendingFiles(for: .organizePDF).first { load(u) }
        }
    }

    private func choose() {
        if let u = FilePicker.open(types: [.pdf], multiple: false).first { load(u) }
    }

    private func load(_ url: URL) {
        file = url
        guard let doc = try? PDFOps.cgDocument(url) else { pages = []; return }
        pages = (0..<doc.numberOfPages).map { i in
            let thumb = doc.page(at: i + 1).flatMap { page -> NSImage? in
                let size = PDFOps.uprightSize(page)
                return (try? PDFOps.render(page, scale: 220 / max(size.width, size.height))).map(ImageOps.nsImage)
            }
            return PageItem(source: i, thumbnail: thumb)
        }
    }

    private func rotate(_ id: UUID, by delta: Int) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[i].rotation = (pages[i].rotation + delta + 360) % 360
    }

    private func save() {
        guard let file else { return }
        let plan = pages.map { ($0.source, $0.rotation) }
        jobs.run(.organizePDF, title: "Organize PDF: \(file.lastPathComponent)") { _, out in
            let doc = try PDFOps.open(file)
            let result = PDFDocument()
            for (source, rotation) in plan {
                guard let page = doc.page(at: source)?.copy() as? PDFPage else { continue }
                page.rotation = (page.rotation + rotation) % 360
                result.insert(page, at: result.pageCount)
            }
            try PDFOps.write(result, to: out.file(for: file, suffix: "organized", ext: "pdf"))
        }
    }

    private struct PageTile: View {
        let item: PageItem
        let number: Int
        let rotate: (Int) -> Void
        let remove: () -> Void
        @State private var hovering = false

        var body: some View {
            VStack(spacing: 6) {
                ZStack {
                    if let t = item.thumbnail {
                        Image(nsImage: t).resizable().scaledToFit()
                            .rotationEffect(.degrees(Double(item.rotation)))
                            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    } else {
                        RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                    }
                }
                .frame(height: 150)
                .overlay(alignment: .top) {
                    if hovering {
                        HStack(spacing: 4) {
                            Button { rotate(-90) } label: { Image(systemName: "rotate.left") }
                            Button { rotate(90) } label: { Image(systemName: "rotate.right") }
                            Button(role: .destructive) { remove() } label: { Image(systemName: "trash") }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .padding(4)
                    }
                }
                if number > 0 { Text("\(number)").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(8)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .onHover { hovering = $0 }
        }
    }
}

// MARK: - Sign PDF

struct SignPDFTool: View {
    @State private var file: URL?
    @State private var pageIndex = 0
    @State private var pageCount = 0
    @State private var preview: NSImage?
    @State private var pageSize: CGSize = .zero
    /// Signature center in normalized page coordinates (0…1, top-left origin).
    @State private var position = CGPoint(x: 0.7, y: 0.85)
    @State private var width = 0.28
    @State private var signature: NSImage? = SignatureStore.load()
    @State private var editingSignature = false
    @State private var addDate = false
    @Environment(JobCenter.self) private var jobs
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack(spacing: 14) {
                    if let signature {
                        Image(nsImage: signature).resizable().scaledToFit().frame(height: 56)
                            .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        Text("No signature yet").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(signature == nil ? "Create Signature…" : "Change Signature…") { editingSignature = true }
                }
            }
            if let file {
                HStack {
                    Text(file.lastPathComponent).font(.headline)
                    Spacer()
                    Stepper("Page \(pageIndex + 1) of \(pageCount)", value: $pageIndex, in: 0...max(pageCount - 1, 0))
                    Button("Choose Another…") { choose() }
                }
                if let preview {
                    GeometryReader { geo in
                        let fit = fitted(preview.size, in: geo.size)
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: preview).resizable().frame(width: fit.width, height: fit.height)
                                .shadow(color: .black.opacity(0.2), radius: 4)
                            if let signature {
                                let w = fit.width * width
                                let h = w * signature.size.height / max(signature.size.width, 1)
                                Image(nsImage: signature).resizable()
                                    .frame(width: w, height: h)
                                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.brand.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                    .position(x: position.x * fit.width, y: position.y * fit.height)
                            }
                        }
                        .frame(width: fit.width, height: fit.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            position = CGPoint(x: (v.location.x / fit.width).clamped(0, 1), y: (v.location.y / fit.height).clamped(0, 1))
                        })
                        .frame(maxWidth: .infinity)
                    }
                    .frame(height: 560)
                    Text("Click or drag on the page to place your signature.").font(.caption).foregroundStyle(.secondary)
                }
                OptionsCard {
                    HStack { Text("Size"); Slider(value: $width, in: 0.1...0.6) }
                    Toggle("Add today's date under the signature", isOn: $addDate)
                }
                RunBar(title: "Sign & Save", enabled: signature != nil, action: save)
                LastJobStatus(tool: .signPDF)
            } else {
                DropZone(types: [.pdf], multiple: false, prompt: "Drop the PDF to sign") { urls in
                    if let u = urls.first { load(u) }
                }
            }
        }
        .sheet(isPresented: $editingSignature) {
            SignatureEditor { image in
                if let image { SignatureStore.save(image); signature = image }
                editingSignature = false
            }
        }
        .onChange(of: pageIndex) { _, _ in renderPage() }
        .onAppear { if let u = state.takePendingFiles(for: .signPDF).first { load(u) } }
    }

    private func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let s = min(box.width / size.width, box.height / size.height)
        return CGSize(width: size.width * s, height: size.height * s)
    }

    private func choose() { if let u = FilePicker.open(types: [.pdf], multiple: false).first { load(u) } }

    private func load(_ url: URL) {
        file = url
        pageCount = (try? PDFOps.cgDocument(url))?.numberOfPages ?? 0
        pageIndex = max(0, pageCount - 1)
        renderPage()
    }

    private func renderPage() {
        guard let file, let doc = try? PDFOps.cgDocument(file), let page = doc.page(at: pageIndex + 1) else { return }
        pageSize = PDFOps.uprightSize(page)
        preview = (try? PDFOps.render(page, scale: 1400 / max(pageSize.width, pageSize.height))).map(ImageOps.nsImage)
    }

    private func save() {
        guard let file, let signature, let cgSig = signature.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let target = pageIndex, pos = position, w = width, addDate = self.addDate
        let aspect = signature.size.height / max(signature.size.width, 1)
        jobs.run(.signPDF, title: "Sign PDF: \(file.lastPathComponent)") { _, out in
            let src = try PDFOps.cgDocument(file)
            try PDFOps.rewrite(src, to: out.file(for: file, suffix: "signed", ext: "pdf"), overlay: { index, ctx, size in
                guard index == target else { return }
                let sw = size.width * w, sh = sw * aspect
                let center = CGPoint(x: pos.x * size.width, y: (1 - pos.y) * size.height)
                ctx.draw(cgSig, in: CGRect(x: center.x - sw / 2, y: center.y - sh / 2, width: sw, height: sh))
                if addDate {
                    let date = Date().formatted(date: .long, time: .omitted)
                    TextStamp.draw(date, in: ctx, at: CGPoint(x: center.x, y: center.y - sh / 2 - 8),
                                   font: .systemFont(ofSize: max(8, sw * 0.07)), color: .darkGray)
                }
            })
        }
    }
}

enum SignatureStore {
    static var url: URL { AppSupport.directory.appendingPathComponent("signature.png") }
    static func load() -> NSImage? { NSImage(contentsOf: url) }
    static func save(_ image: NSImage) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}

/// Draw or type a signature.
struct SignatureEditor: View {
    let done: (NSImage?) -> Void
    @State private var mode = 0
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var typed = ""
    @State private var font = "Snell Roundhand"
    @State private var ink = Color(red: 0.08, green: 0.15, blue: 0.45)
    private let fonts = ["Snell Roundhand", "Zapfino", "Bradley Hand", "Noteworthy", "Savoye LET"]
    private let padSize = CGSize(width: 520, height: 200)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your signature").font(.title3.weight(.semibold))
            Picker("", selection: $mode) { Text("Draw").tag(0); Text("Type").tag(1) }
                .pickerStyle(.segmented).labelsHidden()
            Group {
                if mode == 0 {
                    pad
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { current.append($0.location) }
                            .onEnded { _ in strokes.append(current); current = [] })
                } else {
                    VStack(alignment: .leading) {
                        TextField("Type your name", text: $typed)
                        Picker("Style", selection: $font) { ForEach(fonts, id: \.self) { Text($0).font(.custom($0, size: 16)).tag($0) } }
                        typedView.frame(width: padSize.width, height: padSize.height)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            HStack {
                ColorPicker("Ink", selection: $ink, supportsOpacity: false)
                Spacer()
                Button("Clear") { strokes = []; current = []; typed = "" }
                Button("Cancel") { done(nil) }
                Button("Use Signature") { done(render()) }
                    .buttonStyle(.borderedProminent)
                    .disabled(mode == 0 ? strokes.isEmpty : typed.isEmpty)
            }
        }
        .padding(22)
        .frame(width: padSize.width + 44)
    }

    private var pad: some View {
        strokeCanvas
            .frame(width: padSize.width, height: padSize.height)
            .background(.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.gray.opacity(0.35)).frame(height: 1).padding(.horizontal, 30).padding(.bottom, 44)
            }
    }

    private var strokeCanvas: some View {
        Canvas { ctx, _ in
            for stroke in strokes + [current] where stroke.count > 1 {
                var path = Path()
                path.move(to: stroke[0])
                for i in 1..<stroke.count {
                    let mid = CGPoint(x: (stroke[i - 1].x + stroke[i].x) / 2, y: (stroke[i - 1].y + stroke[i].y) / 2)
                    path.addQuadCurve(to: mid, control: stroke[i - 1])
                }
                path.addLine(to: stroke.last!)
                ctx.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private var typedView: some View {
        Text(typed).font(.custom(font, size: 64)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.3).padding(.horizontal, 20)
    }

    @MainActor
    private func render() -> NSImage? {
        let content: AnyView = mode == 0
            ? AnyView(strokeCanvas.frame(width: padSize.width, height: padSize.height))
            : AnyView(typedView.frame(width: padSize.width, height: padSize.height))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        guard let cg = renderer.cgImage else { return nil }
        let bounds = (try? alphaBoundingBox(cg)) ?? CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        // alphaBoundingBox is bottom-left; CGImage cropping is top-left.
        let topLeft = CGRect(x: bounds.minX, y: CGFloat(cg.height) - bounds.maxY, width: bounds.width, height: bounds.height).insetBy(dx: -12, dy: -12)
        let cropped = cg.cropping(to: topLeft.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))) ?? cg
        return NSImage(cgImage: cropped, size: CGSize(width: CGFloat(cropped.width) / 3, height: CGFloat(cropped.height) / 3))
    }
}
