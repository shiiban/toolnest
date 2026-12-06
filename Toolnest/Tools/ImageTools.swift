import SwiftUI
import UniformTypeIdentifiers
import PDFKit

struct ConvertImagesTool: View {
    @State private var format: ImageOps.OutputFormat = .jpeg
    @State private var quality = 0.85

    var body: some View {
        let format = self.format, quality = self.quality
        BatchTool(tool: .convertImages, types: [.image], actionTitle: "Convert") {
            Picker("Format", selection: $format) {
                ForEach(ImageOps.OutputFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if format.isLossy {
                Slider(value: $quality, in: 0.4...1) { Text("Quality") } minimumValueLabel: { Text("Smaller") } maximumValueLabel: { Text("Best") }
            }
        } each: { url, out, _ in
            let img = try ImageOps.load(url)
            try await ImageOps.save(img.image, to: out.file(for: url, ext: format.ext), type: format.type,
                                    quality: format.isLossy ? quality : nil, metadata: img.properties)
        }
    }
}

struct CompressImagesTool: View {
    @State private var level = 1
    @State private var maxSide = 0
    private let levels = [("Light", 0.85), ("Balanced", 0.7), ("Strong", 0.5)]

    var body: some View {
        let q = levels[level].1, maxSide = self.maxSide
        BatchTool(tool: .compressImages, types: [.image], actionTitle: "Compress",
                  note: "PNGs are saved as JPEG unless they have transparency, which stays as PNG.") {
            Picker("Compression", selection: $level) {
                ForEach(levels.indices, id: \.self) { Text(levels[$0].0).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Also limit size", selection: $maxSide) {
                Text("Keep dimensions").tag(0)
                Text("4K (3840 px)").tag(3840)
                Text("2560 px").tag(2560)
                Text("1920 px").tag(1920)
                Text("1280 px").tag(1280)
            }
        } each: { url, out, _ in
            let img = try ImageOps.load(url)
            var cg = img.image
            if maxSide > 0, max(cg.width, cg.height) > maxSide {
                let s = Double(maxSide) / Double(max(cg.width, cg.height))
                cg = try ImageOps.resize(cg, to: CGSize(width: Double(cg.width) * s, height: Double(cg.height) * s))
            }
            let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo)
            let keepHEIC = img.type == .heic
            let (type, ext): (UTType, String) = hasAlpha && img.type == .png ? (.png, "png") : keepHEIC ? (.heic, "heic") : (.jpeg, "jpg")
            let dest = out.file(for: url, ext: ext)
            try ImageOps.write(cg, to: dest, type: type, quality: type == .png ? nil : q, metadata: img.properties)
            // Never hand back a bigger file than the original.
            if dest.fileSize >= url.fileSize, dest.pathExtension.lowercased() == url.pathExtension.lowercased() {
                try FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: url, to: dest)
            }
        }
    }
}

struct ResizeImagesTool: View {
    enum Mode: String, CaseIterable, Identifiable { case percent, longest, exact; var id: String { rawValue } }
    @State private var mode: Mode = .percent
    @State private var percent = 50.0
    @State private var longest = 1920
    @State private var width = 1200
    @State private var height = 800
    @State private var keepAspect = true

    var body: some View {
        let mode = self.mode, percent = self.percent, longest = self.longest, width = self.width, height = self.height, keepAspect = self.keepAspect
        BatchTool(tool: .resizeImages, types: [.image], actionTitle: "Resize") {
            Picker("Resize by", selection: $mode) {
                Text("Percentage").tag(Mode.percent)
                Text("Longest side").tag(Mode.longest)
                Text("Exact size").tag(Mode.exact)
            }
            .pickerStyle(.segmented)
            switch mode {
            case .percent:
                HStack { Slider(value: $percent, in: 5...200, step: 5); Text("\(Int(percent))%").monospacedDigit().frame(width: 50) }
            case .longest:
                TextField("Longest side (px)", value: $longest, format: .number)
            case .exact:
                TextField("Width (px)", value: $width, format: .number)
                TextField("Height (px)", value: $height, format: .number)
                Toggle("Fit inside without stretching", isOn: $keepAspect)
            }
        } each: { url, out, _ in
            let img = try ImageOps.load(url)
            let w = Double(img.image.width), h = Double(img.image.height)
            let size: CGSize
            switch mode {
            case .percent: size = CGSize(width: w * percent / 100, height: h * percent / 100)
            case .longest:
                let s = Double(longest) / max(w, h)
                size = CGSize(width: w * s, height: h * s)
            case .exact:
                if keepAspect {
                    let s = min(Double(width) / w, Double(height) / h)
                    size = CGSize(width: w * s, height: h * s)
                } else {
                    size = CGSize(width: width, height: height)
                }
            }
            let resized = try ImageOps.resize(img.image, to: size)
            let type = ImageOps.canWrite(img.type) ? img.type : .png
            try ImageOps.write(resized, to: out.file(for: url, ext: type.preferredFilenameExtension ?? "png"), type: type, quality: 0.9, metadata: img.properties)
        }
    }
}

struct RotateImagesTool: View {
    @State private var degrees = 90
    @State private var flipH = false
    @State private var flipV = false

    var body: some View {
        let degrees = self.degrees, flipH = self.flipH, flipV = self.flipV
        BatchTool(tool: .rotateImages, types: [.image], actionTitle: "Rotate") {
            Picker("Rotate", selection: $degrees) {
                Text("None").tag(0)
                Text("90° right").tag(90)
                Text("180°").tag(180)
                Text("90° left").tag(270)
            }
            .pickerStyle(.segmented)
            Toggle("Flip horizontally", isOn: $flipH)
            Toggle("Flip vertically", isOn: $flipV)
        } each: { url, out, _ in
            let img = try ImageOps.load(url)
            let result = try ImageOps.transform(img.image, degrees: degrees, flipHorizontal: flipH, flipVertical: flipV)
            let type = ImageOps.canWrite(img.type) ? img.type : .png
            try ImageOps.write(result, to: out.file(for: url, ext: type.preferredFilenameExtension ?? "png"), type: type, quality: 0.92, metadata: img.properties)
        }
    }
}

struct RemoveBackgroundTool: View {
    @State private var background = 0
    @State private var color = Color.white
    @State private var crop = false
    @State private var preview: NSImage?
    @State private var previewError: String?
    @State private var files: [URL] = []

    var body: some View {
        let background = self.background, crop = self.crop
        let cgColor = NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? .white
        VStack(alignment: .leading, spacing: 16) {
            BatchTool(tool: .removeBackground, types: [.image], actionTitle: "Remove Background") {
                Picker("Background", selection: $background) {
                    Text("Transparent").tag(0)
                    Text("Solid color").tag(1)
                }
                .pickerStyle(.segmented)
                if background == 1 { ColorPicker("Color", selection: $color, supportsOpacity: false) }
                Toggle("Crop to the subject", isOn: $crop)
            } each: { url, out, _ in
                let img = try ImageOps.load(url)
                var cut = try ImageOps.removeBackground(img.image)
                if crop {
                    // Trim to the non-transparent area.
                    let alphaBounds = try alphaBoundingBox(ImageOps.render(cut))
                    cut = cut.cropped(to: alphaBounds)
                }
                if background == 1 {
                    cut = cut.composited(over: CIImage(color: CIColor(cgColor: cgColor)).cropped(to: cut.extent))
                    try ImageOps.write(ImageOps.render(cut), to: out.file(for: url, ext: "jpg"), type: .jpeg, quality: 0.92)
                } else {
                    try ImageOps.write(ImageOps.render(cut), to: out.file(for: url, suffix: "cutout", ext: "png"), type: .png)
                }
            }
        }
    }
}

/// Bounding box of pixels with alpha > 0, in Core Image (bottom-left) coordinates.
func alphaBoundingBox(_ image: CGImage) throws -> CGRect {
    let w = image.width, h = image.height
    let full = CGRect(x: 0, y: 0, width: w, height: h)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return full }
    ctx.draw(image, in: full)
    guard let raw = ctx.data else { return full }
    let data = raw.bindMemory(to: UInt8.self, capacity: w * h)
    let stride = ctx.bytesPerRow
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h {
        for x in 0..<w where data[y * stride + x] > 8 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
    }
    guard maxX >= minX else { return full }
    // Bitmap rows start at the top; flip to bottom-left origin.
    return CGRect(x: minX, y: h - maxY - 1, width: maxX - minX + 1, height: maxY - minY + 1)
}

struct RemoveMetadataTool: View {
    var body: some View {
        BatchTool(tool: .removeMetadata, types: [.image, .pdf, .movie, .audio], actionTitle: "Remove Metadata",
                  note: "Removes location, camera, author and date details. Videos and audio need FFmpeg.") {
            EmptyView()
        } each: { url, out, progress in
            let dest = out.file(for: url)
            if url.conforms(to: [.image]) {
                let img = try ImageOps.load(url)
                let type = ImageOps.canWrite(img.type) ? img.type : .png
                // Keep only color profile info; drop EXIF, GPS, IPTC, TIFF, maker notes.
                var keep: [CFString: Any] = [:]
                if let profile = img.properties[kCGImagePropertyProfileName] { keep[kCGImagePropertyProfileName] = profile }
                try ImageOps.write(img.image, to: out.file(for: url, ext: type.preferredFilenameExtension ?? "png"), type: type, quality: 0.95, metadata: keep)
            } else if url.conforms(to: [.pdf]) {
                let doc = try PDFOps.open(url)
                doc.documentAttributes = [:]
                try PDFOps.write(doc, to: dest)
            } else {
                let duration = await FFmpeg.duration(of: url)
                try await FFmpeg.run(["-i", url.path, "-map", "0", "-map_metadata", "-1", "-map_chapters", "-1", "-c", "copy", dest.path],
                                     duration: duration, progress: progress)
            }
        }
    }
}

struct BlurFacesTool: View {
    @State private var style: ImageOps.RedactStyle = .blur
    var body: some View {
        let style = self.style
        BatchTool(tool: .blurFaces, types: [.image], actionTitle: "Hide Faces") {
            Picker("Style", selection: $style) {
                ForEach(ImageOps.RedactStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        } each: { url, out, _ in
            let img = try ImageOps.load(url)
            let faces = try ImageOps.faces(in: img.image)
            let result = faces.isEmpty ? img.image : try ImageOps.redact(img.image, rects: faces, style: style, strength: 1.4)
            let type = ImageOps.canWrite(img.type) ? img.type : .png
            try ImageOps.write(result, to: out.file(for: url, suffix: "faces hidden", ext: type.preferredFilenameExtension ?? "png"), type: type, quality: 0.92)
        }
    }
}

struct WatermarkTool: View {
    enum Position: String, CaseIterable, Identifiable {
        case bottomRight, bottomLeft, topRight, topLeft, center, tiled
        var id: String { rawValue }
        var title: String {
            switch self {
            case .bottomRight: "Bottom right"
            case .bottomLeft: "Bottom left"
            case .topRight: "Top right"
            case .topLeft: "Top left"
            case .center: "Center"
            case .tiled: "Tiled"
            }
        }
    }
    @State private var text = "© \(Calendar.current.component(.year, from: Date()))"
    @State private var position: Position = .bottomRight
    @State private var opacity = 0.5
    @State private var size = 0.04
    @State private var color = Color.white

    var body: some View {
        let text = self.text, position = self.position, opacity = self.opacity, size = self.size
        let nsColor = (NSColor(color).usingColorSpace(.sRGB) ?? .white).withAlphaComponent(opacity)
        BatchTool(tool: .watermark, types: [.image, .pdf, .movie], actionTitle: "Add Watermark", canRun: !text.isEmpty,
                  note: "Works on photos, PDFs and videos (videos need FFmpeg).") {
            TextField("Text", text: $text)
            Picker("Position", selection: $position) {
                ForEach(Position.allCases) { Text($0.title).tag($0) }
            }
            ColorPicker("Color", selection: $color, supportsOpacity: false)
            HStack { Text("Opacity"); Slider(value: $opacity, in: 0.1...1) }
            HStack { Text("Size"); Slider(value: $size, in: 0.015...0.12) }
        } each: { url, out, progress in
            if url.conforms(to: [.image]) {
                let img = try ImageOps.load(url)
                let result = try Self.stamp(img.image, text: text, position: position, size: size, color: nsColor)
                let type = ImageOps.canWrite(img.type) ? img.type : .png
                try ImageOps.write(result, to: out.file(for: url, ext: type.preferredFilenameExtension ?? "png"), type: type, quality: 0.92, metadata: img.properties)
            } else if url.conforms(to: [.pdf]) {
                let src = try PDFOps.cgDocument(url)
                try PDFOps.rewrite(src, to: out.file(for: url), overlay: { _, ctx, pageSize in
                    Self.drawText(text, in: ctx, canvas: pageSize, position: position, size: size, color: nsColor)
                }, progress: progress)
            } else {
                let duration = await FFmpeg.duration(of: url)
                let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ":", with: "\\:").replacingOccurrences(of: "'", with: "\u{2019}")
                let (x, y): (String, String) = switch position {
                case .bottomRight, .tiled: ("w-tw-h*0.03", "h-th-h*0.03")
                case .bottomLeft: ("h*0.03", "h-th-h*0.03")
                case .topRight: ("w-tw-h*0.03", "h*0.03")
                case .topLeft: ("h*0.03", "h*0.03")
                case .center: ("(w-tw)/2", "(h-th)/2")
                }
                let rgb = nsColor.usingColorSpace(.sRGB) ?? .white
                let hex = String(format: "0x%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
                let font = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
                let filter = "drawtext=fontfile='\(FFmpeg.filterPath(font))':text='\(escaped)':fontcolor=\(hex)@\(String(format: "%.2f", opacity)):fontsize=h*\(String(format: "%.3f", size)):x=\(x):y=\(y):shadowcolor=black@0.3:shadowx=2:shadowy=2"
                try await FFmpeg.run(["-i", url.path, "-vf", filter, "-c:v", "libx264", "-crf", "20", "-preset", "medium", "-pix_fmt", "yuv420p", "-c:a", "copy", out.file(for: url, ext: "mp4").path],
                                     duration: duration, progress: progress)
            }
        }
    }

    static func stamp(_ image: CGImage, text: String, position: Position, size: Double, color: NSColor) throws -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ToolError("Couldn't draw the watermark.")
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        drawText(text, in: ctx, canvas: CGSize(width: w, height: h), position: position, size: size, color: color)
        guard let out = ctx.makeImage() else { throw ToolError("Couldn't draw the watermark.") }
        return out
    }

    static func drawText(_ text: String, in ctx: CGContext, canvas: CGSize, position: Position, size: Double, color: NSColor) {
        let fontSize = max(10, min(canvas.width, canvas.height) * size * 1.6)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let textSize = TextStamp.size(text, font: font)
        let margin = min(canvas.width, canvas.height) * 0.04
        ctx.setShadow(offset: CGSize(width: 0, height: -fontSize * 0.05), blur: fontSize * 0.15, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        func at(_ p: CGPoint, angle: CGFloat = 0) { TextStamp.draw(text, in: ctx, at: p, font: font, color: color, angle: angle) }
        let halfW = textSize.width / 2 + margin, halfH = textSize.height / 2 + margin
        switch position {
        case .bottomRight: at(CGPoint(x: canvas.width - halfW, y: halfH))
        case .bottomLeft: at(CGPoint(x: halfW, y: halfH))
        case .topRight: at(CGPoint(x: canvas.width - halfW, y: canvas.height - halfH))
        case .topLeft: at(CGPoint(x: halfW, y: canvas.height - halfH))
        case .center: at(CGPoint(x: canvas.width / 2, y: canvas.height / 2))
        case .tiled:
            let stepX = textSize.width * 1.8, stepY = textSize.height * 4
            var y: CGFloat = 0, row = 0
            while y < canvas.height + stepY {
                var x: CGFloat = row % 2 == 0 ? 0 : stepX / 2
                while x < canvas.width + stepX { at(CGPoint(x: x, y: y), angle: .pi / 8); x += stepX }
                y += stepY; row += 1
            }
        }
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
    }
}
