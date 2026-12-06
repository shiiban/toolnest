import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Batch Rename

struct BatchRenameTool: View {
    enum CaseChange: String, CaseIterable, Identifiable { case keep, lower, upper, title; var id: String { rawValue } }

    @State private var files: [URL] = []
    @State private var find = ""
    @State private var replace = ""
    @State private var useRegex = false
    @State private var prefix = ""
    @State private var suffix = ""
    @State private var numbering = false
    @State private var baseName = ""
    @State private var start = 1
    @State private var digits = 2
    @State private var addDate = false
    @State private var caseChange: CaseChange = .keep
    @State private var lastRenames: [(URL, URL)] = []
    @State private var message: String?
    @Environment(AppState.self) private var state

    var body: some View {
        let plan = makePlan()
        VStack(alignment: .leading, spacing: 16) {
            FileInput(files: $files, types: [.item], reorderable: true, prompt: "Drop the files to rename", allowFolders: true)
            OptionsCard(title: "Rules") {
                HStack {
                    TextField("Find", text: $find)
                    TextField("Replace with", text: $replace)
                    Toggle("Regex", isOn: $useRegex)
                }
                HStack {
                    TextField("Add before", text: $prefix)
                    TextField("Add after", text: $suffix)
                }
                Toggle("Number the files", isOn: $numbering)
                if numbering {
                    HStack {
                        TextField("New name (optional)", text: $baseName, prompt: Text("Vacation"))
                        Stepper("Start at \(start)", value: $start, in: 0...100000)
                        Stepper("\(digits) digits", value: $digits, in: 1...6)
                    }
                }
                Toggle("Add the file's date (yyyy-MM-dd)", isOn: $addDate)
                Picker("Case", selection: $caseChange) {
                    Text("Keep").tag(CaseChange.keep); Text("lower").tag(CaseChange.lower); Text("UPPER").tag(CaseChange.upper); Text("Title").tag(CaseChange.title)
                }
                .pickerStyle(.segmented)
            }
            if !plan.isEmpty {
                Text("Preview").font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(plan.prefix(200).enumerated()), id: \.offset) { _, item in
                        HStack {
                            Text(item.0.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                            Text(item.1).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(item.0.lastPathComponent == item.1 ? .secondary : .primary)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 5)
                    }
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            HStack {
                if !lastRenames.isEmpty { Button("Undo Last Rename") { undo() } }
                Spacer()
                Button("Rename \(plan.filter { $0.0.lastPathComponent != $0.1 }.count) Files") { apply(plan) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(plan.allSatisfy { $0.0.lastPathComponent == $0.1 })
            }
            Text("Batch Rename changes names in place. You can undo the last rename here.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { let p = state.takePendingFiles(for: .batchRename); if !p.isEmpty { files = p } }
    }

    private func makePlan() -> [(URL, String)] {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"
        return files.enumerated().map { index, url in
            let ext = url.pathExtension
            var name = url.deletingPathExtension().lastPathComponent
            if !find.isEmpty {
                if useRegex {
                    name = name.replacingOccurrences(of: find, with: replace, options: .regularExpression)
                } else {
                    name = name.replacingOccurrences(of: find, with: replace)
                }
            }
            if numbering {
                let number = String(format: "%0\(digits)d", start + index)
                name = baseName.isEmpty ? "\(name) \(number)" : "\(baseName) \(number)"
            }
            if addDate {
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
                name = "\(formatter.string(from: date)) \(name)"
            }
            name = prefix + name + suffix
            switch caseChange {
            case .keep: break
            case .lower: name = name.lowercased()
            case .upper: name = name.uppercased()
            case .title: name = name.capitalized
            }
            name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return (url, ext.isEmpty ? name : "\(name).\(ext)")
        }
    }

    private func apply(_ plan: [(URL, String)]) {
        let targets = plan.map { $0.0.deletingLastPathComponent().appendingPathComponent($0.1) }
        guard Set(targets.map { $0.path.lowercased() }).count == targets.count else {
            message = "Two files would get the same name. Adjust the rules or turn on numbering."
            return
        }
        var done: [(URL, URL)] = []
        let fm = FileManager.default
        // Rename through temporary names so swaps like a→b, b→a work.
        do {
            var temps: [(URL, URL, URL)] = []
            for (i, item) in plan.enumerated() where item.0.lastPathComponent != item.1 {
                let tmp = item.0.deletingLastPathComponent().appendingPathComponent(".toolnest-\(UUID().uuidString)")
                try fm.moveItem(at: item.0, to: tmp)
                temps.append((item.0, tmp, targets[i]))
            }
            for (original, tmp, target) in temps {
                if fm.fileExists(atPath: target.path) {
                    try fm.moveItem(at: tmp, to: original)
                    throw ToolError("“\(target.lastPathComponent)” already exists.")
                }
                try fm.moveItem(at: tmp, to: target)
                done.append((original, target))
            }
            message = "Renamed \(done.count) files."
        } catch {
            message = error.localizedDescription
        }
        lastRenames = done
        files = files.map { url in done.first { $0.0 == url }?.1 ?? url }
    }

    private func undo() {
        let fm = FileManager.default
        var restored = 0
        for (original, renamed) in lastRenames.reversed() where !fm.fileExists(atPath: original.path) {
            if (try? fm.moveItem(at: renamed, to: original)) != nil { restored += 1 }
        }
        files = files.map { url in lastRenames.first { $0.1 == url }?.0 ?? url }
        lastRenames = []
        message = "Restored \(restored) names."
    }
}

// MARK: - QR Code

struct QRCodeTool: View {
    enum Kind: String, CaseIterable, Identifiable { case link, text, wifi; var id: String { rawValue } }
    @State private var mode = 0
    @State private var kind: Kind = .link
    @State private var content = ""
    @State private var ssid = ""
    @State private var password = ""
    @State private var security = "WPA"
    @State private var hidden = false
    @State private var scanFiles: [URL] = []
    @State private var scanned: [String] = []
    @Environment(AppState.self) private var state

    private var payload: String {
        switch kind {
        case .link, .text: return content
        case .wifi: return Self.wifiPayload(ssid: ssid, password: password, security: security, hidden: hidden)
        }
    }

    static func wifiPayload(ssid: String, password: String, security: String, hidden: Bool) -> String {
        func esc(_ s: String) -> String {
            var r = s
            for c in ["\\", ";", ",", ":", "\""] { r = r.replacingOccurrences(of: c, with: "\\" + c) }
            return r
        }
        return "WIFI:T:\(security);S:\(esc(ssid));P:\(esc(password));\(hidden ? "H:true;" : "");"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $mode) { Text("Create").tag(0); Text("Read").tag(1) }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
            if mode == 0 {
                OptionsCard(title: "Content") {
                    Picker("Type", selection: $kind) { Text("Link").tag(Kind.link); Text("Text").tag(Kind.text); Text("Wi-Fi").tag(Kind.wifi) }
                        .pickerStyle(.segmented)
                    switch kind {
                    case .link: TextField("Link", text: $content, prompt: Text("https://"))
                    case .text: TextField("Text", text: $content, axis: .vertical).lineLimit(3...6)
                    case .wifi:
                        TextField("Network name", text: $ssid)
                        SecureField("Password", text: $password)
                        Picker("Security", selection: $security) { Text("WPA/WPA2/WPA3").tag("WPA"); Text("WEP").tag("WEP"); Text("None").tag("nopass") }
                        Toggle("Hidden network", isOn: $hidden)
                    }
                }
                if !payload.isEmpty, (kind != .wifi || !ssid.isEmpty), let cg = try? ImageOps.qrCode(payload) {
                    QRResult(image: cg, name: kind == .wifi ? "Wi-Fi \(ssid)" : "QR Code")
                }
            } else {
                FileInput(files: $scanFiles, types: [.image, .pdf], prompt: "Drop images or screenshots that contain QR codes or barcodes")
                Button("Read from Clipboard Image") {
                    if let img = NSImage(pasteboard: .general), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        scanned = (try? ImageOps.barcodes(in: cg)) ?? []
                    }
                }
                ForEach(scanned, id: \.self) { code in
                    HStack {
                        Text(code).textSelection(.enabled).lineLimit(3)
                        Spacer()
                        if let url = URL(string: code), url.scheme?.hasPrefix("http") == true { Button("Open") { NSWorkspace.shared.open(url) } }
                        Button("Copy") { Clipboard.copy(code) }
                    }
                    .padding(10).background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
                if !scanFiles.isEmpty && scanned.isEmpty { Text("No codes found yet.").foregroundStyle(.secondary) }
            }
        }
        .onChange(of: scanFiles) { _, files in
            scanned = files.flatMap { url -> [String] in
                if url.conforms(to: [.pdf]), let doc = try? PDFOps.cgDocument(url) {
                    return (0..<doc.numberOfPages).flatMap { i -> [String] in
                        guard let page = doc.page(at: i + 1), let img = try? PDFOps.render(page, scale: 2) else { return [] }
                        return (try? ImageOps.barcodes(in: img)) ?? []
                    }
                }
                guard let img = try? ImageOps.load(url).image else { return [] }
                return (try? ImageOps.barcodes(in: img)) ?? []
            }
        }
        .onAppear { let p = state.takePendingFiles(for: .qrCode); if !p.isEmpty { mode = 1; scanFiles = p } }
    }
}

struct QRResult: View {
    let image: CGImage
    let name: String
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(width: 220, height: 220)
                .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 8) {
                Button("Copy Image") { Clipboard.copy(ImageOps.nsImage(image)) }
                Button("Save PNG…") {
                    if let url = FilePicker.save(name: "\(name).png", type: .png) { try? ImageOps.write(image, to: url, type: .png) }
                }
            }
        }
    }
}

// MARK: - Zip & Unzip

struct ZipUnzipTool: View {
    @State private var mode = 0
    @State private var password = ""
    @State private var archiveName = "Archive"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $mode) { Text("Create ZIP").tag(0); Text("Extract").tag(1) }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
            if mode == 0 {
                let password = self.password, archiveName = self.archiveName
                BatchTool(tool: .zipUnzip, types: [.item], actionTitle: "Create ZIP") {
                    TextField("Archive name", text: $archiveName)
                    SecureField("Password (optional)", text: $password)
                    if !password.isEmpty {
                        Text("Password-protected ZIPs use classic ZIP encryption, which every Mac and PC can open but which isn't strong. Use Add Password for PDFs that need real protection.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } all: { files, out, progress in
                    let name = archiveName.isEmpty ? "Archive" : archiveName
                    let dest = out.file(named: name, ext: "zip")
                    // Stage everything in one folder so the archive has a clean structure.
                    let staging = try Temp.directory()
                    defer { try? FileManager.default.removeItem(at: staging) }
                    for f in files { try FileManager.default.copyItem(at: f, to: staging.appendingPathComponent(f.lastPathComponent)) }
                    if password.isEmpty {
                        let src: URL
                        if files.count == 1 { src = staging.appendingPathComponent(files[0].lastPathComponent) } else { src = staging }
                        try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/ditto"), ["-c", "-k", "--sequesterRsrc", files.count == 1 ? "--keepParent" : "", src.path, dest.path].filter { !$0.isEmpty })
                    } else {
                        let names = files.map(\.lastPathComponent)
                        try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/zip"), ["-r", "-q", "-X", "-P", password, dest.path] + names, currentDirectory: staging)
                    }
                    progress(1)
                }
            } else {
                let password = self.password
                BatchTool(tool: .zipUnzip, types: [.archive, .zip, .data], actionTitle: "Extract",
                          note: "Opens ZIP, TAR, GZ, BZ2, XZ, 7z and RAR archives.") {
                    SecureField("Password (if the archive has one)", text: $password)
                } each: { url, out, progress in
                    let folder = try out.folder(named: url.baseName)
                    let ext = url.pathExtension.lowercased()
                    if ext == "zip", !password.isEmpty {
                        try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/unzip"), ["-q", "-P", password, url.path, "-d", folder.path])
                    } else if ext == "zip" {
                        try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/ditto"), ["-x", "-k", url.path, folder.path])
                    } else if let sevenZip = Dependencies.find("7zz") ?? Dependencies.find("7z"), ["7z", "rar"].contains(ext) || !password.isEmpty {
                        try await ProcessRunner.check(sevenZip, ["x", "-y", "-o\(folder.path)"] + (password.isEmpty ? [] : ["-p\(password)"]) + [url.path])
                    } else {
                        // bsdtar (libarchive) reads tar, gz, bz2, xz, 7z and many RAR files.
                        try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/tar"), ["-xf", url.path, "-C", folder.path])
                    }
                    progress(1)
                }
            }
        }
    }
}

// MARK: - Find Duplicates

struct FindDuplicatesTool: View {
    struct DupGroup: Identifiable { let id = UUID(); let size: Int64; var files: [URL] }
    @State private var folders: [URL] = []
    @State private var groups: [DupGroup] = []
    @State private var selected: Set<URL> = []
    @State private var scanning = false
    @State private var progress = 0.0
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FileInput(files: $folders, types: [.folder], prompt: "Drop folders to scan", allowFolders: true)
            HStack {
                if scanning { ProgressView(value: progress).frame(width: 200) }
                Spacer()
                Button("Find Duplicates") { scan() }.buttonStyle(.borderedProminent).disabled(folders.isEmpty || scanning)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if !groups.isEmpty {
                let wasted = groups.reduce(Int64(0)) { $0 + $1.size * Int64($1.files.count - 1) }
                HStack {
                    Text("\(groups.count) sets of duplicates · \(Format.bytes(wasted)) could be freed").font(.headline)
                    Spacer()
                    Button("Select All Extras") { selectExtras() }
                    Button("Move \(selected.count) to Trash") { trash() }.disabled(selected.isEmpty)
                }
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(g.files.count) copies · \(Format.bytes(g.size)) each").font(.caption).foregroundStyle(.secondary)
                        ForEach(g.files, id: \.self) { f in
                            HStack {
                                Toggle("", isOn: Binding(get: { selected.contains(f) }, set: { if $0 { selected.insert(f) } else { selected.remove(f) } }))
                                    .labelsHidden()
                                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 18, height: 18)
                                Text(f.path).lineLimit(1).truncationMode(.head)
                                Spacer()
                                Button { NSWorkspace.shared.activateFileViewerSelecting([f]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.borderless)
                            }
                        }
                    }
                    .padding(10).background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func scan() {
        scanning = true; groups = []; selected = []; message = nil
        let roots = folders
        Task.detached(priority: .userInitiated) {
            var bySize: [Int64: [URL]] = [:]
            for root in roots {
                let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let url = e?.nextObject() as? URL {
                    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                    let size = url.fileSize
                    if size > 0 { bySize[size, default: []].append(url) }
                }
            }
            let candidates = bySize.filter { $0.value.count > 1 }
            var found: [DupGroup] = []
            var done = 0
            let total = candidates.values.reduce(0) { $0 + $1.count }
            for (size, urls) in candidates {
                var byHash: [String: [URL]] = [:]
                for url in urls {
                    if let h = Self.hash(url) { byHash[h, default: []].append(url) }
                    done += 1
                    if done % 20 == 0 { let p = Double(done) / Double(max(total, 1)); await MainActor.run { progress = p } }
                }
                for list in byHash.values where list.count > 1 {
                    let sorted = list.sorted { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
                    found.append(DupGroup(size: size, files: sorted))
                }
            }
            let result = found.sorted { $0.size * Int64($0.files.count) > $1.size * Int64($1.files.count) }
            await MainActor.run {
                groups = result
                scanning = false
                message = result.isEmpty ? "No duplicates found." : nil
                selectExtras()
            }
        }
    }

    private func selectExtras() {
        selected = Set(groups.flatMap { $0.files.dropFirst() })
    }

    private func trash() {
        var moved = 0
        for url in selected {
            if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil { moved += 1 }
        }
        groups = groups.compactMap { g in
            var g = g
            g.files.removeAll { selected.contains($0) }
            return g.files.count > 1 ? g : nil
        }
        selected = []
        message = "Moved \(moved) files to the Trash. The oldest copy of each was kept."
    }

    nonisolated static func hash(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try? handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty { hasher.update(data: data) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension URL {
    var creationDate: Date? { (try? resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}
