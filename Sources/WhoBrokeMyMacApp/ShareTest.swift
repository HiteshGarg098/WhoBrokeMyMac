#if TESTING
import AppKit

/// Shares the notch with another notch app that is really running. The pointer never moves: macOS is asked which window a click would reach.
@MainActor
enum ShareTest {
    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { 
            // Full screen hides the menu bar, so nothing here can be judged.
            if FullScreen.isOn(c.model.layout.screen) { print("STOPPED: someone switched to a full-screen app before:", name); fflush(stdout); exit(3) }
            print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 }
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ s: Double, _ done: () -> Bool) async -> Bool {
            let end = Date(timeIntervalSinceNow: s)
            while !done(), Date() < end { await wait(0.1) }
            return done()
        }
        func shot(_ name: String) {
            guard let image = SelfTest.picture(of: c.panel) else { return check("a picture of \(name)", false) }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        struct Hit { var number: Int, owner: String, pid: Int32, layer: Int, frame: CGRect }
        func info(_ w: [String: Any]) -> Hit {
            Hit(number: w[kCGWindowNumber as String] as? Int ?? 0, owner: w[kCGWindowOwnerName as String] as? String ?? "?", pid: w[kCGWindowOwnerPID as String] as? Int32 ?? 0,
                layer: w[kCGWindowLayer as String] as? Int ?? 0, frame: (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero)
        }
        /// The window that would take a click, if it belongs to another app and floats above the menu bar's items. Clear parts of a window let clicks through.
        func thief(_ p: CGPoint) -> Hit? {
            let n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
            guard n > 0, n <= Int(UInt32.max), let h = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(n)) as? [[String: Any]])?.first.map(info) else { return nil }
            return h.layer > Int(CGWindowLevelForKey(.statusWindow)) ? h : nil
        }
        /// Whether a menu bar item is there and nothing takes its clicks. On macOS 26 `windowNumber(at:)` can't name an app's own item, so only a real click proves the rest.
        func reachesItem(_ p: CGPoint) -> Bool {
            let at = CGPoint(x: p.x, y: NSScreen.screens[0].frame.maxY - p.y), all = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []).map(info)
            if let h = thief(p) { print("     clicks are taken by \(h.owner) level \(h.layer) \(h.frame)"); return false }
            return all.contains { $0.layer == Int(CGWindowLevelForKey(.statusWindow)) && $0.frame.contains(at) }
        }
        func reaches(_ p: CGPoint) -> Bool { NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == c.panel.windowNumber }
        c.pointerForTests = false
        let notch = c.model.layout.notch, middle = CGPoint(x: notch.midX, y: notch.midY)
        check("finds the other app", await until(15) { c.neighbour != nil })
        print("     it is", c.neighbour?.name ?? "nobody")
        check("asks what to do", c.model.sharingWith == c.neighbour?.name && c.model.state == .peek)
        await wait(0.8); shot("1-question")
        check("the question can be clicked", reaches(CGPoint(x: c.panel.frame.midX, y: c.panel.frame.minY + 25)))
        c.hover(true); c.hover(false); await wait(0.6)
        check("the question stays when the pointer leaves", c.model.state == .peek)
        c.model.onShare(.aside)
        check("moves to the menu bar", await until(4) { c.model.layout.isAside })
        await wait(0.8)
        for (name, awake, strained) in [("2-pill", false, false), ("2-pill-awake", true, false), ("2-pill-strained", true, true)] {
            if let d = MenuBarSpot.picture(isAwake: awake, isStrained: strained).tiffRepresentation { try? NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png")) }
        }
        let l = c.model.layout
        print("     pill", l.notch)
        check("the pill is where it should be", c.panel.frame == l.frame(.asleep) && l.notch.minX >= notch.maxX)
        check("nothing takes the pill's clicks", reachesItem(CGPoint(x: l.notch.midX, y: l.notch.midY)))
        check("no window of ours is left on the screen", !c.panel.isVisible && !c.pill.isVisible)
        check("the notch is left to the other app", !reaches(middle))
        // The control: the same question has to notice a window that does take clicks.
        check("a click on the notch goes to the other app", thief(CGPoint(x: middle.x, y: notch.minY + 4))?.pid == c.neighbour?.pid)
        c.pointerForTests = true; c.hover(true); await wait(0.9)
        check("pointing at the pill does nothing", c.model.state == .asleep && c.panel.frame == l.frame(.asleep))
        c.settings.opener = .shortcut
        c.spot.press(); await wait(1); shot("4-open")
        check("a click opens it, on the screen", c.model.state == .open && c.panel.frame == l.frame(.open) && l.screen.contains(c.panel.frame))
        check("nothing covers the open panel", reaches(CGPoint(x: c.panel.frame.midX, y: c.panel.frame.maxY - 60)))
        c.settings.opener = .notch
        c.pointerForTests = false; c.go(.asleep); await wait(0.8)
        check("closing leaves the pill", c.panel.frame == l.frame(.asleep) && !c.panel.isVisible)
        c.settings.sharing = .stay; await wait(0.5)
        check("Stay in the notch goes back", !c.model.layout.isAside && c.model.layout.notch == notch)
        c.settings.sharing = .aside
        check("and moves aside again", await until(4) { c.model.layout.isAside })
        c.settings.sharing = .stay; await wait(0.3)
        c.settings.home = .menuBar
        check("Live in the menu bar moves it, whatever the other app does", await until(4) { c.model.layout.isAside })
        await wait(0.3)
        check("the pill stays out of full-screen apps", !c.panel.collectionBehavior.contains(.fullScreenAuxiliary))
        c.settings.pillInFullScreen = true
        check("unless that is turned on, beside a real notch", c.panel.collectionBehavior.contains(.fullScreenAuxiliary) == (l.barHeight > 0) && c.panel.isVisible == (l.barHeight > 0))
        c.settings.pillInFullScreen = false; c.settings.home = .both; await wait(0.6)
        let p = c.lastPill?.frame ?? .zero, dot = CGPoint(x: p.midX, y: p.midY)
        func reachesPill() -> Bool { !c.pill.isVisible && reachesItem(dot) }
        check("Both keeps the notch and shows the pill", c.panel.isVisible && p.minX >= notch.maxX && c.panel.frame == c.model.layout.frame(.asleep) && c.model.layout.notch == notch)
        check("nothing takes its clicks", reachesPill())
        c.settings.pillInFullScreen = true; await wait(0.3)
        check("Both can show the pill over full-screen apps", c.pill.isVisible == (l.barHeight > 0) && c.pill.frame == p)
        c.settings.pillInFullScreen = false; await wait(0.3)
        check("and leave it to the menu bar again", reachesPill())
        c.spot.press(); await wait(0.8); shot("3-both-open")
        check("clicking the pill opens it there", c.model.state == .open && c.isVisiting && c.panel.frame.maxX == p.maxX)
        c.showSettings(); await wait(0.2)
        check("Settings waits for the panel to close", c.settingsWindow.window?.isVisible != true)
        await wait(1)
        let peek = c.model.layout.frame(.peek), box = c.settingsWindow.window?.frame ?? .zero, v = c.settingsWindow.window?.screen?.visibleFrame ?? .zero
        print("     settings", box, "in", v)
        check("Settings opens in the middle, clear of a peek", c.settingsWindow.window?.isVisible == true && abs(box.midX - v.midX) <= 1 && abs(box.midY - v.midY) <= 1 && !box.intersects(peek))
        if let w = c.settingsWindow.window, let i = SelfTest.picture(of: w) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("5-settings.png")) }
        check("closing goes home to the notch", !c.isVisiting && c.model.layout.notch == notch && reachesPill())
        c.pointerForTests = true; c.hover(true); await wait(0.9)
        check("pointing at the notch still peeks", c.model.state == .peek && !c.isVisiting)
        c.clickPill(); await wait(0.8)
        check("the pill opens it from a peek too, and Settings closes", c.model.state == .open && c.isVisiting && c.settingsWindow.window?.isVisible == false)
        c.go(.asleep); await wait(0.9); c.pointerForTests = false; c.settings.home = .notch; await wait(0.3)
        check("no pill once it lives in the notch", !c.spot.isShown && !c.pill.isVisible && c.panel.isVisible)
        check("Live in the notch goes back", !c.model.layout.isAside && c.model.layout.notch == notch)
        c.settings.sharing = .aside; _ = await until(4) { c.model.layout.isAside }
        // Only after the word is given does the script quit the other app.
        print("READY for the other app to quit"); fflush(stdout)
        check("goes back to the notch once the other app has quit", await until(25) { c.neighbour == nil && !c.model.layout.isAside && c.model.layout.notch == notch })
        print(failed == 0 ? "all passed" : "\(failed) failed"); fflush(stdout)
        if failed > 0 { exit(1) }
    }
}
#endif
