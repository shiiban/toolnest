import SwiftUI
import AppKit
import CoreGraphics

// MARK: - Login & Background Items (read-only)

struct LaunchItem: Identifiable {
    var id: String { plist.path }
    let plist: URL
    let label: String
    let program: String
    let runAtLoad: Bool
    let keepAlive: Bool
    let disabled: Bool
    let scope: String
    let owner: String
}

enum LaunchItems {
    static let locations: [(String, URL)] = [
        ("Your login (LaunchAgents)", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")),
        ("All users (LaunchAgents)", URL(fileURLWithPath: "/Library/LaunchAgents")),
        ("System helpers (LaunchDaemons)", URL(fileURLWithPath: "/Library/LaunchDaemons")),
    ]

    static func load() -> [LaunchItem] {
        var items: [LaunchItem] = []
        for (scope, dir) in locations {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: file),
                      let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                let label = dict["Label"] as? String ?? file.deletingPathExtension().lastPathComponent
                let program = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.joined(separator: " ") ?? "—"
                let keepAlive: Bool = (dict["KeepAlive"] as? Bool) ?? (dict["KeepAlive"] is [String: Any])
                items.append(LaunchItem(plist: file, label: label, program: program,
                                        runAtLoad: dict["RunAtLoad"] as? Bool ?? false, keepAlive: keepAlive,
                                        disabled: dict["Disabled"] as? Bool ?? false, scope: scope, owner: owner(label: label, program: program)))
            }
        }
        return items.sorted { ($0.scope, $0.owner.lowercased(), $0.label) < ($1.scope, $1.owner.lowercased(), $1.label) }
    }

    /// Best guess at who installed it: the reverse-DNS vendor in the label, else the app bundle in the program path.
    static func owner(label: String, program: String) -> String {
        let parts = label.split(separator: ".")
        if parts.count >= 2, ["com", "org", "net", "io", "de", "co", "us", "app"].contains(parts[0].lowercased()) {
            return parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        }
        if let range = program.range(of: #"[^/]+\.app"#, options: .regularExpression) {
            return String(program[range].dropLast(4))
        }
        return parts.first.map(String.init) ?? label
    }
}

struct LoginItemsTool: View {
    @State private var items: [LaunchItem] = []

    var body: some View {
        let groups = Dictionary(grouping: items, by: \.scope)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Background helpers that start on their own. This list is read-only.").foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { items = LaunchItems.load() }
                Button("Open Login Items Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand)
            }
            ForEach(LaunchItems.locations.map(\.0), id: \.self) { scope in
                let list = groups[scope] ?? []
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(scope)  ·  \(list.count)").font(.headline)
                        if list.isEmpty { Text("None").foregroundStyle(.secondary) }
                        ForEach(list) { item in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: item.scope.contains("Daemons") ? "gearshape.2" : "person.crop.circle.badge.clock")
                                    .foregroundStyle(.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.owner).fontWeight(.medium)
                                        Text(item.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Text(item.program).font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary)
                                        .lineLimit(1).truncationMode(.middle)
                                    HStack(spacing: 6) {
                                        if item.runAtLoad { tag("Starts at login") }
                                        if item.keepAlive { tag("Kept running") }
                                        if item.disabled { tag("Disabled") }
                                    }
                                }
                                Spacer()
                                Button { NSWorkspace.shared.activateFileViewerSelecting([item.plist]) } label: { Image(systemName: "magnifyingglass") }
                                    .buttonStyle(.borderless).help("Reveal the .plist in Finder")
                            }
                        }
                    }
                }
            }
            Text("To turn helpers on or off, use Login Items & Extensions in System Settings, or the app that installed them.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { items = LaunchItems.load() }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
            .background(Theme.rowHighlight, in: Capsule())
    }
}

// MARK: - Dead Pixel Test

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class PixelTestController {
    static let shared = PixelTestController()
    static let colors: [(String, Color)] = [("Black", .black), ("White", .white), ("Red", .red), ("Green", .green),
                                             ("Blue", .blue), ("Gray", Color(white: 0.5))]
    private var window: NSWindow?
    private var monitor: Any?
    private let state = PixelTestState()

    func start(on screen: NSScreen) {
        stop()
        state.index = 0
        let w = KeyWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        w.level = .screenSaver
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.contentView = NSHostingView(rootView: PixelTestView(state: state))
        w.setFrame(screen.frame, display: true)
        window = w
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        NSCursor.hide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown:
                switch event.keyCode {
                case 53: self.stop()                                   // Esc
                case 123, 126: self.step(-1)                           // ← ↑
                default: self.step(1)                                  // → ↓ space, anything else
                }
            case .rightMouseDown: self.step(-1)
            default: self.step(1)
            }
            return nil
        }
    }

    private func step(_ delta: Int) {
        state.index = (state.index + delta + Self.colors.count) % Self.colors.count
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if window != nil { NSCursor.unhide() }
        window?.orderOut(nil)
        window = nil
    }
}

@MainActor @Observable
final class PixelTestState { var index = 0 }

private struct PixelTestView: View {
    let state: PixelTestState
    @State private var showHint = true
    var body: some View {
        let color = PixelTestController.colors[state.index]
        color.1.ignoresSafeArea()
            .overlay(alignment: .bottom) {
                if showHint {
                    Text("\(color.0) · click or → for the next color · Esc to finish")
                        .font(.system(size: 14, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule()).padding(40)
                }
            }
            .task { try? await Task.sleep(for: .seconds(3)); withAnimation { showHint = false } }
    }
}

struct DeadPixelTestTool: View {
    @State private var screenIndex = 0
    var body: some View {
        let screens = NSScreen.screens
        VStack(alignment: .leading, spacing: 14) {
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Fills the screen with solid colors so stuck or dead pixels stand out.")
                    Text("Click or press → for the next color, ← to go back, Esc to finish. Clean the screen first so dust isn't mistaken for a pixel.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                if screens.count > 1 {
                    Picker("Display", selection: $screenIndex) {
                        ForEach(Array(screens.enumerated()), id: \.offset) { i, s in Text(s.localizedName).tag(i) }
                    }
                    .frame(maxWidth: 320)
                }
                Spacer()
                Button("Start Test") {
                    let s = screens.indices.contains(screenIndex) ? screens[screenIndex] : (NSScreen.main ?? screens[0])
                    PixelTestController.shared.start(on: s)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand).controlSize(.large)
            }
            HStack(spacing: 6) {
                ForEach(PixelTestController.colors, id: \.0) { c in
                    RoundedRectangle(cornerRadius: 4).fill(c.1).frame(width: 34, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.panelStroke))
                }
            }
        }
    }
}

// MARK: - Clean Keyboard

@MainActor @Observable
final class KeyboardLock {
    static let shared = KeyboardLock()
    private(set) var isLocked = false
    private(set) var remaining = 0
    private(set) var holdProgress = 0.0
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var cmdDownSince: Date?
    private var overlay: NSPanel?

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    func lock(seconds: Int) -> String? {
        guard !isLocked else { return nil }
        guard Self.hasAccessibility else { return "Toolnest needs Accessibility permission to block the keyboard." }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        var mask: CGEventMask = types.reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) }
        mask |= 1 << 14 // NX_SYSDEFINED: media, brightness and volume keys
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: keyboardLockCallback, userInfo: nil) else {
            return "macOS didn't allow Toolnest to block input. Check Accessibility permission and try again."
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isLocked = true
        remaining = seconds
        cmdDownSince = nil
        holdProgress = 0
        showOverlay()
        let started = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(started: started, total: seconds) }
        }
        return nil
    }

    private func tick(started: Date, total: Int) {
        remaining = max(0, total - Int(Date().timeIntervalSince(started)))
        if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) } // re-arm after a system timeout
        let cmdHeld = CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
        if cmdHeld {
            if cmdDownSince == nil { cmdDownSince = Date() }
            holdProgress = min(1, Date().timeIntervalSince(cmdDownSince!) / 3)
        } else {
            cmdDownSince = nil; holdProgress = 0
        }
        if remaining == 0 || holdProgress >= 1 { unlock() }
    }

    func unlock() {
        timer?.invalidate(); timer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        isLocked = false
        overlay?.orderOut(nil); overlay = nil
    }

    private func showOverlay() {
        let p = FloatingPanel(size: NSSize(width: 420, height: 170), radius: 20)
        p.level = .screenSaver
        p.allowsKey = false
        p.isMovableByWindowBackground = false
        p.setGlassContent(KeyboardLockOverlay(lock: self), radius: 20)
        p.centerOnActiveScreen()
        p.orderFrontRegardless()
        overlay = p
    }
}

/// Swallows every event while the lock is on; macOS calls this on the main run loop.
private func keyboardLockCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { return Unmanaged.passUnretained(event) }
    return nil
}

private struct KeyboardLockOverlay: View {
    let lock: KeyboardLock
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "keyboard.badge.ellipsis").font(.system(size: 30)).foregroundStyle(Theme.brand)
            Text("Keyboard and clicks are locked").font(.headline)
            Text("Unlocks in \(lock.remaining) s · hold ⌘ for 3 s to unlock now").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            ProgressView(value: lock.holdProgress).frame(width: 220).opacity(lock.holdProgress > 0 ? 1 : 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CleanKeyboardTool: View {
    @State private var lock = KeyboardLock.shared
    @State private var seconds = 60
    @State private var trusted = KeyboardLock.hasAccessibility
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !trusted {
                Panel {
                    HStack {
                        Image(systemName: "hand.raised").foregroundStyle(.orange)
                        Text("Toolnest needs Accessibility permission to block keys and clicks while you clean.")
                        Spacer()
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Wipe your keyboard and trackpad without typing or clicking anything by accident.")
                    Text("Keys, clicks and scrolling are ignored until the timer runs out. Hold ⌘ for 3 seconds to unlock early. The pointer still moves.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Picker("Unlock after", selection: $seconds) {
                    Text("30 seconds").tag(30); Text("1 minute").tag(60); Text("2 minutes").tag(120)
                }
                .pickerStyle(.segmented).frame(maxWidth: 360)
                Spacer()
                Button(lock.isLocked ? "Locked · \(lock.remaining) s" : "Lock Keyboard") { error = lock.lock(seconds: seconds) }
                    .buttonStyle(.borderedProminent).tint(Theme.brand).controlSize(.large).disabled(lock.isLocked || !trusted)
            }
            ErrorText(message: error)
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = KeyboardLock.hasAccessibility }
    }
}

// MARK: - Display Control

struct DisplayInfo: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let isMain: Bool
}

struct DisplayModeOption: Identifiable, Hashable {
    let mode: CGDisplayMode
    var id: String { "\(mode.width)x\(mode.height)@\(mode.refreshRate)-\(mode.pixelWidth)-\(mode.ioDisplayModeID)" }
    var isHiDPI: Bool { mode.pixelWidth > mode.width }
    var title: String {
        let hz = mode.refreshRate > 0 ? " · \(Int(mode.refreshRate.rounded())) Hz" : ""
        return "\(mode.width) × \(mode.height)\(hz)\(isHiDPI ? " · Retina" : "")"
    }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum Displays {
    static func list() -> [DisplayInfo] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.map { id in
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            return DisplayInfo(id: id, name: screen?.localizedName ?? "Display \(id)", isMain: CGDisplayIsMain(id) != 0)
        }
    }

    static func modes(_ id: CGDirectDisplayID) -> [DisplayModeOption] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        var seen = Set<String>(), result: [DisplayModeOption] = []
        for mode in all where mode.isUsableForDesktopGUI() {
            let option = DisplayModeOption(mode: mode)
            let key = "\(mode.width)x\(mode.height)@\(Int(mode.refreshRate.rounded()))-\(option.isHiDPI)"
            if seen.insert(key).inserted { result.append(option) }
        }
        return result.sorted { ($0.mode.width, $0.mode.height, $0.isHiDPI ? 1 : 0, $0.mode.refreshRate) > ($1.mode.width, $1.mode.height, $1.isHiDPI ? 1 : 0, $1.mode.refreshRate) }
    }

    static func current(_ id: CGDirectDisplayID) -> CGDisplayMode? { CGDisplayCopyDisplayMode(id) }

    static func apply(_ mode: CGDisplayMode, to id: CGDirectDisplayID) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }
}

struct DisplayControlTool: View {
    @State private var displays: [DisplayInfo] = []
    @State private var selected: CGDirectDisplayID = CGMainDisplayID()
    @State private var options: [DisplayModeOption] = []
    @State private var current: DisplayModeOption?
    @State private var previous: CGDisplayMode?
    @State private var confirmUntil: Date?
    @State private var now = Date()
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Display", selection: $selected) {
                ForEach(displays) { d in Text(d.name + (d.isMain ? " (main)" : "")).tag(d.id) }
            }
            .frame(maxWidth: 380)
            if let current { Panel { InfoGrid(rows: [("Current", current.title), ("Pixels", "\(current.mode.pixelWidth) × \(current.mode.pixelHeight)")]) } }
            if let confirmUntil {
                let left = max(0, Int(confirmUntil.timeIntervalSince(now).rounded(.up)))
                Panel {
                    HStack {
                        Text("Keep this resolution? Reverting in \(left) s.").monospacedDigit()
                        Spacer()
                        Button("Revert") { revert() }
                        Button("Keep") { self.confirmUntil = nil; previous = nil }.buttonStyle(.borderedProminent).tint(Theme.brand)
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(options) { option in
                        HStack {
                            Image(systemName: option == current ? "checkmark.circle.fill" : "circle").foregroundStyle(option == current ? Theme.brand : .secondary)
                            Text(option.title)
                            Spacer()
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(option == current ? Theme.rowHighlight : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                        .onTapGesture { switchTo(option) }
                    }
                }
            }
            .frame(minHeight: 220, maxHeight: 420)
            HStack {
                if previous != nil && confirmUntil == nil { Button("Revert to Previous") { revert() } }
                Spacer()
                Button("Refresh") { load() }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            Text("If a mode doesn't display properly, wait 15 seconds: Toolnest switches back on its own.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: load)
        .onChange(of: selected) { _, _ in refreshModes() }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { t in
            now = t
            if let confirmUntil, t >= confirmUntil { revert() }
        }
    }

    private func load() {
        displays = Displays.list()
        if !displays.contains(where: { $0.id == selected }) { selected = displays.first?.id ?? CGMainDisplayID() }
        refreshModes()
    }

    private func refreshModes() {
        options = Displays.modes(selected)
        current = Displays.current(selected).map(DisplayModeOption.init)
    }

    private func switchTo(_ option: DisplayModeOption) {
        guard option != current, let before = Displays.current(selected) else { return }
        if Displays.apply(option.mode, to: selected) {
            previous = before
            confirmUntil = Date().addingTimeInterval(15)
            message = nil
        } else {
            message = "macOS didn't accept that mode."
        }
        refreshModes()
    }

    private func revert() {
        confirmUntil = nil
        guard let previous else { return }
        message = Displays.apply(previous, to: selected) ? "Switched back." : "Couldn't switch back. Use System Settings › Displays."
        self.previous = nil
        refreshModes()
    }
}
