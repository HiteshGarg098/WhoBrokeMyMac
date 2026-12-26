import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    var acceptsKeys = false
    /// Returns true if it used the key.
    var onKey: (NSEvent) -> Bool = { _ in false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isMovable = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        setAccessibilityTitle("WhoBrokeMyMac")
    }
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func sendEvent(_ e: NSEvent) { if e.type != .keyDown || !onKey(e) { super.sendEvent(e) } }
}

private final class HoverView<Content: View>: NSHostingView<Content> {
    var onHover: (Bool) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["whobrokemymac"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["whobrokemymac": true]))
        }
    }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); onHover(true) }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); onHover(false) }
}

/// Owns the window and decides which state it is in.
@MainActor
final class NotchController {
    let panel = NotchPanel()
    let model: AppModel
    let settings: Settings
    let settingsWindow = SettingsWindow()
    private let forceVirtual: Bool
    private var pending: Task<Void, Never>?
    private var shrink: Task<Void, Never>?
    private var outside: Any?
    /// Set after closing, so a pointer resting on the notch doesn't reopen it at once.
    private var ignoreHover = false
    private var sight = Sight()
    var log: (String) -> Void = { _ in }

    init(forceVirtual: Bool, settings: Settings) {
        self.forceVirtual = forceVirtual
        self.settings = settings
        model = AppModel(layout: settings.screen.screen.map { NotchLayout($0, forceVirtual: forceVirtual) } ?? .noScreen, settings: settings)
        let view = HoverView(rootView: NotchView(model: model, open: { [weak self] in self?.go(.open) }, showSettings: { [weak self] in self?.showSettings() }))
        view.sizingOptions = []
        view.onHover = { [weak self] in self?.hover($0) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit WhoBrokeMyMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        view.menu = menu
        panel.contentView = view
        panel.onKey = { [weak self] e in
            guard let self, model.state == .open else { return false }
            return model.press(e.keyCode, shift: e.modifierFlags.contains(.shift), command: e.modifierFlags.contains(.command))
        }
        model.onDone = { [weak self] in self?.go(.asleep) }
        model.awake.onChange = { [weak self] in self?.applyAwake() }
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
        model.onSurface = { [weak self] in self?.surface() }
        model.onReading = { [weak self] in self?.followScreen() }

        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followScreen() }
        }
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.see(asleep: paused) } }
        }
        // Command-Tab and swiping between desktops involve no click.
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, pid = app?.processIdentifier, id = app?.bundleIdentifier
            MainActor.assumeIsolated { if pid != getpid() { self?.movedOn(to: id) } }
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.movedOn(to: nil) } }
        // Nobody can see an alert on a locked screen, so don't spend one there.
        for (name, paused) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.go(.asleep); self?.see(locked: paused) }
            }
        }
        see(locked: Sight.isLockedNow)
        place()
        panel.orderFrontRegardless()
        model.start()
    }

    private func see(asleep: Bool) {
        sight.isAsleep = asleep
        // Ask again, in case a lock or unlock was missed.
        see(locked: Sight.isLockedNow)
    }
    private func see(locked: Bool) {
        sight.isLocked = locked
        model.pause(sight.isBlocked)
    }

    func showSettings() { go(.asleep); settingsWindow.show(settings) }

    private var registered: Shortcut?
    private func applySettings() {
        if registered != settings.shortcut {
            registered = settings.shortcut
            settings.shortcutIsTaken = !HotKey.register(settings.shortcut)
        }
        model.awake.setScreen(settings.awakeScreen)
        followScreen()
    }

    private func applyAwake() {
        model.layout.wing = model.awake.isOn ? NotchLayout.wingWidth : 0
        if model.state == .asleep { place() }
    }

    func toggle() { go(model.state == .open ? .asleep : .open) }

    /// Clicks elsewhere that closed the panel. The self-test uses this to tell a person at the Mac from a fault.
    private(set) var outsideClicks = 0

    private func movedOn(to app: String?) {
        guard model.state == .open, !model.isPinned, !model.causedSwitch(to: app) else { return }
        log("moved on" + (app.map { " to " + $0 } ?? ""))
        go(.asleep)
    }

    func go(_ new: NotchState) {
        pending?.cancel()
        let old = model.state
        guard new != old else { return }
        log("\(old) -> \(new)" + (model.notice.map { ": \($0.title). \($0.detail)" } ?? ""))
        // Grow the window first and shrink it last, so the shape always has room to animate.
        shrink?.cancel()
        panel.setFrame(panel.frame.union(model.layout.frame(new)), display: true)
        model.enter(new)
        if new == .open {
            panel.acceptsKeys = true
            panel.makeKeyAndOrderFront(nil)
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.model.isPinned else { return }
                    self.outsideClicks += 1; self.go(.asleep)
                }
            }
        } else if old == .open {
            if let outside { NSEvent.removeMonitor(outside) }
            outside = nil
            panel.acceptsKeys = false
            ignoreHover = true
        }
        shrink = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(480))
            guard let self, !Task.isCancelled else { return }
            panel.setFrame(model.layout.frame(new), display: true)
            // Hand the keyboard back to the app in front.
            if old == .open { panel.orderOut(nil); panel.orderFrontRegardless() }
            if !pointerInside { ignoreHover = false }
        }
    }

    private func surface() {
        // The glow still turns red, so nothing is hidden.
        guard model.state == .asleep, !settings.glowOnly, !FullScreen.isOn(model.layout.screen) else { return }
        go(.surfacing)
        after(5) { $0.pointerInside ? $0.go(.peek) : $0.go(.asleep) }
    }

    func hover(_ inside: Bool) {
        if inside {
            if ignoreHover { return }
            if model.state == .asleep { after(0.15) { if $0.pointerInside { $0.go(.peek) } } }
            else if model.state == .peek { pending?.cancel() }
        } else {
            ignoreHover = false
            if model.state == .asleep { pending?.cancel() }
            if model.state == .peek { after(0.25) { if !$0.pointerInside { $0.go(.asleep) } } }
        }
    }

    /// The top row of the screen counts as inside, although it sits exactly on the frame's edge.
    private var pointerInside: Bool { model.layout.frame(model.state).insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) }

    private func after(_ seconds: Double, _ body: @escaping (NotchController) -> Void) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if let self, !Task.isCancelled { body(self) }
        }
    }

    /// Moves to the screen being used, but only while asleep.
    private func followScreen() {
        guard let s = settings.screen.screen else { return }
        var now = NotchLayout(s, forceVirtual: forceVirtual)
        now.wing = model.layout.wing
        guard now != model.layout, model.state == .asleep || !NSScreen.screens.contains(where: { $0.frame == model.layout.screen }) else { return }
        model.layout = now
        place()
    }

    private func place() {
        // A drawn pill must not cover full-screen video. The real notch is already black there.
        panel.collectionBehavior = model.layout.isVirtual
            ? [.canJoinAllSpaces, .stationary, .ignoresCycle] : [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.setFrame(model.layout.frame(model.state), display: true)
    }
}

/// Whether anyone could see the notch. The screen can wake while the Mac is still locked, so both have to clear.
struct Sight {
    var isAsleep = false, isLocked = false
    var isBlocked: Bool { isAsleep || isLocked }
    static var isLockedNow: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }
}

/// Films, games and presentations take the whole screen, and shouldn't be interrupted.
enum FullScreen {
    @MainActor static func isOn(_ screen: CGRect) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> (Int, CGRect)? in
            guard let layer = w[kCGWindowLayer as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return (layer, r)
        }
        // The window list measures down from the top of the first screen.
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.maxY
        return isOn(CGRect(x: screen.minX, y: top, width: screen.width, height: screen.height), windows)
    }

    /// Full screen has no menu bar and one window reaching both sides and the bottom. A zoomed window keeps its menu bar.
    static func isOn(_ screen: CGRect, _ windows: [(layer: Int, frame: CGRect)]) -> Bool {
        let bar = windows.contains { $0.layer == Int(CGWindowLevelForKey(.mainMenuWindow)) && $0.frame.minY == screen.minY && $0.frame.minX == screen.minX }
        return !bar && windows.contains { $0.layer == 0 && $0.frame.width >= screen.width && $0.frame.maxY >= screen.maxY && $0.frame.minX == screen.minX && $0.frame.minY - screen.minY < 45 }
    }
}
