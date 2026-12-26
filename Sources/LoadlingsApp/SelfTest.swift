import AppKit

/// Drives the real window with real AppKit events, delivered only to Loadlings, so the pointer never moves.
@MainActor
enum SelfTest {
    /// Seconds of processor time used by Loadlings and the tools it runs.
    private static func cpu() -> Double {
        [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
            var u = rusage(); getrusage(who, &u)
            return sum + Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
    }

    static func run(_ c: NotchController, into dir: URL, hotKey: Bool) async {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) {
            guard let v = c.panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        func click(_ p: CGPoint) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { c.panel.sendEvent(e) }
            }
        }
        func key(_ code: UInt16, _ s: String) {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: c.panel.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { c.panel.sendEvent(e) }
        }
        let l = c.model.layout, front = NSWorkspace.shared.frontmostApplication
        print("layout", l.isVirtual ? "pill" : "notch", l.notch, "shortcut free:", hotKey)
        await wait(6.5)
        check("asleep window matches the notch", c.panel.frame == l.frame(.asleep))
        check("a reading has arrived", c.model.snapshot != nil)
        shot("1-asleep")
        c.go(.surfacing); await wait(0.8); shot("2-surfacing")
        check("surfacing does not take the keyboard", !c.panel.isKeyWindow)
        c.go(.peek); await wait(0.8); shot("3-peek")
        check("peek does not take the keyboard", !c.panel.isKeyWindow)
        click(CGPoint(x: c.panel.frame.width / 2, y: 30)); await wait(2.5)
        check("a click opens it", c.model.state == .open && c.panel.frame == l.frame(.open))
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        if locked { print("skip open takes the keyboard: the screen is locked") } else { check("open takes the keyboard", c.panel.isKeyWindow) }
        check("the app in front stays in front", NSWorkspace.shared.frontmostApplication == front)
        check("columns are filled", !c.model.columns.isEmpty)
        shot("4-open-" + c.model.resource.rawValue)
        // Second resource button, Memory.
        let before = c.model.resource
        click(CGPoint(x: c.panel.frame.width * 0.26, y: 38)); await wait(0.8)
        check("resource buttons respond", c.model.resource == .memory || before == .memory)
        shot("5-open-memory")
        c.model.resource = .network; await wait(0.6); shot("6-open-network")
        key(53, "\u{1b}"); await wait(0.9)
        check("Escape closes it", c.model.state == .asleep && c.panel.frame == l.frame(.asleep))
        check("the keyboard is handed back", !c.panel.isKeyWindow)
        c.toggle(); await wait(0.7); c.toggle(); await wait(0.1); c.toggle(); await wait(0.9)
        check("quick toggling ends in the right place", c.model.state == .open && c.panel.frame == l.frame(.open))
        c.go(.asleep); await wait(0.8)
        for (name, state) in [("asleep", NotchState.asleep), ("open", .open)] {
            c.go(state); await wait(2)
            let a = cpu(), t = Date(); await wait(20)
            print(String(format: "cost %@: %.2f%% of one core", name, (cpu() - a) / Date().timeIntervalSince(t) * 100))
        }
        print(failed == 0 ? "all passed" : "\(failed) failed")
        fflush(stdout)
    }
}
