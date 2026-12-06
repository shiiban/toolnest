import SwiftUI
import UniformTypeIdentifiers

// MARK: - Requirement banner

struct RequirementBanner: View {
    let tool: Tool
    @Environment(Dependencies.self) private var deps

    var body: some View {
        let missing = deps.missing(for: tool)
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(missing, id: \.self) { req in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title(req)).font(.headline)
                            Text(detail(req)).font(.callout).foregroundStyle(.secondary)
                            HStack {
                                switch req {
                                case .ffmpeg:
                                    installButton("ffmpeg")
                                    Button("Use My Own FFmpeg…") { deps.chooseFFmpeg() }
                                case .ytdlp:
                                    installButton("yt-dlp")
                                case .appleIntelligence:
                                    Button("Open Apple Intelligence Settings") {
                                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                                    }
                                case .internet:
                                    EmptyView()
                                }
                            }
                            if let error = deps.lastInstallError {
                                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(Color.orange.opacity(0.18)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    @ViewBuilder
    private func installButton(_ formula: String) -> some View {
        if deps.installing.contains(formula) {
            HStack { ProgressView().controlSize(.small); Text("Installing \(formula)… this can take a few minutes.") }
        } else if deps.brew != nil {
            Button("Install with Homebrew") { Task { await deps.install(formula) } }
                .buttonStyle(.borderedProminent)
        } else {
            Button("Get Homebrew") { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func title(_ r: Requirement) -> String {
        switch r {
        case .ffmpeg: "This tool needs FFmpeg"
        case .ytdlp: "This tool needs yt-dlp"
        case .appleIntelligence: "Turn on Apple Intelligence"
        case .internet: "Needs an internet connection"
        }
    }

    private func detail(_ r: Requirement) -> String {
        switch r {
        case .ffmpeg: "FFmpeg is the free engine behind the video and audio tools. Toolnest can install it with Homebrew in one click, or you can point to a copy you already have."
        case .ytdlp: "yt-dlp is the free downloader that fetches videos from YouTube, X, TikTok and hundreds of other sites."
        case .appleIntelligence: AIAvailability.reason
        case .internet: ""
        }
    }
}

// MARK: - Drop zone & file list

struct DropZone: View {
    let types: [UTType]
    var multiple = true
    var prompt = "Drop files here"
    var allowFolders = false
    var minHeight: CGFloat = 150
    let onAdd: ([URL]) -> Void
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 14) {
            StackedFiles(active: targeted)
            VStack(spacing: 4) {
                Text(targeted ? "Release to add" : prompt).font(.system(size: 15, weight: .semibold))
                Text(multiple ? "or choose them from Finder" : "or choose one from Finder")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Button(multiple ? "Choose Files…" : "Choose a File…") {
                let urls = FilePicker.open(types: types, multiple: multiple, directories: allowFolders)
                if !urls.isEmpty { onAdd(urls) }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .fill(targeted ? Theme.brand.opacity(0.10) : Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 5]))
            .foregroundStyle(targeted ? Theme.brand : Theme.panelStroke.opacity(2)))
        .animation(.easeOut(duration: 0.15), value: targeted)
        .dropDestination(for: URL.self) { urls, _ in
            let accepted = urls.filter { $0.conforms(to: types) || (allowFolders && $0.isDirectory) }
            guard !accepted.isEmpty else { return false }
            onAdd(multiple ? accepted : [accepted[0]])
            return true
        } isTargeted: { targeted = $0 }
    }
}

/// Three fanned "file cards", the drop-area illustration.
private struct StackedFiles: View {
    var active: Bool
    var body: some View {
        ZStack {
            card.rotationEffect(.degrees(active ? -16 : -10)).offset(x: active ? -16 : -11, y: 3)
            card.rotationEffect(.degrees(active ? 16 : 10)).offset(x: active ? 16 : 11, y: 3)
            card.overlay {
                Image(systemName: "arrow.down").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(active ? Theme.brand : .secondary)
            }
        }
        .frame(height: 64)
        .animation(.spring(duration: 0.3), value: active)
    }
    private var card: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.panelStroke))
            .frame(width: 42, height: 54)
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }
}

struct FileListView: View {
    @Binding var files: [URL]
    var reorderable = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.element) { index, url in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(Format.bytes(url.fileSize)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if reorderable {
                        Button { move(index, by: -1) } label: { Image(systemName: "arrow.up") }
                            .disabled(index == 0)
                        Button { move(index, by: 1) } label: { Image(systemName: "arrow.down") }
                            .disabled(index == files.count - 1)
                    }
                    Button { files.remove(at: index) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12).padding(.vertical, 7)
                if index < files.count - 1 { Divider().padding(.leading, 44) }
            }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.panelStroke))
    }

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard files.indices.contains(target) else { return }
        files.swapAt(index, target)
    }
}

/// Drop zone that turns into a file list once files are added.
struct FileInput: View {
    @Binding var files: [URL]
    let types: [UTType]
    var multiple = true
    var reorderable = false
    var prompt = "Drop files here"
    var allowFolders = false
    var minHeight: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if files.isEmpty {
                DropZone(types: types, multiple: multiple, prompt: prompt, allowFolders: allowFolders, minHeight: minHeight) { add($0) }
            } else {
                FileListView(files: $files, reorderable: reorderable)
                    .dropDestination(for: URL.self) { urls, _ in
                        let ok = urls.filter { $0.conforms(to: types) || (allowFolders && $0.isDirectory) }
                        add(ok); return !ok.isEmpty
                    }
                HStack {
                    if multiple {
                        Button("Add More…") { add(FilePicker.open(types: types, multiple: true, directories: allowFolders)) }
                    } else {
                        Button("Choose Another…") { add(FilePicker.open(types: types, multiple: false, directories: allowFolders)) }
                    }
                    Button("Clear") { files.removeAll() }
                    Spacer()
                    Text("\(files.count) item\(files.count == 1 ? "" : "s") · \(Format.bytes(files.reduce(0) { $0 + $1.fileSize }))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.link)
            }
        }
    }

    private func add(_ urls: [URL]) {
        if multiple {
            files.append(contentsOf: urls.filter { !files.contains($0) })
        } else if let first = urls.first {
            files = [first]
        }
    }
}

// MARK: - Option layout helpers

struct OptionsCard<Content: View>: View {
    var title = "Options"
    @ViewBuilder var content: Content
    var body: some View {
        Panel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).tracking(0.6)
                Form { content }
                    .formStyle(.columns)
            }
        }
    }
}

struct RunBar: View {
    let title: String
    let enabled: Bool
    var note: String? = nil
    let action: () -> Void

    var body: some View {
        HStack {
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button(action: action) {
                Text(title)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .frame(width: 200)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!enabled)
        }
    }
}

/// Shows the most recent job for this tool, with progress and a reveal button.
struct LastJobStatus: View {
    let tool: ToolID
    @Environment(JobCenter.self) private var jobs

    var body: some View {
        if let job = jobs.jobs.first(where: { $0.toolID == tool }) {
            JobRow(job: job)
        }
    }
}

// MARK: - Batch tool

/// The standard "drop files → set options → run" tool layout.
struct BatchTool<Options: View>: View {
    typealias EachWork = @Sendable (URL, OutputSession, Reporter) async throws -> Void
    typealias AllWork = @Sendable ([URL], OutputSession, Reporter) async throws -> Void

    enum Mode {
        case each(EachWork)
        case all(AllWork)
    }

    let tool: ToolID
    let types: [UTType]
    let multiple: Bool
    let reorderable: Bool
    let minimumFiles: Int
    let actionTitle: String
    let prompt: String
    let canRun: Bool
    let note: String?
    let options: Options
    let mode: Mode

    @State private var files: [URL] = []
    @Environment(AppState.self) private var state
    @Environment(JobCenter.self) private var jobs
    @Environment(Dependencies.self) private var deps

    /// Runs `each` once per file.
    init(tool: ToolID, types: [UTType], multiple: Bool = true, reorderable: Bool = false, minimumFiles: Int = 1,
         actionTitle: String = "Start", prompt: String = "Drop files here", canRun: Bool = true, note: String? = nil,
         @ViewBuilder options: () -> Options, each: @escaping EachWork) {
        self.tool = tool; self.types = types; self.multiple = multiple; self.reorderable = reorderable
        self.minimumFiles = minimumFiles; self.actionTitle = actionTitle; self.prompt = prompt
        self.canRun = canRun; self.note = note; self.options = options(); self.mode = .each(each)
    }

    /// Runs `all` once with every file (merge-style tools).
    init(tool: ToolID, types: [UTType], multiple: Bool = true, reorderable: Bool = false, minimumFiles: Int = 1,
         actionTitle: String = "Start", prompt: String = "Drop files here", canRun: Bool = true, note: String? = nil,
         @ViewBuilder options: () -> Options, all: @escaping AllWork) {
        self.tool = tool; self.types = types; self.multiple = multiple; self.reorderable = reorderable
        self.minimumFiles = minimumFiles; self.actionTitle = actionTitle; self.prompt = prompt
        self.canRun = canRun; self.note = note; self.options = options(); self.mode = .all(all)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                FileInput(files: $files, types: types, multiple: multiple, reorderable: reorderable, prompt: prompt, minHeight: 320)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    if !(options is EmptyView) {
                        OptionsCard(title: "Settings") { options }
                    } else {
                        Panel(padding: 16) {
                            Text("No settings needed. Add files and press \(actionTitle).")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    Button(action: run) {
                        Text(actionTitle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!(files.count >= minimumFiles && canRun && deps.missing(for: tool.tool).isEmpty))
                    Text("Results are saved to Downloads/Toolnest").font(.caption2).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
                .frame(width: 300)
            }
            LastJobStatus(tool: tool)
        }
        .onAppear {
            let pending = state.takePendingFiles(for: tool).filter { $0.conforms(to: types) }
            if !pending.isEmpty { files = multiple ? pending : [pending[0]] }
        }
    }

    private func run() {
        let inputs = files
        let mode = self.mode
        let title = inputs.count == 1 ? "\(tool.tool.name): \(inputs[0].lastPathComponent)" : "\(tool.tool.name): \(inputs.count) files"
        jobs.run(tool, title: title) { job, out in
            switch mode {
            case .each(let work):
                for (i, url) in inputs.enumerated() {
                    try Task.checkCancellation()
                    job.note(inputs.count > 1 ? "\(i + 1) of \(inputs.count): \(url.lastPathComponent)" : url.lastPathComponent)
                    try await work(url, out, job.reporter.step(i, of: inputs.count))
                }
            case .all(let work):
                try await work(inputs, out, job.reporter)
            }
        }
    }
}

extension BatchTool where Options == EmptyView {
    init(tool: ToolID, types: [UTType], multiple: Bool = true, reorderable: Bool = false, minimumFiles: Int = 1,
         actionTitle: String = "Start", prompt: String = "Drop files here", canRun: Bool = true, note: String? = nil,
         each: @escaping EachWork) {
        self.init(tool: tool, types: types, multiple: multiple, reorderable: reorderable, minimumFiles: minimumFiles,
                  actionTitle: actionTitle, prompt: prompt, canRun: canRun, note: note, options: { EmptyView() }, each: each)
    }

    init(tool: ToolID, types: [UTType], multiple: Bool = true, reorderable: Bool = false, minimumFiles: Int = 1,
         actionTitle: String = "Start", prompt: String = "Drop files here", canRun: Bool = true, note: String? = nil,
         all: @escaping AllWork) {
        self.init(tool: tool, types: types, multiple: multiple, reorderable: reorderable, minimumFiles: minimumFiles,
                  actionTitle: actionTitle, prompt: prompt, canRun: canRun, note: note, options: { EmptyView() }, all: all)
    }
}

// MARK: - Small helpers

struct CopyableText: View {
    let text: String
    var minHeight: CGFloat = 160
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ScrollView {
                Text(text.isEmpty ? " " : text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: minHeight, maxHeight: 360)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.panelStroke))
            Button("Copy") { Clipboard.copy(text) }.disabled(text.isEmpty)
        }
    }
}

struct TextInputArea: View {
    @Binding var text: String
    var placeholder = "Paste or type text"
    var minHeight: CGFloat = 160
    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: minHeight)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.panelStroke))
    }
}

struct InfoGrid: View {
    let rows: [(String, String)]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.0).foregroundStyle(.secondary)
                    Text(row.1).textSelection(.enabled)
                }
            }
        }
    }
}

struct ErrorText: View {
    let message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.octagon")
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }
}
