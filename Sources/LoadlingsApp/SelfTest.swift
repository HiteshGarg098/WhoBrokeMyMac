import AppKit
import LoadlingsCore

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

    /// What is really on screen, which AppKit's own snapshots leave the dots out of. An app may always see its own windows.
    private static func picture(of w: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(f, to: Capture.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(w.windowNumber),
                                                  CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue()
    }

    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) {
            guard let image = picture(of: c.panel) else { return check("a picture of \(name)", false) }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        func click(_ p: CGPoint) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { c.panel.sendEvent(e) }
            }
        }
        func key(_ code: UInt16, _ s: String = "", _ flags: NSEvent.ModifierFlags = []) {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: c.panel.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { c.panel.sendEvent(e) }
        }
        let l = c.model.layout, front = NSWorkspace.shared.frontmostApplication
        print("layout", l.isVirtual ? "pill" : "notch", l.notch, "shortcut free:", !c.settings.shortcutIsTaken)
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
        key(53, "\u{1b}"); await wait(0.9)
        check("Escape closes it", c.model.state == .asleep && c.panel.frame == l.frame(.asleep))
        check("the keyboard is handed back", !c.panel.isKeyWindow)
        c.toggle(); await wait(0.7); c.toggle(); await wait(0.1); c.toggle(); await wait(0.9)
        check("quick toggling ends in the right place", c.model.state == .open && c.panel.frame == l.frame(.open))
        c.go(.asleep); await wait(0.8)
        await actions(c, dir, check: check, wait: wait, shot: shot, key: { key($0, $1, $2) })
        c.go(.asleep); await wait(0.8)
        c.showSettings(); await wait(1)
        check("settings open", c.settingsWindow.contentView != nil)
        if let v = c.settingsWindow.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("20-settings.png"))
        }
        c.settingsWindow.close()
        print(failed == 0 ? "all passed" : "\(failed) failed")
        fflush(stdout)
    }

    /// Run by itself, because anything else happening would be counted too.
    static func cost(_ c: NotchController) async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        await wait(6)
        for (name, state) in [("asleep", NotchState.asleep), ("open", .open)] {
            c.go(state); await wait(2)
            let a = cpu(), t = Date(); await wait(20)
            print(String(format: "cost %@: %.2f%% of one core", name, (cpu() - a) / Date().timeIntervalSince(t) * 100))
        }
    }

    private static func actions(_ c: NotchController, _ dir: URL, check: (String, Bool) -> Void, wait: (Double) async -> Void, shot: (String) -> Void,
                                key: (UInt16, String, NSEvent.ModifierFlags) -> Void) async {
        let m = c.model, quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        var apps: [String: NSRunningApplication] = [:]
        for n in ["Polite", "Stubborn"] { apps[n] = try? await NSWorkspace.shared.openApplication(at: dir.appendingPathComponent(n + ".app"), configuration: quiet) }
        guard let polite = apps["Polite"], let stubborn = apps["Stubborn"] else { return check("the test apps start", false) }
        defer { for a in apps.values where !a.isTerminated { a.forceTerminate() } }
        let politeID = "app.loadlings.test.Polite", stubbornID = "app.loadlings.test.Stubborn"
        await wait(1); c.go(.open); await wait(2.5)
        m.resource = .cpu; await wait(1.5)
        shot("7-with-test-apps")
        check("Polite has a column", m.columns.contains { $0.id == politeID })

        // Keyboard: pick a creature and go in.
        key(124, "", []); check("the arrow keys pick a creature", m.chosen == m.columns.first?.id)
        key(36, "\r", []); await wait(0.7); check("Return looks inside", m.drill?.id == m.columns.first?.id)
        shot("8-inside-" + (m.drill?.name ?? "none"))
        key(125, "", []); key(36, "\r", []); await wait(0.7); check("Return meets a process", m.meeting != nil); shot("9-meet")
        let first = m.meeting?.id
        let line = m.lineUp.map(\.id)
        if line.count > 1 { key(124, "", []); await wait(0.6); check("the arrow keys move along the line", m.meeting?.id != first && m.lineUp.map(\.id).allSatisfy(line.contains)); shot("10-meet-next") }
        key(53, "\u{1b}", []); check("Escape goes back one step", m.meeting == nil && m.drill != nil && m.state == .open)

        // Stop one process and leave its app alone.
        m.look(inside: politeID); await wait(1.2); shot("11-inside-Polite")
        check("only the main process is the boss", m.rows.filter { $0.intro.scene == .boss }.map { $0.key?.pid } == [polite.processIdentifier])
        if let sh = m.rows.first(where: { $0.intro.title == "zsh" }), let k = sh.key {
            m.askToStop(sh); await wait(0.6); shot("12-stop-question")
            check("asking stops nothing", ProcessControl.isRunning(k))
            key(53, "\u{1b}", []); check("Escape cancels the question", m.ask == nil && m.meeting != nil && ProcessControl.isRunning(k))
            m.askToStop(sh); m.confirm(); await wait(0.45); shot("13-burst"); await wait(0.6)
            check("Stop ends the process", !ProcessControl.isRunning(k)); check("its app carries on", !polite.isTerminated)
        } else { check("found the test process", false) }
        check("macOS can't be quit", !m.canQuit(.macOS)); check("Finder can't be quit", !m.canQuit(AppIdentity(id: "com.apple.finder", name: "Finder")))
        m.look(inside: politeID); await wait(0.3)
        m.quit(m.drill ?? .macOS); await wait(1.5)
        check("Quit closes the app", polite.isTerminated); check("and returns to all apps", m.drill == nil && m.closing == nil)

        // An app that refuses.
        m.resource = .memory; m.look(inside: stubbornID); await wait(1.2)
        if let sh = m.rows.first(where: { $0.intro.title == "zsh" }), let k = sh.key {
            m.askToStop(sh); m.confirm(); await wait(5.6)
            check("a process that ignores Stop is reported", m.closing?.stage == .stuck && ProcessControl.isRunning(k))
            m.askToForce(); check("force always asks first", m.ask != nil && ProcessControl.isRunning(k))
            m.confirm(); await wait(1); check("Force stop ends it", !ProcessControl.isRunning(k))
        } else { check("found the stubborn process", false) }
        m.quit(m.drill ?? .macOS); await wait(1); shot("14-asking"); await wait(4.6); shot("15-stuck")
        check("an app that won't close is reported", m.closing?.stage == .stuck && !stubborn.isTerminated)
        m.askToForce(); await wait(0.3); shot("16-force-question"); check("force quit asks first", !stubborn.isTerminated)
        m.confirm(); await wait(1.5); check("Force quit ends it", stubborn.isTerminated)

        // macOS, and an hour of made-up history.
        m.resource = .cpu; m.look(inside: "macOS"); await wait(1.2); shot("17-inside-macOS")
        check("macOS processes can't be stopped", !m.rows.contains(where: m.canStop))
        m.goBack()
        if let real = m.snapshot {
            var h = History()
            for i in (0..<History.length).reversed() where !(20...24).contains(i) {
                var s = real, hot: Culprit?
                s.seconds = 60; s.total.cpu = 0.12 + 0.08 * abs(sin(Double(i)))
                if (33...38).contains(i), let a = s.apps.indices.first(where: { s.apps[$0].app != .macOS }) {
                    s.total.cpu = 0.7; s.apps[a].usage.cpu = 0.55; hot = Culprit(app: s.apps[a].app, resource: .cpu, value: 0.55, duration: 60)
                }
                h.add(s, at: m.now - Double(i) * 60, culprit: hot)
            }
            m.history = h
            m.back = 35; await wait(1); shot("18-an-hour-ago"); check("the past names its culprit", m.title.0.contains(" was "))
            m.back = 22; await wait(0.6); shot("19-no-readings"); check("gaps are admitted", m.title.0 == "No readings")
            key(53, "\u{1b}", []); check("Escape returns to now", m.back == 0 && m.state == .open)
        }
        check("this is not full screen", !FullScreen.isOn(m.layout.screen))
    }
}
