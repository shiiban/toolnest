import SwiftUI

enum ToolCategory: String, CaseIterable, Identifiable, Codable {
    case video, audio, images, pdf, ai, text, files, mac, developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .images: "Images"
        case .pdf: "PDF & Docs"
        case .ai: "On-device AI"
        case .text: "Text"
        case .files: "Files"
        case .mac: "Mac"
        case .developer: "Developer"
        }
    }

    var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .images: "photo"
        case .pdf: "doc.richtext"
        case .ai: "sparkles"
        case .text: "textformat"
        case .files: "folder"
        case .mac: "macbook"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }

    var tint: Color {
        switch self {
        case .video: Theme.coral
        case .audio: Theme.violet
        case .images: Theme.amber
        case .pdf: Theme.rose
        case .ai: Theme.teal
        case .text: Theme.blue
        case .files: Theme.sand
        case .mac: Theme.slate
        case .developer: Theme.blue
        }
    }

    /// 1-based index used for the ⌘1…⌘9 shortcuts.
    var shortcutNumber: Int { (ToolCategory.allCases.firstIndex(of: self) ?? 0) + 1 }
}

enum Requirement: Hashable {
    case ffmpeg, ytdlp, appleIntelligence, internet
}

enum ToolID: String, CaseIterable, Identifiable, Codable {
    // Video
    case recordScreen, downloadVideo, compressVideo, convertVideo, trimVideo, resizeVideo, cropRotateVideo,
         changeSpeed, mergeVideos, muteVideo, replaceAudio, burnSubtitles, videoToGIF, extractFrames, mediaInfo
    // Audio
    case recordAudio, trimAudio, cleanAudio, extractAudio, convertAudio
    // Images
    case screenshot, convertImages, compressImages, resizeImages, rotateImages, removeBackground, removeMetadata,
         beautifyScreenshot, annotateScreenshot, redactImage, blurFaces, colorPicker, watermark
    // PDF & Docs
    case mergePDFs, splitPDF, organizePDF, deletePages, extractPages, compressPDF, signPDF, addPassword,
         removePassword, imagesToPDF, pdfToImages, cropPDF, searchablePDF, redactPDF, markdownToPDF, webToPDF, wordToPDF,
         scanDocument, fillForms, convertDocuments
    // AI
    case transcribe, dictation, extractText, summarize, translate, searchFiles, askDocument
    // Text
    case captureText, textToSpeech, wordCounter, caseConverter
    // Files
    case batchRename, qrCode, zipUnzip, findDuplicates, organizeDownloads, storageExplorer
    // Mac
    case keepAwake, clipboardHistory, batteryHealth, networkSpeed, diskSpeed, wifiPassword, ejectDisks, presentationMode,
         loginItems, deadPixelTest, cleanKeyboard, displayControl
    // Developer
    case jsonFormatter, base64, hashGenerator, uuidGenerator, jwtDecoder, timestampConverter, diffChecker, regexTester

    var id: String { rawValue }
    var tool: Tool { ToolCatalog.tool(self) }
}

struct Tool: Identifiable, Hashable {
    let id: ToolID
    let name: String
    let summary: String
    let category: ToolCategory
    let symbol: String
    var keywords: [String] = []
    var requirements: Set<Requirement> = []

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let haystack = ([name, summary, category.title] + keywords).joined(separator: " ").lowercased()
        return q.split(separator: " ").allSatisfy { haystack.contains($0) }
    }
}

enum ToolCatalog {
    static let all: [Tool] = [
        // MARK: Video
        Tool(id: .recordScreen, name: "Record Screen", summary: "Capture a display, window or app with sound.", category: .video, symbol: "record.circle", keywords: ["capture", "screencast"]),
        Tool(id: .downloadVideo, name: "Download Video", summary: "Save videos from YouTube, X, TikTok and more.", category: .video, symbol: "arrow.down.circle", keywords: ["youtube", "save", "subtitles"], requirements: [.ytdlp, .ffmpeg, .internet]),
        Tool(id: .compressVideo, name: "Compress Video", summary: "Shrink videos while they still look sharp.", category: .video, symbol: "arrow.down.right.and.arrow.up.left", keywords: ["smaller", "size", "reduce"], requirements: [.ffmpeg]),
        Tool(id: .convertVideo, name: "Convert Video", summary: "Change to MP4, MOV, WebM or M4V.", category: .video, symbol: "arrow.triangle.2.circlepath", keywords: ["format", "mp4", "mov", "webm"], requirements: [.ffmpeg]),
        Tool(id: .trimVideo, name: "Trim Video", summary: "Keep only the part you need.", category: .video, symbol: "timeline.selection", keywords: ["cut", "clip"], requirements: [.ffmpeg]),
        Tool(id: .resizeVideo, name: "Resize Video", summary: "Scale to 4K, 1080p, 720p or an exact size.", category: .video, symbol: "aspectratio", keywords: ["dimensions", "scale"], requirements: [.ffmpeg]),
        Tool(id: .cropRotateVideo, name: "Crop & Rotate Video", summary: "Crop to a new shape, rotate or flip.", category: .video, symbol: "crop.rotate", keywords: ["flip", "vertical", "square"], requirements: [.ffmpeg]),
        Tool(id: .changeSpeed, name: "Change Speed", summary: "Speed up or slow down, voice stays natural.", category: .video, symbol: "gauge.with.dots.needle.67percent", keywords: ["fast", "slow", "timelapse"], requirements: [.ffmpeg]),
        Tool(id: .mergeVideos, name: "Merge Videos", summary: "Join clips in the order you choose.", category: .video, symbol: "rectangle.stack.badge.plus", keywords: ["combine", "join", "concat"], requirements: [.ffmpeg]),
        Tool(id: .muteVideo, name: "Mute Video", summary: "Remove the soundtrack instantly.", category: .video, symbol: "speaker.slash", keywords: ["silent", "remove audio"], requirements: [.ffmpeg]),
        Tool(id: .replaceAudio, name: "Replace Audio", summary: "Swap in music or narration, or mix both.", category: .video, symbol: "music.note.tv", keywords: ["soundtrack", "music", "mix"], requirements: [.ffmpeg]),
        Tool(id: .burnSubtitles, name: "Burn In Subtitles", summary: "Add captions from an SRT file or a transcript.", category: .video, symbol: "captions.bubble", keywords: ["captions", "srt"], requirements: [.ffmpeg]),
        Tool(id: .videoToGIF, name: "Video to GIF", summary: "Turn a clip into a crisp animated GIF.", category: .video, symbol: "photo.stack", keywords: ["gif", "animation"], requirements: [.ffmpeg]),
        Tool(id: .extractFrames, name: "Extract Frames", summary: "Save stills from a video as PNG, JPEG or HEIC.", category: .video, symbol: "film.stack", keywords: ["still", "snapshot", "thumbnail"]),
        Tool(id: .mediaInfo, name: "Media Info", summary: "See codec, resolution, frame rate and bitrate.", category: .video, symbol: "info.circle", keywords: ["codec", "metadata", "probe"]),

        // MARK: Audio
        Tool(id: .recordAudio, name: "Record Audio", summary: "Voice notes with an automatic transcript.", category: .audio, symbol: "mic", keywords: ["voice", "memo"]),
        Tool(id: .trimAudio, name: "Trim Audio", summary: "Cut a recording down to what matters.", category: .audio, symbol: "scissors", keywords: ["cut"], requirements: [.ffmpeg]),
        Tool(id: .cleanAudio, name: "Clean Up Audio", summary: "Reduce background noise, hum and echo.", category: .audio, symbol: "wand.and.stars", keywords: ["noise", "denoise", "echo"], requirements: [.ffmpeg]),
        Tool(id: .extractAudio, name: "Extract Audio", summary: "Pull the soundtrack out of any video.", category: .audio, symbol: "waveform.badge.plus", keywords: ["mp3", "soundtrack"], requirements: [.ffmpeg]),
        Tool(id: .convertAudio, name: "Convert Audio", summary: "MP3, M4A, WAV, FLAC or AIFF.", category: .audio, symbol: "arrow.left.arrow.right", keywords: ["format", "mp3", "wav"], requirements: [.ffmpeg]),

        // MARK: Images
        Tool(id: .screenshot, name: "Screenshot", summary: "Capture an area, a window or the full screen.", category: .images, symbol: "camera.viewfinder", keywords: ["capture", "screen"]),
        Tool(id: .convertImages, name: "Convert Images", summary: "JPEG, PNG, HEIC, TIFF or WebP.", category: .images, symbol: "photo.on.rectangle.angled", keywords: ["format", "heic", "png", "jpg"]),
        Tool(id: .compressImages, name: "Compress Images", summary: "Smaller photos, no visible difference.", category: .images, symbol: "arrow.down.forward.and.arrow.up.backward", keywords: ["smaller", "size"]),
        Tool(id: .resizeImages, name: "Resize Images", summary: "By percentage, longest side or exact size.", category: .images, symbol: "arrow.up.left.and.down.right.magnifyingglass", keywords: ["scale", "dimensions"]),
        Tool(id: .rotateImages, name: "Rotate Images", summary: "Rotate or flip a whole batch at once.", category: .images, symbol: "rotate.right", keywords: ["flip", "orientation"]),
        Tool(id: .removeBackground, name: "Remove Background", summary: "Cut out the subject as a transparent PNG.", category: .images, symbol: "person.crop.rectangle", keywords: ["cutout", "transparent"]),
        Tool(id: .removeMetadata, name: "Remove Metadata", summary: "Strip location, camera and date details.", category: .images, symbol: "eye.slash", keywords: ["exif", "gps", "privacy"]),
        Tool(id: .beautifyScreenshot, name: "Beautify Screenshot", summary: "Add a backdrop, padding, corners and shadow.", category: .images, symbol: "sparkles.rectangle.stack", keywords: ["background", "pretty", "share"]),
        Tool(id: .annotateScreenshot, name: "Annotate Screenshot", summary: "Arrows, boxes, text and numbered steps.", category: .images, symbol: "pencil.tip.crop.circle", keywords: ["markup", "arrow", "draw"]),
        Tool(id: .redactImage, name: "Redact Image", summary: "Blur, pixelate or black out any area.", category: .images, symbol: "rectangle.dashed.badge.record", keywords: ["hide", "censor", "pixelate"]),
        Tool(id: .blurFaces, name: "Blur Faces", summary: "Find faces and hide them automatically.", category: .images, symbol: "face.dashed", keywords: ["privacy", "anonymize"]),
        Tool(id: .colorPicker, name: "Color Picker", summary: "Pick any color on screen, copy it as code.", category: .images, symbol: "eyedropper", keywords: ["hex", "rgb", "hsl"]),
        Tool(id: .watermark, name: "Watermark", summary: "Stamp your name on photos, PDFs and videos.", category: .images, symbol: "signature", keywords: ["logo", "copyright", "stamp"]),

        // MARK: PDF & Docs
        Tool(id: .mergePDFs, name: "Merge PDFs", summary: "Combine documents and images into one PDF.", category: .pdf, symbol: "doc.on.doc", keywords: ["combine", "join"]),
        Tool(id: .splitPDF, name: "Split PDF", summary: "Single pages or custom page ranges.", category: .pdf, symbol: "square.split.2x1", keywords: ["separate"]),
        Tool(id: .organizePDF, name: "Organize PDF", summary: "Reorder, rotate and remove pages.", category: .pdf, symbol: "square.grid.3x3.square", keywords: ["reorder", "arrange", "rotate"]),
        Tool(id: .deletePages, name: "Delete Pages", summary: "Drop the pages you don't need.", category: .pdf, symbol: "trash", keywords: ["remove"]),
        Tool(id: .extractPages, name: "Extract Pages", summary: "Save selected pages as a new PDF.", category: .pdf, symbol: "doc.badge.arrow.up", keywords: ["select", "pull"]),
        Tool(id: .compressPDF, name: "Compress PDF", summary: "Make big PDFs easy to email.", category: .pdf, symbol: "doc.zipper", keywords: ["smaller", "size"]),
        Tool(id: .signPDF, name: "Sign PDF", summary: "Draw or type a signature and place it.", category: .pdf, symbol: "signature", keywords: ["sign", "contract"]),
        Tool(id: .addPassword, name: "Add Password", summary: "Lock a PDF with a password.", category: .pdf, symbol: "lock.doc", keywords: ["encrypt", "protect"]),
        Tool(id: .removePassword, name: "Remove Password", summary: "Save an unlocked copy of your PDF.", category: .pdf, symbol: "lock.open", keywords: ["decrypt", "unlock"]),
        Tool(id: .imagesToPDF, name: "Images to PDF", summary: "Turn photos and scans into one PDF.", category: .pdf, symbol: "photo.on.rectangle", keywords: ["jpg to pdf", "scan"]),
        Tool(id: .pdfToImages, name: "PDF to Images", summary: "Export each page as PNG, JPEG or HEIC.", category: .pdf, symbol: "photo.stack.fill", keywords: ["export", "png", "jpg"]),
        Tool(id: .cropPDF, name: "Crop PDF", summary: "Trim the margins off every page.", category: .pdf, symbol: "crop", keywords: ["margins", "trim"]),
        Tool(id: .searchablePDF, name: "Make PDF Searchable", summary: "Add a text layer to scanned PDFs.", category: .pdf, symbol: "doc.text.magnifyingglass", keywords: ["ocr", "scan", "text"]),
        Tool(id: .redactPDF, name: "Redact PDF", summary: "Permanently remove names, numbers or words.", category: .pdf, symbol: "rectangle.inset.filled", keywords: ["black out", "censor", "privacy"]),
        Tool(id: .markdownToPDF, name: "Markdown to PDF", summary: "Typeset notes and READMEs as clean PDFs.", category: .pdf, symbol: "number", keywords: ["md", "readme"]),
        Tool(id: .webToPDF, name: "Web Page to PDF", summary: "Save any web page as a PDF.", category: .pdf, symbol: "safari", keywords: ["url", "website", "html"], requirements: [.internet]),
        Tool(id: .wordToPDF, name: "Word to PDF", summary: "Convert Word, RTF, ODT and text files.", category: .pdf, symbol: "doc.text", keywords: ["docx", "rtf", "odt"]),
        Tool(id: .scanDocument, name: "Scan Document", summary: "Scan pages with your iPhone into one PDF.", category: .pdf, symbol: "doc.viewfinder", keywords: ["continuity camera", "iphone", "scanner", "paper"]),
        Tool(id: .fillForms, name: "Fill & Flatten Forms", summary: "Fill in PDF forms, then lock the answers.", category: .pdf, symbol: "list.bullet.clipboard", keywords: ["form", "fields", "flatten", "fill"]),
        Tool(id: .convertDocuments, name: "Convert Documents", summary: "Word, RTF, ODT, HTML, text and PDF.", category: .pdf, symbol: "arrow.left.arrow.right.square", keywords: ["docx", "rtf", "odt", "html", "txt", "format"]),

        // MARK: On-device AI
        Tool(id: .transcribe, name: "Transcribe", summary: "Speech to text or subtitles, fully offline.", category: .ai, symbol: "text.bubble", keywords: ["speech", "srt", "captions"]),
        Tool(id: .dictation, name: "Dictation", summary: "Hold a key, speak, and text appears anywhere.", category: .ai, symbol: "mic.badge.plus", keywords: ["voice", "type", "speak"]),
        Tool(id: .extractText, name: "Extract Text", summary: "Read the text in images and scanned PDFs.", category: .ai, symbol: "text.viewfinder", keywords: ["ocr", "copy text"]),
        Tool(id: .summarize, name: "Summarize", summary: "Key points from long text, on your Mac.", category: .ai, symbol: "list.bullet.rectangle", keywords: ["tldr", "summary"], requirements: [.appleIntelligence]),
        Tool(id: .translate, name: "Translate", summary: "Text, documents and subtitles, offline.", category: .ai, symbol: "character.bubble", keywords: ["language", "srt"]),
        Tool(id: .searchFiles, name: "Search Files", summary: "Find documents and photos by what they mean.", category: .ai, symbol: "magnifyingglass.circle", keywords: ["semantic", "find"]),
        Tool(id: .askDocument, name: "Ask a Document", summary: "Ask questions, get answers with sources.", category: .ai, symbol: "questionmark.bubble", keywords: ["chat", "pdf", "question", "answer", "q&a"], requirements: [.appleIntelligence]),

        // MARK: Text
        Tool(id: .captureText, name: "Capture Text", summary: "Select part of the screen, copy its text.", category: .text, symbol: "text.cursor", keywords: ["ocr", "screen"]),
        Tool(id: .textToSpeech, name: "Text to Speech", summary: "Turn text and documents into spoken audio.", category: .text, symbol: "speaker.wave.2", keywords: ["read aloud", "voice"]),
        Tool(id: .wordCounter, name: "Word Counter", summary: "Words, characters, sentences, reading time.", category: .text, symbol: "number.square", keywords: ["count", "characters"]),
        Tool(id: .caseConverter, name: "Case Converter", summary: "UPPER, lower, Title, camel, snake, kebab.", category: .text, symbol: "textformat.abc", keywords: ["uppercase", "lowercase"]),

        // MARK: Files
        Tool(id: .batchRename, name: "Batch Rename", summary: "Rename many files with clear rules.", category: .files, symbol: "pencil.line", keywords: ["rename", "numbering"]),
        Tool(id: .qrCode, name: "QR Code", summary: "Make codes for links and Wi-Fi, or read them.", category: .files, symbol: "qrcode", keywords: ["scan", "barcode"]),
        Tool(id: .zipUnzip, name: "Zip & Unzip", summary: "Open ZIP, RAR, 7z and TAR, create ZIPs.", category: .files, symbol: "archivebox", keywords: ["archive", "compress", "extract"]),
        Tool(id: .findDuplicates, name: "Find Duplicates", summary: "Spot identical files and clear the extras.", category: .files, symbol: "doc.on.doc.fill", keywords: ["duplicate", "clean"]),
        Tool(id: .organizeDownloads, name: "Organize Downloads", summary: "Sort loose files into folders, with undo.", category: .files, symbol: "tray.2", keywords: ["tidy", "clean up", "sort", "downloads"]),
        Tool(id: .storageExplorer, name: "Storage Explorer", summary: "See which folders and files use the most space.", category: .files, symbol: "chart.bar.doc.horizontal", keywords: ["disk space", "size", "large files", "free up"]),

        // MARK: Mac
        Tool(id: .keepAwake, name: "Keep Awake", summary: "Stop your Mac from sleeping for a while.", category: .mac, symbol: "cup.and.saucer", keywords: ["caffeinate", "sleep"]),
        Tool(id: .clipboardHistory, name: "Clipboard History", summary: "Search everything you've copied. ⌃⌥V", category: .mac, symbol: "list.clipboard", keywords: ["paste", "copy"]),
        Tool(id: .batteryHealth, name: "Battery Health", summary: "Capacity, cycle count and charger details.", category: .mac, symbol: "battery.75percent", keywords: ["cycles", "charger"]),
        Tool(id: .networkSpeed, name: "Network Speed Test", summary: "Download, upload and responsiveness.", category: .mac, symbol: "speedometer", keywords: ["internet", "wifi", "bandwidth"], requirements: [.internet]),
        Tool(id: .diskSpeed, name: "Disk Speed Test", summary: "Read and write speed of any drive.", category: .mac, symbol: "internaldrive", keywords: ["ssd", "benchmark"]),
        Tool(id: .wifiPassword, name: "Wi-Fi Password & QR", summary: "Reveal a saved password, share a join code.", category: .mac, symbol: "wifi", keywords: ["network", "share"]),
        Tool(id: .ejectDisks, name: "Eject All Disks", summary: "Safely eject every external drive at once.", category: .mac, symbol: "eject", keywords: ["unmount", "usb"]),
        Tool(id: .presentationMode, name: "Presentation Mode", summary: "Hide desktop clutter before you share.", category: .mac, symbol: "rectangle.on.rectangle", keywords: ["screen share", "meeting", "zoom"]),
        Tool(id: .loginItems, name: "Login & Background Items", summary: "See what starts automatically with your Mac.", category: .mac, symbol: "person.badge.clock", keywords: ["startup", "launch agents", "daemons"]),
        Tool(id: .deadPixelTest, name: "Dead Pixel Test", summary: "Full-screen colors to spot stuck pixels.", category: .mac, symbol: "square.grid.3x3.fill", keywords: ["display", "screen", "pixels"]),
        Tool(id: .cleanKeyboard, name: "Clean Keyboard", summary: "Lock keys and clicks while you wipe them.", category: .mac, symbol: "keyboard", keywords: ["lock", "cleaning", "trackpad"]),
        Tool(id: .displayControl, name: "Display Control", summary: "Switch resolution and refresh rate.", category: .mac, symbol: "display", keywords: ["resolution", "hz", "monitor", "scaling"]),

        // MARK: Developer
        Tool(id: .jsonFormatter, name: "JSON Formatter", summary: "Pretty-print, minify and validate JSON.", category: .developer, symbol: "curlybraces", keywords: ["json", "beautify", "validate", "lint"]),
        Tool(id: .base64, name: "Base64", summary: "Encode and decode text or files.", category: .developer, symbol: "character.textbox", keywords: ["encode", "decode", "base64url"]),
        Tool(id: .hashGenerator, name: "Hash Generator", summary: "MD5, SHA-1, SHA-256 and SHA-512 of text or files.", category: .developer, symbol: "number", keywords: ["checksum", "sha256", "md5", "verify"]),
        Tool(id: .uuidGenerator, name: "UUID Generator", summary: "Make random v4 UUIDs in bulk.", category: .developer, symbol: "dice", keywords: ["guid", "id", "random"]),
        Tool(id: .jwtDecoder, name: "JWT Decoder", summary: "Read a token's header, claims and expiry.", category: .developer, symbol: "key.horizontal", keywords: ["token", "jwt", "auth", "bearer"]),
        Tool(id: .timestampConverter, name: "Timestamp Converter", summary: "Unix time ↔ ISO 8601 and local time.", category: .developer, symbol: "clock.arrow.2.circlepath", keywords: ["epoch", "unix", "date", "iso"]),
        Tool(id: .diffChecker, name: "Diff Checker", summary: "Compare two texts line by line.", category: .developer, symbol: "plusminus", keywords: ["compare", "difference", "changes"]),
        Tool(id: .regexTester, name: "Regex Tester", summary: "Try patterns with live matches and groups.", category: .developer, symbol: "asterisk", keywords: ["regular expression", "pattern", "match", "replace"]),
    ]

    private static let byID: [ToolID: Tool] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func tool(_ id: ToolID) -> Tool { byID[id]! }

    static func tools(in category: ToolCategory) -> [Tool] { all.filter { $0.category == category } }

    static func search(_ query: String) -> [Tool] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        let lower = q.lowercased()
        return all.filter { $0.matches(q) }.sorted { a, b in
            let aPrefix = a.name.lowercased().hasPrefix(lower)
            let bPrefix = b.name.lowercased().hasPrefix(lower)
            if aPrefix != bPrefix { return aPrefix }
            return a.name < b.name
        }
    }
}
