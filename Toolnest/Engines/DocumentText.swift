import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

enum DocumentText {
    /// Plain text from txt, md, rtf, docx, odt, html or PDF files.
    static func read(_ url: URL) throws -> String {
        if url.conforms(to: [.pdf]) { return try PDFOps.text(url) }
        if url.conforms(to: [.image]) { return try ImageOps.text(in: ImageOps.load(url).image) }
        if url.conforms(to: [.plainText]) || ["md", "markdown", "srt", "vtt", "txt", "csv", "json"].contains(url.pathExtension.lowercased()) {
            return try String(contentsOf: url, encoding: .utf8)
        }
        return try attributed(url).string
    }

    static func attributed(_ url: URL) throws -> NSAttributedString {
        do {
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        } catch {
            throw ToolError("Couldn't read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: Markdown → HTML (headings, emphasis, code, lists, quotes, links, images, tables, rules)

    static func markdownToHTML(_ markdown: String, title: String) -> String {
        var html: [String] = []
        var inCode = false, inList: String? = nil, paragraph: [String] = []
        var tableRows: [[String]] = []

        func flushParagraph() {
            if !paragraph.isEmpty { html.append("<p>\(inline(paragraph.joined(separator: " ")))</p>"); paragraph.removeAll() }
        }
        func closeList() { if let l = inList { html.append("</\(l)>"); inList = nil } }
        func flushTable() {
            guard !tableRows.isEmpty else { return }
            var t = "<table>"
            for (i, row) in tableRows.enumerated() {
                let tag = i == 0 ? "th" : "td"
                t += "<tr>" + row.map { "<\(tag)>\(inline($0))</\(tag)>" }.joined() + "</tr>"
            }
            html.append(t + "</table>")
            tableRows.removeAll()
        }

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph(); closeList(); flushTable()
                html.append(inCode ? "</code></pre>" : "<pre><code>")
                inCode.toggle()
                continue
            }
            if inCode { html.append(escape(line)); continue }
            if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") {
                flushParagraph(); closeList()
                let cells = trimmed.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                tableRows.append(cells)
                continue
            } else { flushTable() }
            if trimmed.isEmpty { flushParagraph(); closeList(); continue }
            if let level = trimmed.prefix(while: { $0 == "#" }).count as Int?, level > 0, level <= 6, trimmed.dropFirst(level).hasPrefix(" ") {
                flushParagraph(); closeList()
                html.append("<h\(level)>\(inline(String(trimmed.dropFirst(level + 1))))</h\(level)>")
                continue
            }
            if trimmed == "---" || trimmed == "***" { flushParagraph(); closeList(); html.append("<hr>"); continue }
            if trimmed.hasPrefix("> ") { flushParagraph(); closeList(); html.append("<blockquote>\(inline(String(trimmed.dropFirst(2))))</blockquote>"); continue }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                if inList != "ul" { closeList(); html.append("<ul>"); inList = "ul" }
                var item = String(trimmed.dropFirst(2))
                if item.hasPrefix("[ ] ") { item = "☐ " + item.dropFirst(4) }
                if item.lowercased().hasPrefix("[x] ") { item = "☑ " + item.dropFirst(4) }
                html.append("<li>\(inline(item))</li>")
                continue
            }
            if let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty,
               trimmed[trimmed.index(after: dot)...].hasPrefix(" ") {
                flushParagraph()
                if inList != "ol" { closeList(); html.append("<ol>"); inList = "ol" }
                html.append("<li>\(inline(String(trimmed[trimmed.index(dot, offsetBy: 2)...])))</li>")
                continue
            }
            closeList()
            paragraph.append(trimmed)
        }
        flushParagraph(); closeList(); flushTable()
        if inCode { html.append("</code></pre>") }

        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>
        body { font: 11pt -apple-system, "Helvetica Neue", sans-serif; line-height: 1.5; color: #1d1d1f; }
        h1 { font-size: 22pt; margin: 0 0 8pt; } h2 { font-size: 16pt; margin: 16pt 0 6pt; } h3 { font-size: 13pt; margin: 12pt 0 4pt; }
        code { font: 9.5pt "SF Mono", Menlo, monospace; background: #f2f2f4; padding: 1pt 3pt; border-radius: 3pt; }
        pre { background: #f2f2f4; padding: 8pt; border-radius: 6pt; white-space: pre-wrap; }
        pre code { background: none; padding: 0; }
        blockquote { border-left: 3pt solid #0e9f8e; margin: 8pt 0; padding: 2pt 10pt; color: #555; }
        table { border-collapse: collapse; margin: 8pt 0; } th, td { border: 0.5pt solid #ccc; padding: 4pt 8pt; text-align: left; }
        th { background: #f2f2f4; } a { color: #0b7d71; } img { max-width: 100%; } hr { border: 0; border-top: 0.5pt solid #ccc; }
        </style></head><body>
        \(html.joined(separator: "\n"))
        </body></html>
        """
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func inline(_ text: String) -> String {
        var s = escape(text)
        let rules: [(String, String)] = [
            (#"!\[([^\]]*)\]\(([^)]+)\)"#, "<img alt=\"$1\" src=\"$2\">"),
            (#"\[([^\]]+)\]\(([^)]+)\)"#, "<a href=\"$2\">$1</a>"),
            (#"`([^`]+)`"#, "<code>$1</code>"),
            (#"\*\*([^*]+)\*\*"#, "<strong>$1</strong>"),
            (#"__([^_]+)__"#, "<strong>$1</strong>"),
            (#"\*([^*]+)\*"#, "<em>$1</em>"),
            (#"(?<![A-Za-z0-9])_([^_]+)_(?![A-Za-z0-9])"#, "<em>$1</em>"),
            (#"~~([^~]+)~~"#, "<del>$1</del>"),
        ]
        for (pattern, template) in rules {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return s
    }

    // MARK: Paginated PDF output

    /// Prints an attributed string to a paginated PDF (US Letter or A4).
    @MainActor
    static func attributedToPDF(_ text: NSAttributedString, url: URL, a4: Bool = false) throws {
        let info = NSPrintInfo()
        info.paperSize = a4 ? NSSize(width: 595, height: 842) : NSSize(width: 612, height: 792)
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 60; info.rightMargin = 60
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textStorage?.setAttributedString(text)
        if let lm = view.layoutManager, let tc = view.textContainer {
            lm.ensureLayout(for: tc)
            view.frame.size.height = max(100, lm.usedRect(for: tc).height)
        }
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        guard op.run() else { throw ToolError("Couldn't create the PDF.") }
    }

    @MainActor
    static func htmlToPDF(_ html: String, url: URL, a4: Bool = false) throws {
        guard let data = html.data(using: .utf8),
              let attributed = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                             .characterEncoding: String.Encoding.utf8.rawValue],
                                                       documentAttributes: nil) else {
            throw ToolError("Couldn't lay out the document.")
        }
        try attributedToPDF(attributed, url: url, a4: a4)
    }
}

/// Loads a web page off-screen and saves it as a single tall PDF page.
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Error>?

    func render(url: URL, width: CGFloat = 1100) async throws -> Data {
        let config = WKWebViewConfiguration()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 1200), configuration: config)
        view.navigationDelegate = self
        webView = view
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            continuation = cont
            view.load(URLRequest(url: url, timeoutInterval: 45))
        }
        // Give late-loading images and fonts a moment.
        try await Task.sleep(for: .seconds(1.5))
        let measured = try? await view.evaluateJavaScript("document.documentElement.scrollHeight")
        let height = CGFloat((measured as? Double) ?? 1200)
        view.frame.size.height = max(height, 400)
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: width, height: max(height, 400))
        return try await view.pdf(configuration: pdfConfig)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume(); continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error); continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error); continuation = nil
    }
}
