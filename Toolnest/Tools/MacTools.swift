import SwiftUI
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import CoreWLAN

// MARK: - Keep Awake

@MainActor @Observable
final class KeepAwake {
    static let shared = KeepAwake()
    static let presets: [(String, Int)] = [("15 minutes", 15), ("30 minutes", 30), ("1 hour", 60), ("2 hours", 120), ("5 hours", 300), ("Until I turn it off", 0)]

    private(set) var until: Date?
    private(set) var isActive = false
    var keepDisplayOn = true
    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?

    var statusText: String {
        guard isActive else { return "Off" }
        guard let until else { return "On" }
        return "until \(until.formatted(date: .omitted, time: .shortened))"
    }

    func start(minutes: Int) {
        stop()
        let type = (keepDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        let result = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Toolnest Keep Awake" as CFString, &assertion)
        guard result == kIOReturnSuccess else { return }
        isActive = true
        if minutes > 0 {
            until = Date().addingTimeInterval(Double(minutes) * 60)
            timer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { _ in
                Task { @MainActor in KeepAwake.shared.stop() }
            }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if isActive { IOPMAssertionRelease(assertion) }
        isActive = false
        until = nil
    }
}

struct KeepAwakeTool: View {
    @State private var awake = KeepAwake.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack(spacing: 16) {
                    Image(systemName: awake.isActive ? "cup.and.saucer.fill" : "moon.zzz")
                        .font(.system(size: 34)).foregroundStyle(awake.isActive ? Theme.brandWarm : .secondary)
                    VStack(alignment: .leading) {
                        Text(awake.isActive ? "Your Mac is staying awake" : "Your Mac sleeps normally").font(.title3.weight(.semibold))
                        Text(awake.isActive ? awake.statusText.capitalized : "Pick how long to stay awake.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if awake.isActive { Button("Turn Off") { awake.stop() }.controlSize(.large) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(KeepAwake.presets, id: \.1) { p in
                    Button { awake.start(minutes: p.1) } label: { Text(p.0).frame(maxWidth: .infinity) }
                        .controlSize(.large)
                }
            }
            Toggle("Keep the display on too", isOn: $awake.keepDisplayOn)
            Text("Also available from the Toolnest menu bar icon.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Battery Health

struct BatteryHealthTool: View {
    @State private var rows: [(String, String)] = []
    @State private var health: Double?
    @State private var noBattery = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if noBattery {
                ContentUnavailableView("No battery", systemImage: "powerplug", description: Text("This Mac runs on wall power."))
            } else {
                if let health {
                    Card {
                        HStack(spacing: 18) {
                            Gauge(value: health, in: 0...1) { EmptyView() } currentValueLabel: { Text("\(Int(health * 100))%") }
                                .gaugeStyle(.accessoryCircularCapacity).tint(health > 0.8 ? .green : health > 0.6 ? .orange : .red)
                                .scaleEffect(1.4).frame(width: 70, height: 70)
                            VStack(alignment: .leading) {
                                Text("Maximum capacity").font(.headline)
                                Text(health > 0.8 ? "Your battery is in good shape." : "Your battery holds noticeably less charge than when new.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Card { InfoGrid(rows: rows) }
                Button("Refresh") { load() }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { noBattery = true; return }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { noBattery = true; return }
        func int(_ key: String) -> Int? { (dict[key] as? NSNumber)?.intValue }
        var r: [(String, String)] = []
        let design = int("DesignCapacity") ?? ((dict["BatteryData"] as? [String: Any])?["DesignCapacity"] as? NSNumber)?.intValue
        let maxCap = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity")
        if let design, let maxCap, design > 0 {
            health = min(1.2, Double(maxCap) / Double(design))
            r.append(("Full charge capacity", "\(maxCap) mAh"))
            r.append(("Design capacity", "\(design) mAh"))
        }
        if let cycles = int("CycleCount") { r.append(("Cycle count", "\(cycles)")) }
        if let current = int("CurrentCapacity") { r.append(("Current charge", "\(current)%")) }
        if let temp = int("Temperature") { r.append(("Temperature", String(format: "%.1f °C", Double(temp) / 100))) }
        if let volts = int("Voltage") { r.append(("Voltage", String(format: "%.2f V", Double(volts) / 1000))) }
        let charging = (dict["IsCharging"] as? Bool) ?? false
        let plugged = (dict["ExternalConnected"] as? Bool) ?? false
        r.append(("Power", plugged ? (charging ? "Plugged in, charging" : "Plugged in, not charging") : "On battery"))
        if let adapter = dict["AdapterDetails"] as? [String: Any] {
            if let watts = (adapter["Watts"] as? NSNumber)?.intValue, watts > 0 { r.append(("Charger", "\(watts) W" + ((adapter["Name"] as? String).map { " · \($0)" } ?? ""))) }
        }
        if let serial = dict["Serial"] as? String { r.append(("Serial", serial)) }
        if let manufactured = int("ManufactureDate"), manufactured > 0 {
            // Packed date: bits 15-9 year since 1980, 8-5 month, 4-0 day.
            let y = (manufactured >> 9) + 1980, m = (manufactured >> 5) & 0xF, d = manufactured & 0x1F
            if (1...12).contains(m) && (1...31).contains(d) && y < 2100 { r.append(("Manufactured", String(format: "%04d-%02d-%02d", y, m, d))) }
        }
        rows = r
    }
}

// MARK: - Network Speed Test

struct NetworkSpeedTool: View {
    @State private var running = false
    @State private var rows: [(String, String)] = []
    @State private var error: String?
    @State private var download: Double?
    @State private var upload: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                metric("Download", download)
                metric("Upload", upload)
            }
            if !rows.isEmpty { Card { InfoGrid(rows: rows) } }
            ErrorText(message: error)
            HStack {
                if running { ProgressView().controlSize(.small); Text("Testing… about 20 seconds").foregroundStyle(.secondary) }
                Spacer()
                Button("Run Test") { Task { await run() } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(running)
            }
            Text("Uses Apple's built-in networkQuality test.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func metric(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.0f", $0 / 1_000_000) } ?? "–").font(.system(size: 40, weight: .semibold, design: .rounded))
            Text("Mbps").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func run() async {
        running = true; error = nil; rows = []; download = nil; upload = nil
        defer { running = false }
        do {
            let out = try await ProcessRunner.check(ProcessRunner.tool("/usr/bin/networkQuality"), ["-c"])
            guard let data = out.stdout.data(using: .utf8),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ToolError("Couldn't read the test results.") }
            func num(_ k: String) -> Double? { (json[k] as? NSNumber)?.doubleValue }
            download = num("dl_throughput")
            upload = num("ul_throughput")
            var r: [(String, String)] = []
            if let rpm = num("responsiveness") ?? num("dl_responsiveness") {
                let label = rpm > 1000 ? "High" : rpm > 200 ? "Medium" : "Low"
                r.append(("Responsiveness", "\(label) (\(Int(rpm)) RPM)"))
            }
            if let latency = num("base_rtt") { r.append(("Idle latency", String(format: "%.0f ms", latency))) }
            if let iface = json["interface_name"] as? String { r.append(("Interface", iface)) }
            if let server = json["test_endpoint"] as? String { r.append(("Server", server)) }
            rows = r
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Disk Speed Test

struct DiskSpeedTool: View {
    @State private var target: URL = FileManager.default.homeDirectoryForCurrentUser
    @State private var sizeGB = 1
    @State private var running = false
    @State private var write: Double?
    @State private var read: Double?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard {
                HStack {
                    Text("Drive")
                    Text(volumeName(target)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose Drive or Folder…") { if let u = FilePicker.folder(message: "Choose a folder on the drive to test") { target = u } }
                }
                Picker("Test size", selection: $sizeGB) { Text("1 GB").tag(1); Text("2 GB").tag(2); Text("5 GB").tag(5) }
                    .pickerStyle(.segmented)
            }
            HStack(spacing: 14) {
                metric("Write", write)
                metric("Read", read)
            }
            ErrorText(message: error)
            HStack {
                if running { ProgressView().controlSize(.small); Text("Testing…").foregroundStyle(.secondary) }
                Spacer()
                Button("Run Test") { run() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(running)
            }
        }
    }

    private func volumeName(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? url.path
    }

    private func metric(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.0f", $0) } ?? "–").font(.system(size: 40, weight: .semibold, design: .rounded))
            Text("MB/s").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func run() {
        running = true; write = nil; read = nil; error = nil
        let dir = target, bytes = sizeGB * 1024 * 1024 * 1024
        Task.detached(priority: .userInitiated) {
            let result = Self.measure(in: dir, bytes: bytes)
            await MainActor.run {
                switch result {
                case .success(let (w, r)): write = w; read = r
                case .failure(let e): error = e.localizedDescription
                }
                running = false
            }
        }
    }

    nonisolated static func measure(in dir: URL, bytes: Int) -> Result<(Double, Double), Error> {
        let file = dir.appendingPathComponent(".toolnest-speedtest-\(UUID().uuidString)")
        defer { unlink(file.path) }
        let block = 8 * 1024 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: block, alignment: 4096)
        defer { buffer.deallocate() }
        arc4random_buf(buffer, block)

        let fd = open(file.path, O_CREAT | O_WRONLY | O_TRUNC, 0o600)
        guard fd >= 0 else { return .failure(ToolError("Can't write to that folder.")) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var start = Date()
        var written = 0
        while written < bytes {
            let n = Darwin.write(fd, buffer, block)
            if n <= 0 { close(fd); return .failure(ToolError("Not enough free space for the test.")) }
            written += n
        }
        fsync(fd)
        close(fd)
        let writeSpeed = Double(written) / 1_048_576 / Date().timeIntervalSince(start)

        let rfd = open(file.path, O_RDONLY)
        guard rfd >= 0 else { return .failure(ToolError("Couldn't read the test file.")) }
        _ = fcntl(rfd, F_NOCACHE, 1)
        start = Date()
        var readBytes = 0
        while true {
            let n = Darwin.read(rfd, buffer, block)
            if n <= 0 { break }
            readBytes += n
        }
        close(rfd)
        let readSpeed = Double(readBytes) / 1_048_576 / Date().timeIntervalSince(start)
        return .success((writeSpeed, readSpeed))
    }
}

// MARK: - Wi-Fi Password & QR

struct WifiPasswordTool: View {
    @State private var networks: [String] = []
    @State private var ssid = ""
    @State private var password = ""
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionsCard(title: "Network") {
                if networks.isEmpty {
                    TextField("Network name", text: $ssid)
                } else {
                    Picker("Saved network", selection: $ssid) { ForEach(networks, id: \.self) { Text($0).tag($0) } }
                }
                HStack {
                    if loading { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Show Password") { Task { await reveal() } }.buttonStyle(.borderedProminent).disabled(ssid.isEmpty || loading)
                }
                Text("macOS asks for your Mac password before revealing a saved Wi-Fi password.").font(.caption).foregroundStyle(.secondary)
            }
            ErrorText(message: error)
            if !password.isEmpty {
                Card {
                    HStack {
                        Text("Password").foregroundStyle(.secondary)
                        Text(password).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("Copy") { Clipboard.copy(password) }
                    }
                }
                if let cg = try? ImageOps.qrCode(QRCodeTool.wifiPayload(ssid: ssid, password: password, security: "WPA", hidden: false)) {
                    Text("Scan to join").font(.headline)
                    QRResult(image: cg, name: "Wi-Fi \(ssid)")
                }
            }
        }
        .task { await loadNetworks() }
        .onChange(of: ssid) { _, _ in password = "" }
    }

    private func loadNetworks() async {
        let iface = CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
        guard let out = try? await ProcessRunner.run(ProcessRunner.tool("/usr/sbin/networksetup"), ["-listpreferredwirelessnetworks", iface]) else { return }
        networks = out.stdout.split(separator: "\n").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let current = CWWiFiClient.shared().interface()?.ssid(), networks.contains(current) { ssid = current } else { ssid = networks.first ?? "" }
    }

    private func reveal() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let out = try await ProcessRunner.run(ProcessRunner.tool("/usr/bin/security"), ["find-generic-password", "-D", "AirPort network password", "-a", ssid, "-w"])
            guard out.succeeded else { throw ToolError("No saved password found for “\(ssid)”, or access was denied.") }
            password = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Eject All Disks

enum EjectAll {
    static func ejectable() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey, .volumeIsLocalKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            if v.volumeIsRootFileSystem == true { return false }
            if url.path.hasPrefix("/System") { return false }
            return v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false || v.volumeIsLocal == false
        }
    }

    @MainActor @discardableResult
    static func run() async -> [(URL, String?)] {
        var results: [(URL, String?)] = []
        for url in ejectable() {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                results.append((url, nil))
            } catch {
                results.append((url, error.localizedDescription))
            }
        }
        return results
    }
}

struct EjectDisksTool: View {
    @State private var volumes: [URL] = []
    @State private var results: [(URL, String?)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if volumes.isEmpty && results.isEmpty {
                ContentUnavailableView("Nothing to eject", systemImage: "externaldrive.badge.checkmark", description: Text("No external drives, cards or disk images are mounted."))
            }
            ForEach(volumes, id: \.self) { v in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: v.path)).resizable().frame(width: 28, height: 28)
                    Text(v.lastPathComponent)
                    Spacer()
                }
            }
            ForEach(Array(results.enumerated()), id: \.offset) { _, r in
                Label(r.1 == nil ? "Ejected \(r.0.lastPathComponent)" : "\(r.0.lastPathComponent): \(r.1!)",
                      systemImage: r.1 == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.1 == nil ? .green : .orange)
            }
            HStack {
                Button("Refresh") { volumes = EjectAll.ejectable() }
                Spacer()
                Button("Eject All") { Task { results = await EjectAll.run(); volumes = EjectAll.ejectable() } }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(volumes.isEmpty)
            }
            Text("If a drive is busy, quit the app using it and try again.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { volumes = EjectAll.ejectable() }
    }
}

// MARK: - Presentation Mode

@MainActor @Observable
final class PresentationMode {
    static let shared = PresentationMode()
    var hideIcons = true
    var hideDock = true
    var keepAwake = true
    var hideOtherApps = false
    private(set) var isOn = false
    private var dockWasHidden = false
    private var iconsWereHidden = false

    func turnOn() async {
        dockWasHidden = Self.dockAutohide()
        iconsWereHidden = Self.desktopIconsHidden()
        if hideIcons && !iconsWereHidden { await Self.setDesktopIcons(visible: false) }
        if hideDock && !dockWasHidden { Self.setDockAutohide(true) }
        if keepAwake { KeepAwake.shared.start(minutes: 0) }
        if hideOtherApps { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }.forEach { $0.hide() } }
        isOn = true
    }

    func turnOff() async {
        if hideIcons && !iconsWereHidden { await Self.setDesktopIcons(visible: true) }
        if hideDock && !dockWasHidden { Self.setDockAutohide(false) }
        if keepAwake { KeepAwake.shared.stop() }
        isOn = false
    }

    static func desktopIconsHidden() -> Bool {
        UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool == false
    }

    static func setDesktopIcons(visible: Bool) async {
        _ = try? await ProcessRunner.run(ProcessRunner.tool("/usr/bin/defaults"), ["write", "com.apple.finder", "CreateDesktop", "-bool", visible ? "true" : "false"])
        _ = try? await ProcessRunner.run(ProcessRunner.tool("/usr/bin/killall"), ["Finder"])
    }

    static func dockAutohide() -> Bool {
        UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
    }

    static func setDockAutohide(_ on: Bool) {
        let script = NSAppleScript(source: "tell application \"System Events\" to set autohide of dock preferences to \(on)")
        var err: NSDictionary?
        script?.executeAndReturnError(&err)
    }
}

struct PresentationModeTool: View {
    @State private var mode = PresentationMode.shared
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack {
                    Image(systemName: mode.isOn ? "person.wave.2.fill" : "rectangle.on.rectangle").font(.system(size: 30))
                        .foregroundStyle(mode.isOn ? Theme.brand : .secondary)
                    VStack(alignment: .leading) {
                        Text(mode.isOn ? "Presentation Mode is on" : "Get your screen ready to share").font(.title3.weight(.semibold))
                        Text(mode.isOn ? "Turn it off when you're done to restore everything." : "Hides clutter and keeps your Mac awake during calls and demos.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button(mode.isOn ? "Turn Off" : "Turn On") {
                        busy = true
                        Task { if mode.isOn { await mode.turnOff() } else { await mode.turnOn() }; busy = false }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
                }
            }
            OptionsCard {
                Toggle("Hide desktop icons", isOn: $mode.hideIcons)
                Toggle("Hide the Dock", isOn: $mode.hideDock)
                Toggle("Keep the Mac awake", isOn: $mode.keepAwake)
                Toggle("Hide other apps' windows", isOn: $mode.hideOtherApps)
            }
            .disabled(mode.isOn)
            Text("Hiding the Dock asks once for permission to control System Events. Turn on Do Not Disturb from Control Center to silence notifications.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
