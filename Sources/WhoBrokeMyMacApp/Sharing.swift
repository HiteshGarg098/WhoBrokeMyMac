import AppKit
import WhoBrokeMyMacCore

/// What to do when another app also lives in the notch.
enum Sharing: String, CaseIterable {
    case ask, aside, stay
    var title: String { switch self { case .ask: "Ask me"; case .aside: "Move to the menu bar"; case .stay: "Stay in the notch" } }
}

/// Where WhoBrokeMyMac lives.
enum Home: String, CaseIterable {
    case notch, menuBar, both
    var title: String { switch self { case .notch: "The notch"; case .menuBar: "The menu bar"; case .both: "Both" } }
}

/// Another app whose window covers the notch, such as Atoll or Boring Notch.
struct Neighbour: Equatable {
    var name: String, pid: pid_t

    struct Window { var pid: pid_t, layer: Int, alpha: Double, frame: CGRect }

    /// The first window, front to back, that sits over the notch the way a notch app's does. Frames measure down from the top of the first screen.
    static func owner(of windows: [Window], notch: CGRect, screen: CGRect, menuBar: Int = Int(CGWindowLevelForKey(.mainMenuWindow)), isApp: (pid_t) -> Bool) -> pid_t? {
        windows.first {
            $0.layer > menuBar && $0.alpha > 0 && $0.frame.contains(CGPoint(x: notch.midX, y: notch.midY))
                // Menus, menu bar tools and screen dimmers can cover the notch too, but aren't centred on it or are as wide as the screen.
                && abs($0.frame.midX - notch.midX) <= 40 && $0.frame.width < screen.width * 0.9 && $0.frame.minY <= screen.minY + 6
                && isApp($0.pid)
        }?.pid
    }

    /// `notch` and `screen` are in AppKit's coordinates. Reading positions needs no permission.
    @MainActor static func find(notch: CGRect, screen: CGRect) -> Neighbour? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> Window? in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, let layer = w[kCGWindowLayer as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return Window(pid: pid, layer: layer, alpha: w[kCGWindowAlpha as String] as? Double ?? 1, frame: r)
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        func app(_ pid: pid_t) -> NSRunningApplication? {
            guard pid != getpid(), let a = NSRunningApplication(processIdentifier: pid), let id = a.bundleIdentifier, id != Bundle.main.bundleIdentifier, !id.hasPrefix("com.apple.") else { return nil }
            return a
        }
        return owner(of: windows, notch: flip(notch), screen: flip(screen)) { app($0) != nil }.map { Neighbour(name: app($0)?.localizedName ?? "Another app", pid: $0) }
    }
}

/// An ordinary menu bar item, which is the pill. macOS makes room for it, and hides it with the menu bar.
/// Only when the pill should show over full-screen apps does a window of our own lie on top of it.
@MainActor
final class MenuBarSpot: NSObject {
    static let width: CGFloat = 58
    private var item: NSStatusItem?
    private var moves: Any?
    var onMove: () -> Void = {}
    var onClick: () -> Void = {}
    var menu: NSMenu?

    func show() {
        guard item == nil else { return }
        let i = NSStatusBar.system.statusItem(withLength: Self.width)
        i.autosaveName = "WhoBrokeMyMac"
        i.button?.imagePosition = .imageOnly; i.button?.imageScaling = .scaleNone
        i.button?.target = self; i.button?.action = #selector(clicked)
        i.button?.sendAction(on: [.leftMouseUp, .rightMouseDown])
        item = i
        moves = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: i.button?.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onMove() }
        }
    }

    func hide() {
        if let moves { NotificationCenter.default.removeObserver(moves) }
        if let item { NSStatusBar.system.removeStatusItem(item) }
        moves = nil; item = nil; look = nil
    }

    var isShown: Bool { item != nil }
    /// Hidden by a full-screen app or by "Automatically hide the menu bar", which slides the items off the top.
    func isBarHidden(on screen: CGRect) -> Bool { item?.button?.window.map { $0.frame.midY >= screen.maxY } ?? false }

    /// Nil when there is no item, or the menu bar is too full to show it.
    func frame(beside l: NotchLayout) -> CGRect? { item?.button?.window.flatMap { Self.pill(in: $0.frame, beside: l) } }

    static func pill(in f: CGRect, beside l: NotchLayout) -> CGRect? {
        guard f.width >= width, f.minX >= l.notch.maxX, f.maxX <= l.screen.maxX, f.maxY <= l.screen.maxY + 1, f.minY >= l.screen.maxY - 50 else { return nil }
        return CGRect(x: (f.midX - width / 2).rounded(), y: (f.midY - 11).rounded(), width: width, height: 22)
    }

    @objc private func clicked() {
        guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.modifierFlags.contains(.control), let menu, let button = item?.button else { return onClick() }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 5), in: button)
    }

    /// Whether it is lit for Keep awake, and red for an app straining the Mac.
    private var look: [Bool]?
    func paint(isAwake: Bool, isStrained: Bool) {
        guard let button = item?.button, look != [isAwake, isStrained] else { return }
        look = [isAwake, isStrained]
        button.image = Self.picture(isAwake: isAwake, isStrained: isStrained)
        button.setAccessibilityLabel("WhoBrokeMyMac" + (isStrained ? ". An app is straining your Mac" : "") + (isAwake ? ". Keeping your Mac awake" : ""))
    }

    /// The same pill as `PillView`, but still, because macOS shows it as a picture.
    static func picture(isAwake: Bool, isStrained: Bool) -> NSImage {
        let size = NSSize(width: width, height: 22), art = [DotArt.watcher] + (isAwake ? [DotArt.cup] : [])
        func wide(_ rows: [String]) -> Double { Double(rows.map(\.count).max() ?? 0) * 2 }
        let image = NSImage(size: size, flipped: true) { r in
            let red = NSColor(red: 1, green: 0.176, blue: 0.176, alpha: 1), lit = NSColor(white: 0.949, alpha: 1)
            NSBezierPath(roundedRect: r, xRadius: 11, yRadius: 11).addClip()
            NSColor.black.setFill(); r.fill()
            let glow = isStrained ? red : lit
            NSGradient(starting: glow.withAlphaComponent(0), ending: glow.withAlphaComponent(isStrained ? 0.8 : 0.25))?.draw(in: NSRect(x: 0, y: 16, width: r.width, height: 6), angle: 90)
            var x = (r.width - art.map(wide).reduce(0, +) - Double(art.count - 1) * 5) / 2
            for (n, rows) in art.enumerated() {
                (isStrained && n == 0 ? red : lit).setFill()
                let y = (r.height - Double(rows.count) * 2) / 2
                for (j, line) in rows.enumerated() { for (k, dot) in line.enumerated() where dot == "#" { NSBezierPath(ovalIn: NSRect(x: x + Double(k) * 2, y: y + Double(j) * 2, width: 1.76, height: 1.76)).fill() } }
                x += wide(rows) + 5
            }
            return true
        }
        image.isTemplate = false
        return image
    }
    #if TESTING
    func press() { item?.button?.performClick(nil) }
    #endif
}
