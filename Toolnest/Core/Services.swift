import AppKit

/// Finder right-click › Services (Quick Actions) handlers declared in Toolnest-Info.plist.
final class ServiceProvider: NSObject {
    private func urls(from pboard: NSPasteboard) -> [URL] {
        (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    @objc func openFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = urls(from: pboard)
        Task { @MainActor in AppState.shared.handleIncoming(files) }
    }

    @objc func compressFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = urls(from: pboard)
        guard let first = files.first else { return }
        let tool: ToolID = first.conforms(to: [.movie]) ? .compressVideo : first.conforms(to: [.pdf]) ? .compressPDF : .compressImages
        Task { @MainActor in AppState.shared.open(tool, files: files) }
    }

    @objc func removeBackground(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = urls(from: pboard)
        Task { @MainActor in AppState.shared.open(.removeBackground, files: files) }
    }
}
