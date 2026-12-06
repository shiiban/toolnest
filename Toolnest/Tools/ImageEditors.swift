import SwiftUI
import UniformTypeIdentifiers

/// Holds one image being edited (from a drop, file picker, the clipboard or a hand-off).
struct ImageSlot: View {
    @Binding var url: URL?
    @Binding var image: CGImage?
    let tool: ToolID
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if image == nil {
                VStack(spacing: 10) {
                    DropZone(types: [.image], multiple: false, prompt: "Drop an image or screenshot") { load($0.first) }
                    HStack {
                        Button("Paste from Clipboard") { pasteImage() }
                        Button("Take a Screenshot") { Task { load(await ScreenCapture.capture(mode: .interactive)) } }
                    }
                    .buttonStyle(.link)
                }
            } else {
                HStack {
                    Text(url?.lastPathComponent ?? "Pasted image").font(.headline)
                    Spacer()
                    Button("Use Another Image") { image = nil; url = nil }
                }
            }
        }
        .onAppear { if image == nil, let u = state.takePendingFiles(for: tool).first { load(u) } }
    }

    private func load(_ u: URL?) {
        guard let u, let loaded = try? ImageOps.load(u) else { return }
        url = u
        image = loaded.image
    }

    private func pasteImage() {
        guard let ns = NSImage(pasteboard: .general),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        url = nil
        image = cg
    }
}

/// Saves an edited image into the output folder via a job and offers copy.
@MainActor
func saveEdited(_ image: CGImage, tool: ToolID, name: String, copy: Bool = false) {
    if copy { Clipboard.copy(ImageOps.nsImage(image)) }
    JobCenter.shared.run(tool, title: "\(tool.tool.name): \(name)") { _, out in
        try ImageOps.write(image, to: out.file(named: name, ext: "png"), type: .png)
    }
}

// MARK: - Screenshot

enum ScreenCapture {
    enum Mode: String, CaseIterable, Identifiable {
        case interactive, window, screen
        var id: String { rawValue }
        var title: String {
            switch self {
            case .interactive: "Area"
            case .window: "Window"
            case .screen: "Full screen"
            }
        }
    }

    /// Uses the built-in screencapture tool. Returns nil if the user pressed Esc.
    static func capture(mode: Mode, delay: Int = 0, cursor: Bool = false) async -> URL? {
        let url = Temp.file(ext: "png")
        var args = ["-x"]
        switch mode {
        case .interactive: args.append("-i")
        case .window: args += ["-i", "-w", "-o"]
        case .screen: args.append("-m")
        }
        if delay > 0 { args += ["-T", "\(delay)"] }
        if cursor { args.append("-C") }
        args.append(url.path)
        _ = try? await ProcessRunner.run(ProcessRunner.tool("/usr/sbin/screencapture"), args)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

struct ScreenshotTool: View {
    @State private var mode: ScreenCapture.Mode = .interactive
    @State private var delay = 0
    @State private var cursor = false
    @State private var copy = true
    @State private var last: URL?
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard {
                Picker("Capture", selection: $mode) { ForEach(ScreenCapture.Mode.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                Picker("Timer", selection: $delay) { Text("None").tag(0); Text("3 seconds").tag(3); Text("5 seconds").tag(5); Text("10 seconds").tag(10) }
                Toggle("Show the pointer", isOn: $cursor)
                Toggle("Also copy to the clipboard", isOn: $copy)
            }
            Text("Tip: in Area mode, press Space to switch to window capture. Press Esc to cancel.")
                .font(.caption).foregroundStyle(.secondary)
            RunBar(title: "Capture", enabled: true, action: capture)
            if let last, let image = NSImage(contentsOf: last) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 280)
                        HStack {
                            Button("Beautify") { state.open(.beautifyScreenshot, files: [last]) }
                            Button("Annotate") { state.open(.annotateScreenshot, files: [last]) }
                            Button("Redact") { state.open(.redactImage, files: [last]) }
                            Button("Extract Text") { state.open(.extractText, files: [last]) }
                        }
                    }
                }
            }
            LastJobStatus(tool: .screenshot)
        }
    }

    private func capture() {
        let mode = self.mode, delay = self.delay, cursor = self.cursor, copy = self.copy
        NSApp.hide(nil)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            let url = await ScreenCapture.capture(mode: mode, delay: delay, cursor: cursor)
            WindowManager.shared.showMain()
            guard let url else { return }
            last = url
            if copy, let image = NSImage(contentsOf: url) { Clipboard.copy(image) }
            JobCenter.shared.run(.screenshot, title: "Screenshot") { _, out in
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                try FileManager.default.copyItem(at: url, to: out.file(named: "Screenshot \(f.string(from: Date()))", ext: "png"))
            }
        }
    }
}

// MARK: - Beautify

struct BeautifyScreenshotTool: View {
    @State private var url: URL?
    @State private var image: CGImage?
    @State private var backdrop = 0
    @State private var padding = 0.08
    @State private var radius = 0.02
    @State private var shadow = 0.5
    @State private var aspect = 0

    static let backdrops: [[Color]] = [
        [Color(red: 0.05, green: 0.62, blue: 0.56), Color(red: 0.55, green: 0.85, blue: 0.62)],
        [Color(red: 0.98, green: 0.69, blue: 0.29), Color(red: 0.96, green: 0.42, blue: 0.36)],
        [Color(red: 0.24, green: 0.43, blue: 0.87), Color(red: 0.55, green: 0.42, blue: 0.96)],
        [Color(red: 0.12, green: 0.13, blue: 0.16), Color(red: 0.28, green: 0.30, blue: 0.36)],
        [Color(red: 0.95, green: 0.95, blue: 0.96), Color(red: 0.86, green: 0.87, blue: 0.90)],
        [Color(red: 0.98, green: 0.80, blue: 0.85), Color(red: 0.80, green: 0.86, blue: 0.99)],
    ]
    static let aspects: [(String, CGFloat?)] = [("Auto", nil), ("16:9", 16 / 9), ("4:3", 4 / 3), ("1:1", 1), ("9:16", 9 / 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ImageSlot(url: $url, image: $image, tool: .beautifyScreenshot)
            if let image, let rendered = render(image) {
                Image(nsImage: ImageOps.nsImage(rendered)).resizable().scaledToFit().frame(maxHeight: 420)
                    .frame(maxWidth: .infinity)
                OptionsCard(title: "Style") {
                    HStack {
                        Text("Backdrop")
                        ForEach(Self.backdrops.indices, id: \.self) { i in
                            Circle().fill(LinearGradient(colors: Self.backdrops[i], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(backdrop == i ? Color.primary : .clear, lineWidth: 2))
                                .onTapGesture { backdrop = i }
                        }
                    }
                    HStack { Text("Padding"); Slider(value: $padding, in: 0...0.2) }
                    HStack { Text("Corners"); Slider(value: $radius, in: 0...0.06) }
                    HStack { Text("Shadow"); Slider(value: $shadow, in: 0...1) }
                    Picker("Shape", selection: $aspect) { ForEach(Self.aspects.indices, id: \.self) { Text(Self.aspects[$0].0).tag($0) } }
                        .pickerStyle(.segmented)
                }
                HStack {
                    Spacer()
                    Button("Copy") { Clipboard.copy(ImageOps.nsImage(rendered)) }
                    Button("Save") { saveEdited(rendered, tool: .beautifyScreenshot, name: (url?.baseName ?? "Screenshot") + " beautified") }
                        .buttonStyle(.borderedProminent)
                }
                LastJobStatus(tool: .beautifyScreenshot)
            }
        }
    }

    private func render(_ image: CGImage) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let pad = max(w, h) * padding
        var canvas = CGSize(width: w + pad * 2, height: h + pad * 2)
        if let ratio = Self.aspects[aspect].1 {
            if canvas.width / canvas.height < ratio { canvas.width = canvas.height * ratio } else { canvas.height = canvas.width / ratio }
        }
        let colors = Self.backdrops[backdrop].map { NSColor($0).usingColorSpace(.sRGB)?.cgColor ?? .black }
        guard let ctx = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1]) else { return nil }
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])
        let rect = CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
        let r = max(w, h) * radius
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        if shadow > 0 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -max(w, h) * 0.012 * shadow), blur: max(w, h) * 0.04 * shadow,
                          color: NSColor.black.withAlphaComponent(0.45 * shadow).cgColor)
            ctx.addPath(path); ctx.setFillColor(.white); ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        ctx.draw(image, in: rect)
        ctx.restoreGState()
        return ctx.makeImage()
    }
}

// MARK: - Annotate

struct Annotation: Identifiable {
    enum Kind { case arrow, box, highlight, text, step }
    let id = UUID()
    var kind: Kind
    var start: CGPoint   // normalized 0…1, top-left origin
    var end: CGPoint
    var color: Color
    var text: String = ""
    var number: Int = 0
}

struct AnnotateScreenshotTool: View {
    @State private var url: URL?
    @State private var image: CGImage?
    @State private var items: [Annotation] = []
    @State private var draft: Annotation?
    @State private var kind: Annotation.Kind = .arrow
    @State private var color = Color(red: 0.96, green: 0.26, blue: 0.21)
    @State private var label = "Note"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ImageSlot(url: $url, image: $image, tool: .annotateScreenshot)
            if let image {
                HStack {
                    Picker("", selection: $kind) {
                        Label("Arrow", systemImage: "arrow.up.right").tag(Annotation.Kind.arrow)
                        Label("Box", systemImage: "rectangle").tag(Annotation.Kind.box)
                        Label("Highlight", systemImage: "highlighter").tag(Annotation.Kind.highlight)
                        Label("Text", systemImage: "textformat").tag(Annotation.Kind.text)
                        Label("Step", systemImage: "1.circle").tag(Annotation.Kind.step)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
                    ColorPicker("", selection: $color, supportsOpacity: false).labelsHidden()
                    if kind == .text { TextField("Text", text: $label).frame(width: 140) }
                    Spacer()
                    Button { if !items.isEmpty { items.removeLast() } } label: { Image(systemName: "arrow.uturn.backward") }
                        .keyboardShortcut("z", modifiers: .command)
                        .disabled(items.isEmpty)
                }
                GeometryReader { geo in
                    let size = fit(CGSize(width: image.width, height: image.height), in: geo.size)
                    AnnotationCanvas(image: image, items: items + (draft.map { [$0] } ?? []), size: size)
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                let s = CGPoint(x: v.startLocation.x / size.width, y: v.startLocation.y / size.height)
                                let e = CGPoint(x: v.location.x / size.width, y: v.location.y / size.height)
                                draft = Annotation(kind: kind, start: s, end: e, color: color, text: label,
                                                   number: items.filter { $0.kind == .step }.count + 1)
                            }
                            .onEnded { _ in if let d = draft { items.append(d) }; draft = nil })
                        .frame(maxWidth: .infinity)
                }
                .frame(height: 520)
                HStack {
                    Spacer()
                    Button("Copy") { if let r = export(image) { Clipboard.copy(ImageOps.nsImage(r)) } }
                    Button("Save") { if let r = export(image) { saveEdited(r, tool: .annotateScreenshot, name: (url?.baseName ?? "Screenshot") + " annotated") } }
                        .buttonStyle(.borderedProminent)
                }
                LastJobStatus(tool: .annotateScreenshot)
            }
        }
        .onChange(of: image) { _, _ in items = [] }
    }

    private func fit(_ s: CGSize, in box: CGSize) -> CGSize {
        let k = min(box.width / s.width, box.height / s.height, 1.5)
        return CGSize(width: s.width * k, height: s.height * k)
    }

    @MainActor
    private func export(_ image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        let renderer = ImageRenderer(content: AnnotationCanvas(image: image, items: items, size: size).frame(width: size.width, height: size.height))
        renderer.scale = 1
        return renderer.cgImage
    }
}

struct AnnotationCanvas: View {
    let image: CGImage
    let items: [Annotation]
    let size: CGSize

    var body: some View {
        Canvas { ctx, sz in
            ctx.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: sz))
            let unit = max(sz.width, sz.height) / 400
            for a in items {
                let s = CGPoint(x: a.start.x * sz.width, y: a.start.y * sz.height)
                let e = CGPoint(x: a.end.x * sz.width, y: a.end.y * sz.height)
                let rect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
                switch a.kind {
                case .arrow:
                    guard hypot(e.x - s.x, e.y - s.y) > 4 else { continue }
                    let angle = atan2(e.y - s.y, e.x - s.x)
                    let head = 7 * unit
                    var shaft = Path(); shaft.move(to: s); shaft.addLine(to: CGPoint(x: e.x - cos(angle) * head * 0.8, y: e.y - sin(angle) * head * 0.8))
                    ctx.stroke(shaft, with: .color(a.color), style: StrokeStyle(lineWidth: 2.2 * unit, lineCap: .round))
                    var tip = Path()
                    tip.move(to: e)
                    tip.addLine(to: CGPoint(x: e.x - cos(angle - 0.45) * head, y: e.y - sin(angle - 0.45) * head))
                    tip.addLine(to: CGPoint(x: e.x - cos(angle + 0.45) * head, y: e.y - sin(angle + 0.45) * head))
                    tip.closeSubpath()
                    ctx.fill(tip, with: .color(a.color))
                case .box:
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 2 * unit), with: .color(a.color), lineWidth: 2 * unit)
                case .highlight:
                    ctx.fill(Path(rect), with: .color(a.color.opacity(0.3)))
                case .text:
                    ctx.draw(Text(a.text).font(.system(size: 10 * unit, weight: .bold)).foregroundStyle(a.color), at: e)
                case .step:
                    let r = 8 * unit
                    ctx.fill(Path(ellipseIn: CGRect(x: e.x - r, y: e.y - r, width: r * 2, height: r * 2)), with: .color(a.color))
                    ctx.draw(Text("\(a.number)").font(.system(size: 10 * unit, weight: .bold)).foregroundStyle(.white), at: e)
                }
            }
        }
    }
}

// MARK: - Redact Image

struct RedactImageTool: View {
    @State private var url: URL?
    @State private var image: CGImage?
    @State private var regions: [CGRect] = []   // normalized, top-left origin
    @State private var draft: CGRect?
    @State private var style: ImageOps.RedactStyle = .pixelate
    @State private var detecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ImageSlot(url: $url, image: $image, tool: .redactImage)
            if let image {
                HStack {
                    Picker("", selection: $style) { ForEach(ImageOps.RedactStyle.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300)
                    Button("Find Faces") { addFaces(image) }
                    Button("Find Text") { addText(image) }
                    Spacer()
                    Button("Undo") { if !regions.isEmpty { regions.removeLast() } }.disabled(regions.isEmpty)
                }
                Text("Drag over anything you want to hide.").font(.caption).foregroundStyle(.secondary)
                GeometryReader { geo in
                    let k = min(geo.size.width / CGFloat(image.width), geo.size.height / CGFloat(image.height), 1.5)
                    let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
                    let preview = (try? ImageOps.redact(image, rects: pixelRects(image), style: style)) ?? image
                    ZStack(alignment: .topLeading) {
                        Image(decorative: preview, scale: 1).resizable().frame(width: size.width, height: size.height)
                        if let d = draft {
                            Rectangle().strokeBorder(Theme.brand, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: d.width * size.width, height: d.height * size.height)
                                .offset(x: d.minX * size.width, y: d.minY * size.height)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { v in
                            let a = CGPoint(x: v.startLocation.x / size.width, y: v.startLocation.y / size.height)
                            let b = CGPoint(x: v.location.x / size.width, y: v.location.y / size.height)
                            draft = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                        }
                        .onEnded { _ in if let d = draft { regions.append(d) }; draft = nil })
                    .frame(maxWidth: .infinity)
                }
                .frame(height: 520)
                HStack {
                    Spacer()
                    Button("Save") {
                        if let out = try? ImageOps.redact(image, rects: pixelRects(image), style: style) {
                            saveEdited(out, tool: .redactImage, name: (url?.baseName ?? "Image") + " redacted")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(regions.isEmpty)
                }
                LastJobStatus(tool: .redactImage)
            }
        }
        .onChange(of: image) { _, _ in regions = [] }
    }

    /// Converts normalized top-left rects to pixel bottom-left rects.
    private func pixelRects(_ image: CGImage) -> [CGRect] {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return regions.map { CGRect(x: $0.minX * w, y: (1 - $0.maxY) * h, width: $0.width * w, height: $0.height * h) }
    }

    private func addFaces(_ image: CGImage) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        for r in (try? ImageOps.faces(in: image)) ?? [] {
            regions.append(CGRect(x: r.minX / w, y: 1 - r.maxY / h, width: r.width / w, height: r.height / h))
        }
    }

    private func addText(_ image: CGImage) {
        for obs in (try? ImageOps.ocr(image)) ?? [] {
            let b = obs.boundingBox
            regions.append(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height).insetBy(dx: -0.003, dy: -0.004))
        }
    }
}

// MARK: - Color picker

enum ColorSampler {
    @MainActor
    static func sample(completion: ((NSColor) -> Void)? = nil) {
        NSColorSampler().show { color in
            guard let color = color?.usingColorSpace(.sRGB) else { return }
            ColorHistory.shared.add(color)
            Clipboard.copy(ColorFormat.hex.string(color))
            completion?(color)
        }
    }
}

@Observable
final class ColorHistory {
    static let shared = ColorHistory()
    private(set) var colors: [NSColor] = []
    func add(_ c: NSColor) {
        colors.insert(c, at: 0)
        if colors.count > 16 { colors.removeLast() }
    }
}

enum ColorFormat: String, CaseIterable, Identifiable {
    case hex, rgb, hsl, swiftUI, nsColor, css
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .swiftUI: "SwiftUI"
        case .nsColor: "NSColor"
        case .css: "CSS rgba"
        }
    }
    func string(_ c: NSColor) -> String {
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent, a = c.alphaComponent
        let R = Int((r * 255).rounded()), G = Int((g * 255).rounded()), B = Int((b * 255).rounded())
        switch self {
        case .hex: return String(format: "#%02X%02X%02X", R, G, B)
        case .rgb: return "rgb(\(R), \(G), \(B))"
        case .hsl:
            let maxV = max(r, g, b), minV = min(r, g, b), l = (maxV + minV) / 2
            var h: CGFloat = 0, s: CGFloat = 0
            if maxV != minV {
                let d = maxV - minV
                s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
                if maxV == r { h = (g - b) / d + (g < b ? 6 : 0) } else if maxV == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
                h /= 6
            }
            return "hsl(\(Int((h * 360).rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        case .swiftUI: return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
        case .nsColor: return String(format: "NSColor(srgbRed: %.3f, green: %.3f, blue: %.3f, alpha: %.2f)", r, g, b, a)
        case .css: return String(format: "rgba(%d, %d, %d, %.2f)", R, G, B, a)
        }
    }
}

struct ColorPickerTool: View {
    @State private var history = ColorHistory.shared
    @State private var selected: NSColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button { ColorSampler.sample { selected = $0 } } label: {
                    Label("Pick a Color on Screen", systemImage: "eyedropper").frame(minWidth: 200)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                Text("The HEX value is copied automatically.").font(.caption).foregroundStyle(.secondary)
            }
            if let c = selected ?? history.colors.first {
                Card {
                    HStack(alignment: .top, spacing: 18) {
                        RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: c)).frame(width: 110, height: 110)
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(ColorFormat.allCases) { f in
                                HStack {
                                    Text(f.title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                                    Text(f.string(c)).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                    Spacer()
                                    Button("Copy") { Clipboard.copy(f.string(c)) }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
            if history.colors.count > 1 {
                Text("Recent colors").font(.headline)
                HStack {
                    ForEach(Array(history.colors.enumerated()), id: \.offset) { _, c in
                        Circle().fill(Color(nsColor: c)).frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(.separator))
                            .onTapGesture { selected = c }
                    }
                }
            }
        }
    }
}
