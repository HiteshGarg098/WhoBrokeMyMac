import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    var acceptsKeys = false
    var onEscape: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isMovable = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        setAccessibilityTitle("Loadlings")
    }
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

private final class HoverView<Content: View>: NSHostingView<Content> {
    var onHover: (Bool) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["loadlings"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["loadlings": true]))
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
    private let forceVirtual: Bool
    private var pending: Task<Void, Never>?
    private var shrink: Task<Void, Never>?
    private var outside: Any?
    /// Set after closing, so a pointer resting on the notch doesn't reopen it at once.
    private var ignoreHover = false
    var log: (String) -> Void = { _ in }

    init(forceVirtual: Bool) {
        self.forceVirtual = forceVirtual
        model = AppModel(layout: NotchLayout(NSScreen.main ?? NSScreen.screens[0], forceVirtual: forceVirtual))
        let view = HoverView(rootView: NotchView(model: model) { [weak self] in self?.go(.open) })
        view.sizingOptions = []
        view.onHover = { [weak self] in self?.hover($0) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Loadlings", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        view.menu = menu
        panel.contentView = view
        panel.onEscape = { [weak self] in self?.go(.asleep) }
        model.onSurface = { [weak self] in self?.surface() }
        model.onReading = { [weak self] in self?.followScreen() }

        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followScreen() }
        }
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.model.pause(paused) } }
        }
        // Nobody can see an alert on a locked screen, so don't spend one there.
        for (name, paused) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.go(.asleep); self?.model.pause(paused) }
            }
        }
        place()
        panel.orderFrontRegardless()
        model.start()
    }

    func toggle() { go(model.state == .open ? .asleep : .open) }

    func go(_ new: NotchState) {
        pending?.cancel()
        let old = model.state
        guard new != old else { return }
        log("\(old) -> \(new)")
        // Grow the window first and shrink it last, so the shape always has room to animate.
        shrink?.cancel()
        panel.setFrame(panel.frame.union(model.layout.frame(new)), display: true)
        model.enter(new)
        if new == .open {
            panel.acceptsKeys = true
            panel.makeKeyAndOrderFront(nil)
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.go(.asleep) }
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
        guard model.state == .asleep else { return }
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
        guard let s = NSScreen.main ?? NSScreen.screens.first else { return }
        let now = NotchLayout(s, forceVirtual: forceVirtual)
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
