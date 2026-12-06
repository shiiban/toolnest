import AppKit
import PDFKit
import CoreText
import UniformTypeIdentifiers

enum PDFOps {
    static func open(_ url: URL, password: String? = nil) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw ToolError("Couldn't open \(url.lastPathComponent) as a PDF.") }
        if doc.isLocked {
            guard let password, !password.isEmpty, doc.unlock(withPassword: password) else {
                throw ToolError("\(url.lastPathComponent) is password-protected. Remove the password first.")
            }
        }
        return doc
    }

    static func cgDocument(_ url: URL, password: String? = nil) throws -> CGPDFDocument {
        guard let doc = CGPDFDocument(url as CFURL) else { throw ToolError("Couldn't open \(url.lastPathComponent) as a PDF.") }
        if doc.isEncrypted, !doc.isUnlocked {
            if !doc.unlockWithPassword("") {
                guard let password, doc.unlockWithPassword(password) else {
                    throw ToolError("\(url.lastPathComponent) is password-protected. Remove the password first.")
                }
            }
        }
        return doc
    }

    static func write(_ doc: PDFDocument, to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard doc.write(to: url, withOptions: options) else { throw ToolError("Couldn't save \(url.lastPathComponent).") }
    }

    /// New document with copies of the given pages (0-based).
    static func subset(_ doc: PDFDocument, pages: [Int]) -> PDFDocument {
        let out = PDFDocument()
        for (i, index) in pages.enumerated() {
            if let page = doc.page(at: index)?.copy() as? PDFPage { out.insert(page, at: i) }
        }
        return out
    }

    static func imagePage(_ url: URL) throws -> PDFPage {
        let loaded = try ImageOps.load(url)
        // 1 image pixel = 1 point at 144 dpi feels right for photos and scans.
        let image = NSImage(cgImage: loaded.image, size: CGSize(width: loaded.size.width / 2, height: loaded.size.height / 2))
        guard let page = PDFPage(image: image) else { throw ToolError("Couldn't add \(url.lastPathComponent).") }
        return page
    }

    // MARK: Rendering (rotation baked in, "upright" coordinates, bottom-left origin)

    static func uprightSize(_ page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// Transform from PDF page space to upright space.
    static func uprightTransform(_ page: CGPDFPage) -> CGAffineTransform {
        page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: uprightSize(page)), rotate: 0, preserveAspectRatio: true)
    }

    static func drawUpright(_ page: CGPDFPage, in ctx: CGContext) {
        ctx.saveGState()
        ctx.concatenate(uprightTransform(page))
        ctx.clip(to: page.getBoxRect(.cropBox))
        ctx.drawPDFPage(page)
        ctx.restoreGState()
    }

    static func render(_ page: CGPDFPage, scale: CGFloat, background: CGColor? = .white) throws -> CGImage {
        let size = uprightSize(page)
        let w = max(1, Int(size.width * scale)), h = max(1, Int(size.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ToolError("Couldn't render the page.") }
        if let background { ctx.setFillColor(background); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        drawUpright(page, in: ctx)
        guard let image = ctx.makeImage() else { throw ToolError("Couldn't render the page.") }
        return image
    }

    static func thumbnail(_ url: URL, page index: Int, maxSide: CGFloat = 900) -> NSImage? {
        guard let doc = try? cgDocument(url), let page = doc.page(at: index + 1) else { return nil }
        let size = uprightSize(page)
        let scale = maxSide / max(size.width, size.height)
        return (try? render(page, scale: scale)).map(ImageOps.nsImage)
    }

    /// Rewrites a PDF page by page. `overlay` draws on top of a page in upright coordinates.
    /// Pages in `rasterize` are replaced by an image (used for true redaction and strong compression).
    static func rewrite(_ source: CGPDFDocument, to url: URL,
                        pages: [Int]? = nil,
                        rasterize: (Int) -> (scale: CGFloat, jpegQuality: Double?)? = { _ in nil },
                        overlay: ((Int, CGContext, CGSize) -> Void)? = nil,
                        progress: Reporter = .none) throws {
        let indices = pages ?? Array(0..<source.numberOfPages)
        guard let consumer = CGDataConsumer(url: url as CFURL) else { throw ToolError("Couldn't create \(url.lastPathComponent).") }
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw ToolError("Couldn't create \(url.lastPathComponent).") }
        for (n, index) in indices.enumerated() {
            guard let page = source.page(at: index + 1) else { continue }
            var box = CGRect(origin: .zero, size: uprightSize(page))
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            if let raster = rasterize(index) {
                var image = try render(page, scale: raster.scale, background: .white)
                if let q = raster.jpegQuality, let jpeg = jpegRoundTrip(image, quality: q) { image = jpeg }
                ctx.draw(image, in: box)
            } else {
                drawUpright(page, in: ctx)
            }
            overlay?(index, ctx, box.size)
            ctx.endPDFPage()
            progress(Double(n + 1) / Double(indices.count))
        }
        ctx.closePDF()
    }

    private static func jpegRoundTrip(_ image: CGImage, quality: Double) -> CGImage? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              let src = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Text of a PDF (embedded text, falling back to OCR for scanned pages).
    static func text(_ url: URL, ocrFallback: Bool = true, maxPages: Int = .max) throws -> String {
        let doc = try open(url)
        var parts: [String] = []
        let cg = ocrFallback ? try? cgDocument(url) : nil
        for i in 0..<min(doc.pageCount, maxPages) {
            let embedded = doc.page(at: i)?.string ?? ""
            if embedded.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 {
                parts.append(embedded)
            } else if let cg, let page = cg.page(at: i + 1), let image = try? render(page, scale: 2) {
                parts.append((try? ImageOps.text(in: image)) ?? "")
            }
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Draws text in a CGContext (used for watermarks and typed signatures).
enum TextStamp {
    static func draw(_ text: String, in ctx: CGContext, at point: CGPoint, font: NSFont, color: NSColor, angle: CGFloat = 0, centered: Bool = true) {
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.saveGState()
        ctx.translateBy(x: point.x, y: point.y)
        ctx.rotate(by: angle)
        ctx.textMatrix = .identity
        ctx.textPosition = centered ? CGPoint(x: -bounds.width / 2, y: -bounds.height / 2 - bounds.minY) : .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    static func size(_ text: String, font: NSFont) -> CGSize {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CTLineGetBoundsWithOptions(line, []).size
    }
}
