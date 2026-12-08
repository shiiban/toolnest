import SwiftUI
import UniformTypeIdentifiers

// MARK: - Organize Downloads

enum Organizer {
    enum Mode: String, CaseIterable, Identifiable {
        case kind, month
        var id: String { rawValue }
        var title: String { self == .kind ? "By kind" : "By month" }
    }

    static let kindFolders = ["Images", "Videos", "Audio", "PDFs", "Documents", "Archives", "Installers", "Other"]

    struct Move: Identifiable, Codable, Hashable {
        var id: String { from }
        let from: String
        let to: String
    }

    static func kind(of url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["dmg", "pkg", "mpkg", "iso"].contains(ext) { return "Installers" }
        if ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"].contains(ext) { return "Archives" }
        if ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt", "ods", "odp",
            "txt", "rtf", "rtfd", "md", "csv", "json", "epub"].contains(ext) { return "Documents" }
        let type = UTType(filenameExtension: ext)
        if type?.conforms(to: .pdf) == true { return "PDFs" }
        if type?.conforms(to: .image) == true { return "Images" }
        if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { return "Videos" }
        if type?.conforms(to: .audio) == true { return "Audio" }
        if type?.conforms(to: .text) == true || type?.conforms(to: .presentation) == true || type?.conforms(to: .spreadsheet) == true { return "Documents" }
        if type?.conforms(to: .archive) == true { return "Archives" }
        return "Other"
    }

    /// Files directly in `folder` and where each would go. Folders, hidden files and unfinished downloads stay put.
    static func plan(_ folder: URL, mode: Mode) -> [Move] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let month = DateFormatter()
        month.dateFormat = "yyyy-MM"
        var moves: [Move] = []
        for url in items {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true && values?.isPackage != true { continue }
            if ["download", "crdownload", "part", "partial"].contains(url.pathExtension.lowercased()) { continue }
            let sub: String
            switch mode {
            case .kind: sub = kind(of: url)
            case .month: sub = month.string(from: values?.addedToDirectoryDate ?? values?.contentModificationDate ?? Date())
            }
            moves.append(Move(from: url.path, to: folder.appendingPathComponent(sub).appendingPathComponent(url.lastPathComponent).path))
        }
        return moves.sorted { ($0.to, $0.from) < ($1.to, $1.from) }
    }

    static var undoLog: URL { AppSupport.directory.appendingPathComponent("organize-undo.json") }

    /// Moves files, never overwriting; returns the moves that happened and writes them to the undo log.
    static func apply(_ moves: [Move]) -> (done: [Move], failed: Int) {
        let fm = FileManager.default
        var done: [Move] = [], failed = 0
        for move in moves {
            let dest = URL(fileURLWithPath: move.to)
            do {
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let target = uniqueURL(dest)
                try fm.moveItem(at: URL(fileURLWithPath: move.from), to: target)
                done.append(Move(from: move.from, to: target.path))
            } catch {
                failed += 1
            }
        }
        if let data = try? JSONEncoder().encode(done) { try? data.write(to: undoLog) }
        return (done, failed)
    }

    static var lastRun: [Move] {
        guard let data = try? Data(contentsOf: undoLog) else { return [] }
        return (try? JSONDecoder().decode([Move].self, from: data)) ?? []
    }

    /// Moves files back to where they were. Skips any whose original spot has been taken since.
    static func undo() -> (restored: Int, skipped: Int) {
        let fm = FileManager.default
        var restored = 0, skipped = 0
        for move in lastRun.reversed() {
            let original = URL(fileURLWithPath: move.from)
            guard fm.fileExists(atPath: move.to), !fm.fileExists(atPath: move.from) else { skipped += 1; continue }
            do { try fm.moveItem(at: URL(fileURLWithPath: move.to), to: original); restored += 1 } catch { skipped += 1 }
        }
        // Remove folders the organize created if they're now empty (only empty ones, so nothing is lost).
        for folder in Set(lastRun.map { URL(fileURLWithPath: $0.to).deletingLastPathComponent() }) {
            if let contents = try? fm.contentsOfDirectory(atPath: folder.path), contents.filter({ $0 != ".DS_Store" }).isEmpty {
                try? fm.trashItem(at: folder, resultingItemURL: nil)
            }
        }
        try? fm.removeItem(at: undoLog)
        return (restored, skipped)
    }

    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        for n in 2... {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}

struct OrganizeDownloadsTool: View {
    @State private var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    @State private var mode: Organizer.Mode = .kind
    @State private var plan: [Organizer.Move] = []
    @State private var excluded: Set<String> = []
    @State private var message: String?
    @State private var canUndo = !Organizer.lastRun.isEmpty

    var body: some View {
        let selected = plan.filter { !excluded.contains($0.from) }
        let groups = Dictionary(grouping: plan) { URL(fileURLWithPath: $0.to).deletingLastPathComponent().lastPathComponent }
        VStack(alignment: .leading, spacing: 14) {
            Panel {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 28, height: 28)
                    VStack(alignment: .leading) {
                        Text(folder.lastPathComponent).font(.headline)
                        Text(folder.path(percentEncoded: false)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose Folder…") { if let f = FilePicker.folder(message: "Choose a folder to tidy up") { folder = f } }
                    Picker("", selection: $mode) { ForEach(Organizer.Mode.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if plan.isEmpty {
                ContentUnavailableView("Nothing to organize", systemImage: "checkmark.circle",
                                       description: Text("There are no loose files at the top of this folder."))
            } else {
                Text("Review the plan. Untick anything you want to leave where it is.").foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(groups.keys.sorted(), id: \.self) { group in
                            Panel {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label("\(group)  ·  \(groups[group]!.count)", systemImage: "folder").font(.headline)
                                    ForEach(groups[group]!) { move in
                                        Toggle(isOn: Binding(get: { !excluded.contains(move.from) },
                                                             set: { if $0 { excluded.remove(move.from) } else { excluded.insert(move.from) } })) {
                                            Text(URL(fileURLWithPath: move.from).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
            HStack {
                if canUndo {
                    Button("Undo Last Organize") {
                        let r = Organizer.undo()
                        message = "Put \(r.restored) file\(r.restored == 1 ? "" : "s") back" + (r.skipped > 0 ? "; \(r.skipped) skipped because something else is in their place now." : ".")
                        canUndo = false; refresh()
                    }
                }
                Spacer()
                Button("Move \(selected.count) File\(selected.count == 1 ? "" : "s")") {
                    let r = Organizer.apply(selected)
                    message = "Moved \(r.done.count) file\(r.done.count == 1 ? "" : "s")" + (r.failed > 0 ? "; \(r.failed) couldn't be moved." : ".") + " You can undo this."
                    canUndo = !r.done.isEmpty; refresh()
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand).controlSize(.large).disabled(selected.isEmpty)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            Text("Files are only moved into subfolders, never deleted. Folders, hidden files and unfinished downloads are left alone.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        .onChange(of: folder) { _, _ in refresh() }
        .onChange(of: mode) { _, _ in refresh() }
    }

    private func refresh() { plan = Organizer.plan(folder, mode: mode); excluded = [] }
}

// MARK: - Storage Explorer

@MainActor
final class StorageNode: Identifiable {
    let id = UUID()
    let url: URL
    let isDirectory: Bool
    var size: Int64
    var children: [StorageNode] = []
    weak var parent: StorageNode?
    var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }

    init(url: URL, isDirectory: Bool, size: Int64) {
        self.url = url; self.isDirectory = isDirectory; self.size = size
    }
}

/// A plain snapshot built off the main actor, turned into StorageNodes afterwards.
struct ScannedItem: Sendable {
    let url: URL
    let isDirectory: Bool
    var size: Int64
    var children: [ScannedItem]
}

enum StorageScanner {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    /// Recursive scan. Keeps every folder, plus the 60 largest files of each folder (the rest are summed up).
    static func scan(_ url: URL, counter: Locked<Int>, depth: Int = 0) throws -> ScannedItem {
        try Task.checkCancellation()
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else {
            return ScannedItem(url: url, isDirectory: true, size: 0, children: [])
        }
        var folders: [ScannedItem] = [], files: [ScannedItem] = []
        for item in items {
            let v = try? item.resourceValues(forKeys: Set(keys))
            if v?.isSymbolicLink == true { continue }
            if v?.isDirectory == true {
                // Don't wander into other volumes mounted below this folder.
                if depth == 0 || !isMountPoint(item) { folders.append(try scan(item, counter: counter, depth: depth + 1)) }
            } else {
                files.append(ScannedItem(url: item, isDirectory: false, size: Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0), children: []))
                counter.withLock { $0 += 1 }
            }
        }
        files.sort { $0.size > $1.size }
        var kept = Array(files.prefix(60))
        let rest = files.dropFirst(60)
        if !rest.isEmpty {
            kept.append(ScannedItem(url: url.appendingPathComponent("\(rest.count) smaller files"), isDirectory: false,
                                    size: rest.reduce(0) { $0 + $1.size }, children: []))
        }
        let children = folders + kept
        return ScannedItem(url: url, isDirectory: true, size: children.reduce(0) { $0 + $1.size }, children: children)
    }

    static func isMountPoint(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume ?? false
    }

    @MainActor
    static func makeNode(_ item: ScannedItem, parent: StorageNode? = nil) -> StorageNode {
        let node = StorageNode(url: item.url, isDirectory: item.isDirectory, size: item.size)
        node.parent = parent
        node.children = item.children.map { makeNode($0, parent: node) }
        return node
    }
}

struct StorageExplorerTool: View {
    enum Sort: String, CaseIterable { case size = "Size", name = "Name" }

    @State private var root: StorageNode?
    @State private var path: [StorageNode] = []
    @State private var scanning: Task<Void, Never>?
    @State private var counter = Locked(0)
    @State private var scannedCount = 0
    @State private var sort: Sort = .size
    @State private var pendingTrash: StorageNode?
    @State private var version = 0
    @State private var message: String?

    private var current: StorageNode? { path.last ?? root }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("Choose Folder…") { if let f = FilePicker.folder(message: "Choose a folder or disk to measure") { start(f) } }
                Menu("Disks") {
                    ForEach(volumes, id: \.self) { v in Button(v.lastPathComponent.isEmpty ? v.path : v.lastPathComponent) { start(v) } }
                    Button("Home Folder") { start(FileManager.default.homeDirectoryForCurrentUser) }
                }
                .fixedSize()
                Spacer()
                if scanning != nil {
                    ProgressView().controlSize(.small)
                    Text("\(scannedCount.formatted()) files…").foregroundStyle(.secondary).monospacedDigit()
                    Button("Stop") { scanning?.cancel() }
                } else if root != nil {
                    Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).fixedSize()
                }
            }
            if let current {
                breadcrumb
                list(current)
            } else if scanning == nil {
                ContentUnavailableView("See what's using space", systemImage: "chart.bar.doc.horizontal",
                                       description: Text("Choose a folder or a disk. Scanning happens in the background and can be stopped any time."))
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
            if scanning != nil { scannedCount = counter.current }
        }
        .onDisappear { scanning?.cancel() }
        .alert("Move “\(pendingTrash?.name ?? "")” to the Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) { if let n = pendingTrash { trash(n) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Format.bytes(pendingTrash?.size ?? 0)). You can put it back from the Trash until you empty it.")
        }
    }

    private var volumes: [URL] {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            if let root {
                Button(root.name) { path = [] }.buttonStyle(.link)
                ForEach(Array(path.enumerated()), id: \.element.id) { i, node in
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    Button(node.name) { path = Array(path.prefix(i + 1)) }.buttonStyle(.link)
                }
                Spacer()
                if let current { Text(Format.bytes(current.size)).font(.headline) }
            }
        }
        .lineLimit(1)
    }

    private func list(_ node: StorageNode) -> some View {
        let items = sort == .size ? node.children.sorted { $0.size > $1.size }
                                  : node.children.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let largest = max(node.children.map(\.size).max() ?? 1, 1)
        return ScrollView {
            LazyVStack(spacing: 2) {
                if items.isEmpty { Text("Empty").foregroundStyle(.secondary).padding() }
                ForEach(items) { item in
                    let isSummary = !item.isDirectory && !FileManager.default.fileExists(atPath: item.url.path)
                    HStack(spacing: 10) {
                        Image(systemName: item.isDirectory ? "folder.fill" : "doc").foregroundStyle(item.isDirectory ? Theme.brand : .secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            GeometryReader { geo in
                                Capsule().fill(Theme.brand.opacity(0.55))
                                    .frame(width: max(2, geo.size.width * CGFloat(Double(item.size) / Double(largest))), height: 4)
                            }
                            .frame(height: 4)
                        }
                        Text(Format.bytes(item.size)).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                        Text(node.size > 0 ? "\(Int((Double(item.size) / Double(node.size) * 100).rounded()))%" : "").font(.caption)
                            .foregroundStyle(.tertiary).frame(width: 34, alignment: .trailing)
                        if !isSummary {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "magnifyingglass") }
                                .buttonStyle(.borderless).help("Reveal in Finder")
                            Button { pendingTrash = item } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Move to Trash")
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 40)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { if item.isDirectory { path.append(item) } }
                }
            }
            .id(version)
        }
        .frame(minHeight: 300, maxHeight: 520)
    }

    private func start(_ url: URL) {
        scanning?.cancel()
        root = nil; path = []; message = nil
        let counter = Locked(0)
        self.counter = counter
        scannedCount = 0
        scanning = Task.detached(priority: .userInitiated) {
            let result = try? StorageScanner.scan(url, counter: counter)
            let cancelled = Task.isCancelled
            await MainActor.run {
                if !cancelled, let result {
                    root = StorageScanner.makeNode(result)
                } else {
                    message = "Scan stopped."
                }
                scannedCount = counter.current
                scanning = nil
            }
        }
    }

    private func trash(_ node: StorageNode) {
        do {
            try FileManager.default.trashItem(at: node.url, resultingItemURL: nil)
            var ancestor = node.parent
            while let a = ancestor { a.size -= node.size; ancestor = a.parent }
            node.parent?.children.removeAll { $0 === node }
            message = "Moved \(node.name) to the Trash."
            version += 1
        } catch {
            message = "Couldn't move \(node.name) to the Trash: \(error.localizedDescription)"
        }
        pendingTrash = nil
    }
}
