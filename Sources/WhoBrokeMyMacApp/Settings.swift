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
        tellsAboutClaude = store.object(forKey: "tellsAboutClaude") as? Bool ?? true
        awakeScreen = store.bool(forKey: "awakeScreen")
        screen = store.string(forKey: "screen").flatMap(ScreenChoice.init) ?? .active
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
    private var window: NSWindow?

    func show(_ settings: Settings) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings)))
            w.title = "WhoBrokeMyMac Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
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
                Toggle("Open at login", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: setLogin))
                if login == .requiresApproval {
                    HStack {
                        Text("macOS needs you to allow this.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                LabeledContent("Shortcut") { Recorder(settings: settings) }
                if settings.shortcutIsTaken { Text("Another app already uses \(settings.shortcut.label). Choose a different one.").foregroundStyle(.red) }
                Picker("Show on", selection: $settings.screen) { ForEach(ScreenChoice.allCases, id: \.self) { Text($0.title) } }
            }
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
            } header: { Text("Alerts") }
            Section {
                Toggle("Keep the screen on too", isOn: $settings.awakeScreen)
            } header: { Text("Keep awake") }
        }
        .formStyle(.grouped)
        .frame(width: 440).fixedSize()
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
