import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ImageOps {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    struct Loaded {
        let image: CGImage
        let properties: [CFString: Any]
        let type: UTType
        var size: CGSize { CGSize(width: image.width, height: image.height) }
    }

    /// Loads an image at full size with its EXIF orientation applied.
    static func load(_ url: URL) throws -> Loaded {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ToolError("Couldn't open \(url.lastPathComponent).") }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw ToolError("Couldn't read \(url.lastPathComponent).") }
        let typeID = CGImageSourceGetType(src) as String? ?? UTType.png.identifier
        return Loaded(image: image, properties: props, type: UTType(typeID) ?? .png)
    }

    static func nsImage(_ cg: CGImage) -> NSImage { NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height)) }

    static func canWrite(_ type: UTType) -> Bool {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return ids.contains(type.identifier)
    }

    /// Writes an image. Pass `keepMetadata` to carry over EXIF/GPS (orientation is reset since pixels are already upright).
    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double? = nil, metadata: [CFString: Any]? = nil) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac can't save \(type.preferredFilenameExtension?.uppercased() ?? "that format") images.")
        }
        var props: [CFString: Any] = metadata ?? [:]
        props[kCGImagePropertyOrientation] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ToolError("Couldn't save \(url.lastPathComponent).") }
    }

    /// Saves via ImageIO, or FFmpeg for formats ImageIO can't write (WebP on some systems).
    static func save(_ image: CGImage, to url: URL, type: UTType, quality: Double?, metadata: [CFString: Any]?) async throws {
        if canWrite(type) {
            try write(image, to: url, type: type, quality: quality, metadata: metadata)
        } else if type == .webP {
            let tmp = Temp.file(ext: "png")
            try write(image, to: tmp, type: .png)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let q = Int(((quality ?? 0.85) * 100).rounded())
            try await FFmpeg.run(["-i", tmp.path, "-c:v", "libwebp", "-quality", "\(q)", url.path])
        } else {
            throw ToolError("This Mac can't save that format.")
        }
    }

    static func resize(_ image: CGImage, to size: CGSize) throws -> CGImage {
        let w = max(1, Int(size.width.rounded())), h = max(1, Int(size.height.rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ToolError("Couldn't resize the image.") }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw ToolError("Couldn't resize the image.") }
        return out
    }

    /// Rotates by a multiple of 90° and optionally flips.
    static func transform(_ image: CGImage, degrees: Int, flipHorizontal: Bool = false, flipVertical: Bool = false) throws -> CGImage {
        var ci = CIImage(cgImage: image)
        if flipHorizontal { ci = ci.oriented(.upMirrored) }
        if flipVertical { ci = ci.oriented(.downMirrored) }
        switch ((degrees % 360) + 360) % 360 {
        case 90: ci = ci.oriented(.right)
        case 180: ci = ci.oriented(.down)
        case 270: ci = ci.oriented(.left)
        default: break
        }
        return try render(ci)
    }

    static func render(_ ci: CIImage) throws -> CGImage {
        let extent = ci.extent.integral
        guard let cg = context.createCGImage(ci, from: extent) else { throw ToolError("Couldn't render the image.") }
        return cg
    }

    // MARK: Vision

    /// Cuts out the main subject. Returns an image with a transparent background.
    static func removeBackground(_ image: CGImage) throws -> CIImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ToolError("Couldn't find a clear subject in this image.")
        }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        return CIImage(cvPixelBuffer: buffer)
    }

    static func faces(in image: CGImage) throws -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).map { obs in
            // Vision uses a bottom-left origin, like Core Image.
            let r = VNImageRectForNormalizedRect(obs.boundingBox, Int(w), Int(h))
            return r.insetBy(dx: -r.width * 0.15, dy: -r.height * 0.2)
        }
    }

    enum RedactStyle: String, CaseIterable, Identifiable {
        case blur, pixelate, black
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// Hides rectangles (bottom-left origin, pixel units) and returns the result.
    static func redact(_ image: CGImage, rects: [CGRect], style: RedactStyle, strength: Double = 1) throws -> CGImage {
        let base = CIImage(cgImage: image)
        let longest = Double(max(image.width, image.height))
        var output = base
        for rect in rects {
            let r = rect.intersection(base.extent)
            guard !r.isNull, r.width > 1, r.height > 1 else { continue }
            let patch: CIImage
            switch style {
            case .blur:
                let sigma = max(8, Double(max(r.width, r.height)) * 0.12 * strength)
                // Pixelate first so the blur can't be reversed, then blur for a soft look.
                patch = base.clampedToExtent()
                    .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(6, longest / 120), kCIInputCenterKey: CIVector(x: r.minX, y: r.minY)])
                    .applyingGaussianBlur(sigma: sigma)
                    .cropped(to: r)
            case .pixelate:
                let scale = max(8, Double(max(r.width, r.height)) / 10 * strength)
                patch = base.clampedToExtent()
                    .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale, kCIInputCenterKey: CIVector(x: r.minX, y: r.minY)])
                    .cropped(to: r)
            case .black:
                patch = CIImage(color: .black).cropped(to: r)
            }
            output = patch.composited(over: output)
        }
        return try render(output.cropped(to: base.extent))
    }

    static func ocr(_ image: CGImage, languages: [String]? = nil) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if let languages { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request.results ?? []
    }

    /// Recognized text in reading order.
    static func text(in image: CGImage) throws -> String {
        let observations = try ocr(image)
        let sorted = observations.sorted { a, b in
            if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01 { return a.boundingBox.midY > b.boundingBox.midY }
            return a.boundingBox.minX < b.boundingBox.minX
        }
        return sorted.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func classify(_ image: CGImage) -> [String] {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).filter { $0.confidence > 0.3 }.prefix(10).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }

    static func barcodes(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    static func qrCode(_ text: String, size: CGFloat = 1024, correction: String = "M") throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = correction
        guard let output = filter.outputImage else { throw ToolError("Couldn't make the QR code.") }
        let scale = size / output.extent.width
        let scaled = output.samplingNearest().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return try render(scaled)
    }

    /// Output format choices shared by image tools.
    enum OutputFormat: String, CaseIterable, Identifiable {
        case jpeg, png, heic, tiff, webp
        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var type: UTType {
            switch self {
            case .jpeg: .jpeg
            case .png: .png
            case .heic: .heic
            case .tiff: .tiff
            case .webp: .webP
            }
        }
        var ext: String { self == .jpeg ? "jpg" : rawValue }
        var isLossy: Bool { self == .jpeg || self == .heic || self == .webp }
    }
}
