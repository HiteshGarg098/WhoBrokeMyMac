#if TESTING
import AppKit
import WhoBrokeMyMacCore

/// Drives the real window with real AppKit events, delivered only to WhoBrokeMyMac, so the pointer never moves.
@MainActor
enum SelfTest {
    /// Seconds of processor time used by WhoBrokeMyMac and the tools it runs.
    private static func cpu() -> Double {
        [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
            var u = rusage(); getrusage(who, &u)
            return sum + Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
    }

    /// What is really on screen, which AppKit's own snapshots leave the dots out of. An app may always see its own windows.
    static func picture(of w: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(f, to: Capture.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(w.windowNumber),
                                                  CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue()
    }

    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0
        var clicks = 0
        func check(_ name: String, _ ok: Bool) {
            // A click elsewhere closes the panel, as it should, and spoils the checks that follow.
            if c.outsideClicks > clicks { clicks = c.outsideClicks; print("NOTE someone clicked outside the panel before the next check") }
            print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 }
        }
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
        await actions(c, dir, check: check, wait: wait, shot: shot, key: { key($0, $1, $2) }, click: click)
        c.go(.asleep); await wait(0.8)
        c.settings.opener = .shortcut; click(CGPoint(x: c.panel.frame.width / 2, y: 10)); await wait(0.8)
        check("with only the shortcut, the notch ignores a click", c.model.state == .asleep)
        c.settings.opener = .both
        c.showSettings(); await wait(1)
        check("settings open", c.settingsWindow.contentView != nil)
        if let v = c.settingsWindow.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("20-settings.png"))
        }
        c.settingsWindow.close()
        print(failed == 0 ? "all passed" : "\(failed) failed")
        fflush(stdout)
        if failed > 0 { exit(1) }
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

    /// Looks inside one app that is already running and meets its first process. A simulated phone is then shut down, so name only one made for this.
    static func show(_ c: NotchController, _ id: String, into dir: URL) async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ n: String) { if let i = picture(of: c.panel) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(n + ".png")) } }
        let m = c.model
        await wait(2); c.go(.open); m.resource = .cpu
        for _ in 0..<90 where m.snapshot?.apps.contains(where: { $0.app.id.hasPrefix(id) }) != true { await wait(1) }
        guard let app = m.snapshot?.apps.first(where: { $0.app.id.hasPrefix(id) })?.app else { return print("FAIL \(id) not found") }
        m.look(inside: app.id); await wait(1.5); shot("a-inside"); print("title:", m.title, "can stop:", m.rows.filter(m.canStop).map(\.intro.title))
        if let r = m.rows.first(where: { $0.key != nil }) { m.meet(r); await wait(1); shot("b-meet"); m.goBack() }
        guard app.simulatedDevice != nil else { return }
        m.askToQuit(app); await wait(1); shot("c-question"); print("question:", m.warning?.says ?? "none", m.title)
        m.confirm(); await wait(1); shot("d-closing"); print("closing:", m.title)
        let start = Date()
        while m.closing?.stage == .waiting, Date().timeIntervalSince(start) < 40 { await wait(0.2) }
        print(m.closing.map { $0.stage == .gone } ?? true ? "ok   shut down" : "FAIL \(m.title)", String(format: "after %.1f s", Date().timeIntervalSince(start) + 1))
    }

    /// Whether macOS lists WhoBrokeMyMac as keeping the Mac awake.
    private static func held() -> Bool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; p.standardOutput = pipe
        try? p.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.contains("pid \(getpid())(") && text.contains("WhoBrokeMyMac: Keep awake")
    }

    private static func actions(_ c: NotchController, _ dir: URL, check: (String, Bool) -> Void, wait: (Double) async -> Void, shot: (String) -> Void,
                                key: (UInt16, String, NSEvent.ModifierFlags) -> Void, click: (CGPoint) -> Void) async {
        let m = c.model, quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        var apps: [String: NSRunningApplication] = [:]
        for n in ["Polite", "Stubborn", "Unsaved"] { apps[n] = try? await NSWorkspace.shared.openApplication(at: dir.appendingPathComponent(n + ".app"), configuration: quiet) }
        guard let polite = apps["Polite"], let stubborn = apps["Stubborn"], let unsaved = apps["Unsaved"] else { return check("the test apps start", false) }
        defer { for a in apps.values where !a.isTerminated { a.forceTerminate() } }
        let politeID = "app.whobrokemymac.test.Polite", stubbornID = "app.whobrokemymac.test.Stubborn"
        await wait(1); c.go(.open); await wait(2.5)
        m.resource = .cpu; await wait(1.5)
        shot("7-with-test-apps")
        check("Polite has a column", m.columns.contains { $0.id == politeID })

        // Other apps, by a real click on the last column.
        let shown = Set(m.columns.map(\.id)), n = Double(m.columns.count), wide = c.panel.frame.width - 52
        check("smaller apps have a column", m.columns.last?.id == "rest")
        click(CGPoint(x: 26 + wide * (n - 0.5) / n, y: 190)); await wait(1.2); shot("31-other-apps")
        check("Other apps opens a list of the rest", m.isRestPage && !m.restRows.isEmpty && m.restRows.allSatisfy { !shown.contains($0.id) })
        check("every app can be reached", Set(m.restRows.map(\.id)).union(shown).isSuperset(of: m.snapshot?.apps.map(\.app.id) ?? []))
        key(125, "", []); key(36, "\r", []); await wait(0.7); shot("32-small-app"); check("a small app opens", m.drill != nil && m.drill?.id == m.restRows.first?.id)
        key(53, "\u{1b}", []); check("Escape returns to the list", m.drill == nil && m.isRestPage)
        key(53, "\u{1b}", []); check("and then to all apps", !m.isRestPage && m.state == .open); await wait(0.6)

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
            m.goBack(); m.askToWait(for: sh); await wait(0.6); shot("26-wait-question")
            check("waiting for something open-ended asks first", m.ask == .wait(sh) && !m.awake.isOn)
            m.confirm(); await wait(0.5); shot("27-waiting"); check("then it waits for that process", m.awake.job?.key == k && held()); m.awake.stop()
            m.askToStop(sh)
            key(53, "\u{1b}", []); check("Escape cancels the question", m.ask == nil && m.meeting != nil && ProcessControl.isRunning(k))
            m.askToStop(sh); m.confirm(); await wait(1); shot("13-burst"); await wait(1.4)
            check("Stop ends the process", !ProcessControl.isRunning(k)); check("its app carries on", !polite.isTerminated)
        } else { check("found the test process", false) }
        check("macOS can't be quit", !m.canQuit(.macOS)); check("Finder can't be quit", !m.canQuit(AppIdentity(id: "com.apple.finder", name: "Finder")))
        m.look(inside: politeID); await wait(0.3)
        // The real Quit button, then the real answers beneath the warning.
        let quitButton = CGPoint(x: c.panel.frame.width - 60, y: c.panel.frame.height - (m.layout.isVirtual ? 28 : 60) + 0),
            keepButton = CGPoint(x: 365, y: quitButton.y - 168), yesButton = CGPoint(x: 480, y: keepButton.y)
        click(quitButton); await wait(1); shot("21-quit-question")
        check("the Quit button asks first", m.ask == .quit(m.drill ?? .macOS) && !polite.isTerminated)
        click(quitButton); await wait(0.3); check("nothing is left where Quit was", m.ask != nil && !polite.isTerminated)
        click(keepButton); await wait(1); check("Keep it open keeps the app", m.ask == nil && m.closing == nil && !polite.isTerminated)
        key(51, "", .command); check("Command-Delete asks first", m.ask != nil && !polite.isTerminated)
        key(53, "\u{1b}", []); check("Escape keeps the app", m.ask == nil && !polite.isTerminated)
        m.askToQuit(m.drill ?? .macOS); await wait(0.15); click(yesButton); await wait(1)
        check("a double-click doesn't skip the question", m.ask != nil && !polite.isTerminated)
        click(yesButton); await wait(2.8)
        check("Quit closes the app", polite.isTerminated); check("and returns to all apps", m.drill == nil && m.closing == nil)
        // Polite holds 400 MB for this.
        for _ in 0..<30 where m.gain?.freed == nil { await wait(0.2) }
        shot("33-got-back"); print("gain:", m.title); check("it says what came back", (m.gain?.freed ?? 0) > 200 * 1_048_576 && m.title.0 == "Polite is gone")

        // An app with unsaved work. It cancels the first time and closes the second.
        m.look(inside: "app.whobrokemymac.test.Unsaved"); await wait(1.2)
        if let app = m.drill {
            m.askToQuit(app); m.confirm(); await wait(2.5)
            check("the app's own save question comes to the front", NSWorkspace.shared.frontmostApplication == unsaved && !unsaved.isTerminated)
            shot("22-unsaved"); await wait(3.2); check("WhoBrokeMyMac says it hasn't closed", m.closing?.stage == .stuck && !unsaved.isTerminated)
            m.dismissClosing(); await wait(2); check("cancelling in the app keeps it open", !unsaved.isTerminated && m.closing == nil)
            m.askToQuit(app); m.confirm(); await wait(4.5); check("answering the app lets it close", unsaved.isTerminated && m.closing == nil)
            await wait(0.8); check("the panel stays open through all that", m.state == .open)
        } else { check("found the app with unsaved work", false) }

        // An app that refuses.
        m.resource = .memory; m.look(inside: stubbornID); await wait(1.2)
        if let sh = m.rows.first(where: { $0.intro.title == "zsh" }), let k = sh.key {
            m.askToStop(sh); m.confirm(); await wait(5.6)
            check("a process that ignores Stop is reported", m.closing?.stage == .stuck && ProcessControl.isRunning(k))
            m.askToForce(); check("force always asks first", m.ask != nil && ProcessControl.isRunning(k))
            m.confirm(); await wait(2.4); check("Force stop ends it", !ProcessControl.isRunning(k))
        } else { check("found the stubborn process", false) }
        m.askToQuit(m.drill ?? .macOS); m.confirm(); await wait(1); shot("14-asking"); await wait(4.6); shot("15-stuck")
        check("an app that won't close is reported", m.closing?.stage == .stuck && !stubborn.isTerminated)
        m.askToForce(); await wait(0.3); shot("16-force-question"); check("force quit asks first", !stubborn.isTerminated)
        m.confirm(); await wait(2.6); check("Force quit ends it", stubborn.isTerminated)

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
        // An hour in which one app's memory climbs steadily.
        if let real = m.snapshot, let a = real.apps.indices.first(where: { real.apps[$0].app != .macOS && !m.isIgnored(real.apps[$0].app) }) {
            let old = m.history
            var h = History()
            for i in (0..<History.length).reversed() {
                var s = real
                s.seconds = 60; s.apps[a].usage.memory = (2 + 3 * Double(59 - i) / 59) * 1_073_741_824
                h.add(s, at: m.now - Double(i) * 60, culprit: nil)
            }
            c.go(.asleep); await wait(0.9)
            m.history = h; m.lookForGrowth(); await wait(0.9); shot("34-growing"); print("growing:", m.notice.map { "\($0.title): \($0.detail)" } ?? "none")
            check("steady growth is mentioned", m.notice?.app == real.apps[a].app.id && m.state == .surfacing)
            c.go(.open); await wait(1); shot("35-growing-inside"); print("inside:", m.title)
            check("opening it goes to that app", m.drill == real.apps[a].app && m.resource == .memory && m.title.1.contains("Memory up"))
            m.history = old; m.lookForGrowth(); m.goBack()
        }
        // Keep awake, checked against macOS's own list.
        await wait(0.6)
        click(CGPoint(x: c.panel.frame.width - 95, y: c.panel.frame.height - (m.layout.isVirtual ? 28 : 60))); await wait(0.8)
        check("the cup opens Keep awake", m.isAwakePage); shot("23-awake-off")
        // scripts/self-test.sh leaves a long `sleep` running for this.
        if let j = m.jobs.first(where: { $0.title == "sleep" }) {
            m.keepAwake(for: j); await wait(1.2); shot("29-job"); check("a listed job can be waited for, and macOS confirms it", m.awake.job?.key == j.key && m.awake.isConfirmed && held())
            m.awake.stop(); await wait(0.6); shot("30-receipt"); check("it leaves a receipt", m.awake.receipt.map { $0.slept < 1 && $0.why.contains("You") } == true)
        } else { check("running jobs are listed", false) }
        check("nothing is held yet", !held())
        m.keepAwake(hours: 1); await wait(0.8); shot("24-awake-on")
        if m.awake.isOn {
            check("macOS is told to stay awake", held())
            c.go(.asleep); await wait(0.9); shot("25-awake-notch"); check("the notch makes room", c.panel.frame == m.layout.frame(.asleep) && (m.layout.isVirtual || m.layout.wing > 0))
            m.keepAwake(hours: 1.0 / 3600); await wait(3); m.awake.check()
            check("it ends on time", !m.awake.isOn && !held())
            m.keepAwake(hours: nil); await wait(0.3); check("it can have no end", m.awake.isOn && m.awake.until == nil && held())
            m.awake.stop(); await wait(0.3); check("turning it off lets the Mac sleep", !held() && m.layout.wing == 0 && c.panel.frame == m.layout.frame(.asleep))
            // A job that ends by itself.
            let nap = Process(); nap.executableURL = URL(fileURLWithPath: "/bin/sleep"); nap.arguments = ["2"]; try? nap.run()
            await wait(0.1)
            if let key = ProcessControl.key(nap.processIdentifier) {
                m.awake.start(until: KeepAwake.Job(key: key, name: "sleep"), screen: false); await wait(0.5); check("it is held while a job runs", held())
                await wait(2.6); shot("28-finished"); check("it ends with the job", !m.awake.isOn && !held()); check("and says so", m.notice?.title == "sleep finished" && m.state == .surfacing)
            } else { check("the short job starts", false) }
        } else { print("skip Keep awake: \(m.awake.note ?? "")") }
        // Moving on to another app closes the panel, unless it is pinned.
        c.go(.asleep); await wait(0.9)
        let front = NSWorkspace.shared.frontmostApplication, visitor = try? await NSWorkspace.shared.openApplication(at: dir.appendingPathComponent("Unsaved.app"), configuration: quiet)
        c.go(.open); await wait(2.4)
        check("it waits for a switch", m.state == .open && visitor?.isActive == false)
        visitor?.activate(); await wait(1.2)
        check("switching apps closes it", visitor?.isActive == true && m.state == .asleep)
        c.go(.open); await wait(0.9)
        click(CGPoint(x: c.panel.frame.width - 135, y: c.panel.frame.height - (m.layout.isVirtual ? 28 : 60))); await wait(0.6)
        check("the pin turns on", m.isPinned); shot("36-pinned")
        front?.activate(); await wait(1)
        check("pinned, it stays open", m.state == .open && front?.isActive == true && visitor?.isActive == false)
        visitor?.forceTerminate(); await wait(0.5)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil); await wait(0.3); check("also when the desktop changes", m.state == .open)
        key(53, "\u{1b}", []); await wait(0.9); check("Escape closes and unpins it", m.state == .asleep && !m.isPinned)
        c.go(.open); await wait(0.9)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil); await wait(0.9); check("unpinned, a desktop change closes it", m.state == .asleep)
        check("this is not full screen", !FullScreen.isOn(m.layout.screen))
    }
}
#endif
