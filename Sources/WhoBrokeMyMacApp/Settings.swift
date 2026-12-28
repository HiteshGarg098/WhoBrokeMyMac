import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement
import SwiftUI

struct Shortcut: Codable, Equatable {
    var key: UInt32, modifiers: UInt32
    var label: String
    static let standard = Shortcut(key: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥W")

    init(key: UInt32, modifiers: UInt32, label: String) { self.key = key; self.modifiers = modifiers; self.label = label }

    /// Nil unless it holds Control, Option or Command, so it can't swallow ordinary typing.
    init?(_ e: NSEvent) {
        let f = e.modifierFlags
        guard !f.intersection([.control, .option, .command]).isEmpty else { return nil }
        var m = 0, s = ""
        for (flag, code, sign) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where f.contains(flag) {
            m |= code; s += sign
        }
        let named = [49: "Space", 36: "Return", 48: "Tab", 123: "←", 124: "→", 125: "↓", 126: "↑", 51: "Delete"][Int(e.keyCode)]
        guard let key = named ?? e.characters(byApplyingModifiers: [])?.uppercased(), !key.isEmpty else { return nil }
        self.init(key: UInt32(e.keyCode), modifiers: UInt32(m), label: s + key)
    }
}

enum ScreenChoice: String, CaseIterable {
    case active, builtIn, main
    var title: String { switch self { case .active: "The one I'm using"; case .builtIn: "Built-in display"; case .main: "Main display" } }

    @MainActor var screen: NSScreen? {
        switch self {
        case .active: NSScreen.main ?? NSScreen.screens.first
        case .main: NSScreen.screens.first
        case .builtIn: NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32).map { CGDisplayIsBuiltin($0) != 0 } ?? false
        } ?? NSScreen.main ?? NSScreen.screens.first
        }
    }
}

/// What opens the panel.
enum Opener: String, CaseIterable {
    case both, notch, shortcut
    var title: String { switch self { case .both: "Notch and keyboard shortcut"; case .notch: "Notch only"; case .shortcut: "Keyboard shortcut only" } }
    var detail: String {
        switch self {
        case .both: "Point at the notch to peek and click it to open, or use the shortcut."
        case .notch: "Point at the notch to peek, and click it to open."
        case .shortcut: "The notch ignores pointing and clicking. Alerts still appear, and you can click one to open it. Right-click the notch for Settings."
        }
    }
}

/// Such as "Mac16,12". Settings can be copied to a new Mac, so what was seen on the old one mustn't count there.
let macModel: String = {
    var n = 0; sysctlbyname("hw.model", nil, &n, nil, 0)
    var b = [UInt8](repeating: 0, count: n); sysctlbyname("hw.model", &b, &n, nil, 0)
    return String(decoding: b.prefix { $0 != 0 }, as: UTF8.self)
}()

/// The only thing WhoBrokeMyMac saves.
@MainActor @Observable
final class Settings {
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored var onChange: () -> Void = {}

    /// App id to name.
    var ignored: [String: String] { didSet { store.set(ignored, forKey: "ignored"); onChange() } }
    var glowOnly: Bool { didSet { store.set(glowOnly, forKey: "glowOnly"); onChange() } }
    /// A moment in the notch when a Claude session stops after working for a while.
    var tellsAboutClaude: Bool { didSet { store.set(tellsAboutClaude, forKey: "tellsAboutClaude") } }
    /// Keep awake keeps the screen on too.
    var awakeScreen: Bool { didSet { store.set(awakeScreen, forKey: "awakeScreen"); onChange() } }
    var screen: ScreenChoice { didSet { store.set(screen.rawValue, forKey: "screen"); onChange() } }
    var shortcut: Shortcut { didSet { store.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut"); onChange() } }
    /// Another app already holds the shortcut.
    var shortcutIsTaken = false
    var home: Home { didSet { store.set(home.rawValue, forKey: "home"); onChange() } }
    /// Whether a notch has ever been seen on this Mac. Remembered, because a closed MacBook hides its own.
    var hasNotch: Bool { didSet { store.set(hasNotch ? macModel : nil, forKey: "notchedMac"); onChange() } }
    /// Where it really lives. Without a notch that is the menu bar, whatever was chosen before.
    var livesIn: Home { hasNotch ? home : .menuBar }
    /// Keeps the pill beside a real notch when an app fills the screen and the menu bar is hidden.
    var pillInFullScreen: Bool { didSet { store.set(pillInFullScreen, forKey: "pillInFullScreen"); onChange() } }
    var sharing: Sharing { didSet { store.set(sharing.rawValue, forKey: "sharing"); onChange() } }
    /// The welcome has been seen, or wasn't needed.
    var hasWelcomed: Bool { didSet { store.set(hasWelcomed, forKey: "hasWelcomed") } }
    var opener: Opener { didSet { store.set(opener.rawValue, forKey: "opener"); onChange() } }
    /// Whether pointing at the notch or clicking it does anything. It always does if the shortcut can't work, so there is a way in.
    var notchOpens: Bool { !hasNotch || opener != .shortcut || shortcutIsTaken }
    /// Nil when the keys should be left to other apps.
    var activeShortcut: Shortcut? { opener == .notch ? nil : shortcut }

    /// The app was called Loadlings until 27 December 2026. Brings its settings along, once.
    static func moveIn(from old: String = "app.loadlings.notch", to store: UserDefaults) {
        guard !store.bool(forKey: "movedIn") else { return }
        for (k, v) in UserDefaults.standard.persistentDomain(forName: old) ?? [:]
        where ["ignored", "glowOnly", "tellsAboutClaude", "awakeScreen", "screen", "shortcut"].contains(k) && store.object(forKey: k) == nil { store.set(v, forKey: k) }
        store.set(true, forKey: "movedIn")
    }

    init(store: UserDefaults = .standard) {
        self.store = store
        ignored = store.dictionary(forKey: "ignored") as? [String: String] ?? [:]
        glowOnly = store.bool(forKey: "glowOnly")
        tellsAboutClaude = store.object(forKey: "tellsAboutClaude") as? Bool ?? false
        awakeScreen = store.bool(forKey: "awakeScreen")
        screen = store.string(forKey: "screen").flatMap(ScreenChoice.init) ?? .active
        // "inMenuBar" was used for a few hours on 27 December 2026.
        home = store.string(forKey: "home").flatMap(Home.init) ?? (store.bool(forKey: "inMenuBar") ? .menuBar : .notch)
        hasNotch = store.string(forKey: "notchedMac") == macModel
        pillInFullScreen = store.object(forKey: "pillInFullScreen") as? Bool ?? false
        sharing = store.string(forKey: "sharing").flatMap(Sharing.init) ?? .ask
        hasWelcomed = store.bool(forKey: "hasWelcomed")
        opener = store.string(forKey: "opener").flatMap(Opener.init) ?? .both
        shortcut = store.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
    }
}

/// macOS keeps this setting, so always ask it instead of remembering.
@MainActor
enum LaunchAtLogin {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static func set(_ on: Bool) throws { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
}

@MainActor
final class SettingsWindow {
    private(set) var window: NSWindow?

    /// In the middle of the screen being used, every time.
    func show(_ settings: Settings) {
        let w = window ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if window == nil {
            let view = NSHostingView(rootView: SettingsView(settings: settings))
            view.sizingOptions = []
            w.contentView = view
            w.title = "WhoBrokeMyMac Settings"
            w.isReleasedWhenClosed = false
            window = w
        }
        if let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            w.setFrame(Self.frame(on: s.visibleFrame, below: NotchLayout(s, forceVirtual: false).frame(.peek).minY), display: true)
        }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    /// Short enough to stay clear of a peek or an alert, whose lower edge is `below`. The rest scrolls.
    static func frame(on visible: CGRect, below: CGFloat) -> CGRect {
        let h = min(640, max(360, 2 * (below - 8 - visible.midY)), visible.height), w: CGFloat = 460
        return CGRect(x: visible.midX - w / 2, y: visible.midY - h / 2, width: w, height: h).integral
    }

    var contentView: NSView? { window?.contentView }
    func close() { window?.close() }
}

struct SettingsView: View {
    @Bindable var settings: Settings
    @State private var login = LaunchAtLogin.status
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: { setLogin($0) }))
                if login == .requiresApproval {
                    HStack {
                        Text("macOS needs you to allow this.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Picker("Show on", selection: $settings.screen) { ForEach(ScreenChoice.allCases, id: \.self) { Text($0.title) } }
                if settings.hasNotch { Picker("Live in", selection: $settings.home) { ForEach(Home.allCases, id: \.self) { Text($0.title) } } }
                switch settings.livesIn {
                case .menuBar where !settings.hasNotch: Text("Click the pill in the menu bar to open WhoBrokeMyMac, and right-click it for Settings and Quit. If the menu bar is full, the pill sits at the top centre of the screen.").foregroundStyle(.secondary)
                case .notch: EmptyView()
                case .menuBar: Text("Click the pill to open WhoBrokeMyMac, and right-click it for Settings and Quit. If the menu bar is full, it stays in the notch.").foregroundStyle(.secondary)
                case .both: Text("Click the pill to open WhoBrokeMyMac, and right-click it for Settings and Quit. Alerts and the shortcut use the notch.").foregroundStyle(.secondary)
                }
                if settings.livesIn != .menuBar {
                    Picker("If another app uses the notch", selection: $settings.sharing) { ForEach(Sharing.allCases, id: \.self) { Text($0.title) } }
                    if settings.sharing == .aside { Text("Goes back to the notch when that app quits. If the menu bar is full, it stays in the notch.").foregroundStyle(.secondary) }
                }
                if settings.hasNotch, settings.home != .notch || settings.sharing == .aside {
                    Toggle("Show the pill over full-screen apps", isOn: $settings.pillInFullScreen)
                    if !settings.pillInFullScreen { Text("In full screen it hides with the menu bar, like other menu bar icons.").foregroundStyle(.secondary) }
                }
            }
            Section {
                if settings.hasNotch {
                    Picker("Open with", selection: $settings.opener) { ForEach(Opener.allCases, id: \.self) { Text($0.title) } }
                } else {
                    Toggle("Open with a keyboard shortcut too", isOn: Binding(get: { settings.opener != .notch }, set: { settings.opener = $0 ? .both : .notch }))
                }
                if settings.opener != .notch { LabeledContent("Shortcut") { Recorder(settings: settings) } }
                if settings.shortcutIsTaken {
                    Text("Another app already uses \(settings.shortcut.label). Choose a different one." + (settings.hasNotch && settings.opener == .shortcut ? " Until then, the notch still opens WhoBrokeMyMac." : "")).foregroundStyle(.red)
                }
            } header: { Text("Opening") } footer: { Text(!settings.hasNotch ? "Clicking the pill always works." : settings.opener.detail + (settings.opener == .shortcut && settings.home != .notch ? " Clicking the pill always works." : "")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Section {
                Picker("When an app strains your Mac", selection: $settings.glowOnly) {
                    Text("Name it").tag(false)
                    Text("Only glow red").tag(true)
                }
                if settings.ignored.isEmpty {
                    Text("To stop alerts about an app, open it in WhoBrokeMyMac and choose Ignore.").foregroundStyle(.secondary)
                } else {
                    ForEach(settings.ignored.sorted { $0.value < $1.value }, id: \.key) { id, name in
                        LabeledContent("Ignoring \(name)") { Button("Stop ignoring") { settings.ignored[id] = nil }.accessibilityLabel("Stop ignoring \(name)") }
                    }
                }
                Toggle("Say when Claude Code finishes or needs you", isOn: $settings.tellsAboutClaude)
                if settings.tellsAboutClaude { Text("Reads each open session's status and folder, never the conversation.").foregroundStyle(.secondary) }
            } header: { Text("Alerts") }
            Section {
                Toggle("Keep the screen on too", isOn: $settings.awakeScreen)
            } header: { Text("Keep awake") }
            Section { Button("Quit WhoBrokeMyMac") { NSApp.terminate(nil) } }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login = LaunchAtLogin.status }
    }

    private func setLogin(_ on: Bool) {
        problem = nil
        do { try LaunchAtLogin.set(on) } catch { problem = "macOS couldn't change this: \(error.localizedDescription)" }
        login = LaunchAtLogin.status
    }
}

private struct Recorder: View {
    let settings: Settings
    @State private var monitor: Any?

    var body: some View {
        HStack {
            if settings.shortcut != .standard, monitor == nil { Button("Reset") { settings.shortcut = .standard } }
            Button(monitor == nil ? settings.shortcut.label : "Press new keys") { monitor == nil ? record() : stop() }
                .accessibilityLabel(monitor == nil ? "Shortcut, \(settings.shortcut.label). Change" : "Press new keys, or Escape to cancel")
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop() } else if let s = Shortcut(e) { settings.shortcut = s; stop() } else { NSSound.beep() }
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
}
