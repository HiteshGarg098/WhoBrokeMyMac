import AppKit
import SwiftUI
import WhoBrokeMyMacCore

final class NotchPanel: NSPanel {
    var acceptsKeys = false
    /// Returns true if it used the key.
    var onKey: (NSEvent) -> Bool = { _ in false }
    /// Replaced in unit tests, where a real menu ends the test process.
    var showMenu: (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }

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
    override func sendEvent(_ e: NSEvent) {
        // SwiftUI keeps right-clicks to itself, so a menu set on its view never opens.
        if e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control), let menu, let contentView {
            return showMenu(menu, e, contentView)
        }
        if e.type != .keyDown || !onKey(e) { super.sendEvent(e) }
    }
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
    /// Stands in for the real screens in tests. A drawn pill alone means a screen without a notch, on a Mac that has one.
    var notchForTests: Bool?
    private var pending: Task<Void, Never>?
    private var shrink: Task<Void, Never>?
    private var outside: Any?
    /// Set after closing, so a pointer resting on the notch doesn't reopen it at once.
    private var ignoreHover = false
    var sight = Sight()
    /// Stands in for the real pointer in tests.
    var pointerForTests: Bool?
    /// Makes a test's switch look like a swipe, which brings no app forward until it has landed.
    var swipesInTests = false
    var log: (String) -> Void = { _ in }
    let spot = MenuBarSpot()
    /// The second way in, when living in both.
    let pill = NotchPanel()
    /// Opened from the pill while the notch is home. The panel goes back to the notch once it has closed.
    private(set) var isVisiting = false
    private(set) var lastPill: (frame: CGRect, screen: CGRect)?
    /// Replaced in tests.
    var findNeighbour: (CGRect, CGRect) -> Neighbour? = { Neighbour.find(notch: $0, screen: $1) }
    var isFullScreen: (CGRect) -> Bool = { FullScreen.isOn($0) }
    /// The other notch app, once two looks in a row agree. It may show its window for only a moment.
    private(set) var neighbour: Neighbour?
    private var glimpse: Neighbour?
    /// Asked at most once each time WhoBrokeMyMac runs.
    private var hasAsked = false

    init(forceVirtual: Bool, settings: Settings, hasNotch: Bool? = nil) {
        notchForTests = hasNotch ?? (forceVirtual ? true : nil)
        self.forceVirtual = forceVirtual
        self.settings = settings
        model = AppModel(layout: settings.screen.screen.map { NotchLayout($0, forceVirtual: forceVirtual) } ?? .noScreen, settings: settings)
        let view = HoverView(rootView: NotchView(model: model, open: { [weak self] in self?.go(.open) }, click: { [weak self] in self?.click() }, showSettings: { [weak self] in self?.showSettings() }))
        view.sizingOptions = []
        view.onHover = { [weak self] in self?.hover($0) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Restart WhoBrokeMyMac", action: #selector(AppDelegate.restart), keyEquivalent: "")
        menu.addItem(withTitle: "Quit WhoBrokeMyMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        panel.menu = menu
        panel.contentView = view
        let small = HoverView(rootView: PillView(model: model, click: { [weak self] in self?.clickPill() }))
        small.sizingOptions = []
        pill.menu = menu
        spot.menu = menu
        pill.contentView = small
        panel.onKey = { [weak self] e in
            guard let self, model.state == .open else { return false }
            return model.press(e.keyCode, shift: e.modifierFlags.contains(.shift), command: e.modifierFlags.contains(.command))
        }
        model.onPin = { [weak self] in if let self, model.state == .open { tie(!model.isPinned) } }
        model.onDone = { [weak self] in self?.go(.asleep) }
        model.awake.onChange = { [weak self] in self?.applyAwake() }
        lookForNotch()
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
        model.onSurface = { [weak self] in self?.surface() }
        model.onReading = { [weak self] in self?.followScreen(); self?.lookAround() }
        model.onShare = { [weak self] in self?.go(.asleep); self?.settings.sharing = $0 }
        spot.onMove = { [weak self] in self?.followScreen() }
        spot.onClick = { [weak self] in if let self { isAway ? toggle() : clickPill() } }

        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookForNotch(); self?.followScreen() }
        }
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.see(asleep: paused) } }
        }
        // Command-Tab and swiping between desktops involve no click.
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, pid = app?.processIdentifier, id = app?.bundleIdentifier
            MainActor.assumeIsolated { if pid != getpid(), self?.swipesInTests != true { self?.movedOn(to: id) } }
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.changedDesktop(); self?.followScreen() } }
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

    /// Settings and the panel never share the screen: the panel finishes closing first, and opening it closes Settings.
    func showSettings() {
        let isClosed = model.state == .asleep
        go(.asleep)
        opening?.cancel()
        opening = Task { [weak self] in
            if !isClosed { try? await Task.sleep(for: .milliseconds(420)) }
            guard let self, !Task.isCancelled, model.state != .open else { return }
            settingsWindow.show(settings)
        }
    }
    private var opening: Task<Void, Never>?

    private var registered: Shortcut??
    private func applySettings() {
        let keys = settings.activeShortcut
        if registered != .some(keys) {
            registered = .some(keys)
            settings.shortcutIsTaken = !HotKey.register(keys)
        }
        model.awake.setScreen(settings.awakeScreen)
        share()
    }

    private func paintSpot() { spot.paint(isAwake: model.awake.isOn, isStrained: model.isSustained) }

    private func applyAwake() {
        paintSpot()
        model.layout.wing = model.awake.isOn ? NotchLayout.wingWidth : 0
        if model.state == .asleep { place() }
    }

    /// The event being handled and where the pointer is, for the test log.
    private var cause: String { "event \(NSApp.currentEvent.map { "\($0.type.rawValue) from window \($0.windowNumber)" } ?? "none"), pointer \(NSEvent.mouseLocation), panel \(panel.windowNumber)" }

    func toggle() { log("toggled, \(cause)"); go(model.state == .open ? .asleep : .open) }

    /// Clicks elsewhere that closed the panel. The self-test uses this to tell a person at the Mac from a fault.
    private(set) var outsideClicks = 0

    private func movedOn(to app: String?) {
        guard model.state == .open, !model.isPinned, !model.causedSwitch(to: app) else { return }
        log("moved on" + (app.map { " to " + $0 } ?? ""))
        go(.asleep)
    }

    /// Whether the panel belongs to the desktop it was opened on, so a swipe carries it away with that desktop.
    /// macOS only reports a swipe once it has landed. A window on every desktop would ride along and close on top of the next app.
    private var isTied = false
    private func tie(_ on: Bool) {
        isTied = on
        behave(panel, model.layout, isOpen: model.state == .open)
    }

    private func changedDesktop() {
        guard isTied, !panel.isOnActiveSpace else { return movedOn(to: nil) }
        if model.state == .open, model.causedSwitch(to: nil) {
            // Quitting an app brought this desktop up, so the panel follows to show how it went.
            tie(false); panel.makeKeyAndOrderFront(nil); tie(true)
            return
        }
        // Finish closing out of sight. The closed shape comes back once the window is small.
        panel.orderOut(nil)
        if model.state == .open { log("left behind on another desktop"); go(.asleep) }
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
        if new != .asleep, !panel.isVisible { panel.orderFrontRegardless() }
        // The shortcut opens it over a full-screen app even when the pill hides there.
        behave(panel, model.layout, isOpen: new == .open)
        if new == .open {
            opening?.cancel()
            settingsWindow.close()
            panel.acceptsKeys = true
            panel.makeKeyAndOrderFront(nil)
            tie(true)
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
            if old == .open || isTied && new != .open {
                panel.orderOut(nil)
                tie(false)
                panel.orderFrontRegardless()
            }
            if new == .asleep { show(panel, !isHidden(model.layout)) }
            if !pointerInside { ignoreHover = false }
            if new == .asleep, isVisiting { isVisiting = false; followScreen() }
        }
    }

    private func surface() {
        // The glow still turns red, so nothing is hidden.
        guard model.state == .asleep, !settings.glowOnly, !isFullScreen(model.layout.screen) else { return }
        go(.surfacing)
        after(model.notice?.seconds ?? 5) { $0.pointerInside && $0.settings.notchOpens ? $0.go(.peek) : $0.go(.asleep) }
    }

    // MARK: The first launch

    /// Replaced in tests. Silent if macOS's own interface sounds are turned off.
    var playWelcome: () -> Void = {
        if UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool ?? true { NSSound(named: "Glass")?.play() }
    }
    private var welcoming: Task<Void, Never>?

    /// Says hello once. There is no window or Dock icon, so a new person could think nothing happened.
    func welcome() {
        welcoming = Task { [weak self] in
            // The pill needs a moment to find its place in the menu bar.
            var pause = 1.5
            while !Task.isCancelled, self?.settings.hasWelcomed == false {
                try? await Task.sleep(for: .seconds(pause))
                self?.tryWelcome()
                pause = 5
            }
        }
    }

    /// Waits for a moment when someone can see it. Anyone who has opened the panel, or chose to see no messages, doesn't need it.
    func tryWelcome() {
        guard !settings.hasWelcomed else { return }
        if model.state == .open || settings.glowOnly { settings.hasWelcomed = true; return }
        guard model.state == .asleep, !sight.isBlocked, !isFullScreen(model.layout.screen) else { return }
        let hello = AppModel.Notice(title: "You're all set", detail: greeting, actor: Guide.ownID, seconds: 10)
        model.tell(hello)
        guard model.state == .surfacing, model.notice == hello else { return }
        settings.hasWelcomed = true
        playWelcome()
    }

    var greeting: String {
        if model.layout.isAside { return "Click me to see what's slowing your Mac." }
        return settings.notchOpens ? "I live up here. Point to peek, click to open." : "I live up here. Press \(settings.shortcut.label) to open me."
    }

    /// A click on the closed notch or on the pill. The pill, an alert and a peek can always be clicked.
    func click() { log("clicked, \(cause)"); if model.state != .asleep || model.layout.isAside || settings.notchOpens { go(.open) } }

    func hover(_ inside: Bool) {
        if inside {
            if ignoreHover || model.state == .asleep && (model.layout.isAside || !settings.notchOpens) { return }
            if model.state == .asleep { after(0.15) { if $0.pointerInside { $0.go(.peek) } } }
            else if model.state == .peek { pending?.cancel() }
        } else {
            ignoreHover = false
            if model.state == .asleep { pending?.cancel() }
            if model.sharingWith != nil { return waitForAnswer() }
            if model.state == .peek { after(0.25) { if !$0.pointerInside { $0.go(.asleep) } } }
        }
    }

    /// The top row of the screen counts as inside, although it sits exactly on the frame's edge.
    private var pointerInside: Bool { pointerForTests ?? model.layout.frame(model.state).insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) }

    private func after(_ seconds: Double, _ body: @escaping (NotchController) -> Void) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if let self, !Task.isCancelled { body(self) }
        }
    }

    /// Only ever turns on: plugging in a screen or closing the lid doesn't take a MacBook's notch away.
    func lookForNotch() {
        if !settings.hasNotch, notchForTests ?? NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) { settings.hasNotch = true }
    }

    /// Looks for another app in the same notch.
    func lookAround() {
        guard model.state == .asleep, !sight.isBlocked, let s = settings.screen.screen else { return }
        let seen = findNeighbour(NotchLayout(s, forceVirtual: forceVirtual).notch, s.frame), before = glimpse
        glimpse = seen
        // A notch app may hide for a full-screen film. That doesn't mean it has gone.
        guard seen == before, seen != neighbour, !isFullScreen(s.frame) else { return }
        neighbour = seen
        log("sharing the notch with \(seen?.name ?? "nobody")")
        share()
    }

    /// Living only in the menu bar, by choice or because another app has the notch.
    private var isAway: Bool { settings.livesIn == .menuBar || neighbour != nil && settings.sharing == .aside }

    private func share() {
        if isAway || settings.livesIn == .both { spot.show() } else { spot.hide(); lastPill = nil }
        followScreen()
        guard let neighbour, settings.livesIn != .menuBar, settings.sharing == .ask, !hasAsked, model.state == .asleep else { return }
        hasAsked = true
        model.sharingWith = neighbour.name
        panel.orderFrontRegardless()
        go(.peek)
        waitForAnswer()
    }

    /// No answer leaves things as they are until the next launch.
    private func waitForAnswer() { after(25) { $0.go(.asleep) } }

    /// Moves to the screen being used, but only while asleep.
    private func followScreen() {
        guard let s = settings.screen.screen else { return }
        var now = NotchLayout(s, forceVirtual: forceVirtual)
        now.wing = model.layout.wing
        paintSpot()
        let away = pillFrame(beside: now).map { now.moved(to: $0) }
        if settings.livesIn == .both, !isAway, let away {
            behave(pill, away, isOpen: false)
            if pill.frame != away.notch { pill.setFrame(away.notch, display: true) }
            show(pill, !isHidden(away))
        } else { pill.orderOut(nil) }
        if isAway || isVisiting, let away { now = away }
        if now == model.layout { behave(panel, now, isOpen: model.state == .open) }
        defer { if model.state == .asleep, !isTied { show(panel, !isHidden(model.layout)) } }
        guard now != model.layout, model.state == .asleep || !NSScreen.screens.contains(where: { $0.frame == model.layout.screen }) else { return }
        model.layout = now
        place()
    }

    private func pillFrame(beside l: NotchLayout) -> CGRect? {
        if let f = spot.frame(beside: l) { lastPill = (f, l.screen); return f }
        // A hidden menu bar takes its items with it. The pill waits where it was.
        guard spot.isShown, let lastPill, lastPill.screen == l.screen, spot.isBarHidden(on: l.screen) || isFullScreen(l.screen) else { return nil }
        return lastPill.frame
    }

    // MARK: The pill, when living in both

    /// Like any menu bar icon, the pill answers only to clicks. Pointing at it does nothing.
    func clickPill() {
        log("clicked the pill, \(cause)")
        guard spot.isShown, model.state != .open else { return go(.asleep) }
        // A peek at the notch closes first.
        go(.asleep)
        shrink?.cancel()
        isVisiting = true
        followScreen()
        panel.orderFrontRegardless()
        go(.open)
    }

    /// A drawn pill must not cover full-screen video. Beside a real notch the strip is already black there.
    private func behave(_ p: NSPanel, _ l: NotchLayout, isOpen: Bool) {
        if p === panel, isTied {
            if p.collectionBehavior != [.ignoresCycle, .fullScreenAuxiliary] { p.collectionBehavior = [.ignoresCycle, .fullScreenAuxiliary] }
            return
        }
        let hides = hidesInFullScreen(l) && !isOpen
        let now: NSWindow.CollectionBehavior = hides ? [.canJoinAllSpaces, .stationary, .ignoresCycle] : [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        if p.collectionBehavior != now { p.collectionBehavior = now }
    }

    private func hidesInFullScreen(_ l: NotchLayout) -> Bool { l.coversFullScreen || l.isAside && !settings.pillInFullScreen }
    /// Whether the closed shape has no window of its own. A pill that hides in full screen is left to the menu bar item, so it goes the moment the menu bar does.
    /// Elsewhere it has to be hidden by hand: macOS keeps showing the windows of an app without a Dock icon there, whatever their collection behaviour says.
    private func isHidden(_ l: NotchLayout) -> Bool { hidesInFullScreen(l) && (l.isAside || isFullScreen(l.screen)) }
    private func show(_ p: NSPanel, _ on: Bool) {
        guard p.isVisible != on else { return }
        if on { p.orderFrontRegardless() } else { p.orderOut(nil) }
    }

    private func place() {
        behave(panel, model.layout, isOpen: model.state == .open)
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
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> (Int, CGRect)? in
            guard let layer = w[kCGWindowLayer as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return (layer, r)
        }
        // The window list measures down from the top of the first screen.
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.maxY
        return isOn(CGRect(x: screen.minX, y: top, width: screen.width, height: screen.height), windows)
    }

    /// The desktop's icons have a layer of their own, which is missing in full screen, even with two apps side by side. A zoomed window keeps it.
    /// Some versions of macOS list the menu bar in full screen and some don't, so a missing one only adds to the evidence.
    static func isOn(_ screen: CGRect, _ windows: [(layer: Int, frame: CGRect)]) -> Bool {
        // Chrome's page starts far down, because its toolbar is a window of its own.
        let tall = windows.filter { $0.layer == 0 && $0.frame.maxY >= screen.maxY && $0.frame.height >= screen.height / 2 && $0.frame.minX >= screen.minX && $0.frame.maxX <= screen.maxX }
        if !tall.isEmpty, !windows.contains(where: { $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) && $0.frame.contains(CGPoint(x: screen.midX, y: screen.midY)) }) { return true }
        let bar = windows.contains { $0.layer == Int(CGWindowLevelForKey(.mainMenuWindow)) && $0.frame.minY == screen.minY && $0.frame.minX == screen.minX }
        return !bar && tall.contains { $0.frame.width >= screen.width && $0.frame.minX == screen.minX && $0.frame.minY - screen.minY < 45 }
    }
}
