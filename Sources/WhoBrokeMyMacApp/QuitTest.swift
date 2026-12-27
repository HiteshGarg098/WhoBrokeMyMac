#if TESTING
import AppKit
import SwiftUI
import WhoBrokeMyMacCore

/// Closes any menu that opens, after choosing `choice` if there is one.
@MainActor private final class MenuHand: NSObject {
    var titles: [String] = [], choice: String?
    @objc func began(_ n: Notification) {
        guard let menu = n.object as? NSMenu else { return }
        titles = menu.items.map(\.title)
        perform(#selector(end(_:)), with: menu, afterDelay: 0.4, inModes: [.eventTracking, .common])
    }
    @objc func end(_ menu: NSMenu) {
        menu.cancelTracking()
        if let choice, let i = menu.items.firstIndex(where: { $0.title == choice }) { menu.performActionForItem(at: i) }
    }
}

/// Quits real throwaway apps with the real panel, in a window behind the desktop picture. Nothing shows and nothing takes the keyboard.
@MainActor
enum QuitTest {
    private static var window: NSPanel?

    static func start(_ args: [String]) -> Bool {
        if let i = args.firstIndex(of: "--menu-test"), i + 1 < args.count { Task { await quitSelf(URL(fileURLWithPath: args[i + 1])) }; return true }
        if let i = args.firstIndex(of: "--hold-job"), i + 1 < args.count, let pid = Int32(args[i + 1]) { Task { await ProofTest.hold(pid, listed: !args.contains("--unlisted")) }; return true }
        if args.contains("--proof-test") { Task { exit(await ProofTest.run(fast: !args.contains("--real-time")) == 0 ? 0 : 1) }; return true }
        guard let i = args.firstIndex(of: "--quit-test"), i + 1 < args.count else { return false }
        let phone = args.firstIndex(of: "--phone").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        Task { let failed = await run(URL(fileURLWithPath: args[i + 1]), phone: phone); fflush(stdout); exit(failed == 0 ? 0 : 1) }
        return true
    }

    /// Right-clicks the real notch, dismisses the real menu, then quits with it. A menu shows for a moment.
    private static func quitSelf(_ dir: URL) async {
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { exit(1) } }
        let suite = "app.whobrokemymac.quit-test"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let settings = Settings(store: UserDefaults(suiteName: suite)!)
        settings.opener = .notch; settings.tellsAboutClaude = false
        let c = NotchController(forceVirtual: true, settings: settings), m = c.model, size = NotchLayout.noScreen.size(.open)
        c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.pointerForTests = false
        let p = NSPanel(contentRect: CGRect(origin: NSScreen.main?.frame.origin ?? .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window = p
        p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); p.ignoresMouseEvents = true; p.backgroundColor = .black
        p.contentView = NSHostingView(rootView: OpenView(model: m, still: true, showSettings: {}).frame(width: size.width, height: size.height, alignment: .top).background(.black))
        p.orderFrontRegardless()
        func shot(_ n: String) { if let i = SelfTest.picture(of: p) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(n + ".png")) } }
        let start = Date()
        while m.snapshot?.apps.contains(where: { $0.app.id == Guide.ownID }) != true, Date().timeIntervalSince(start) < 15 { try? await Task.sleep(for: .milliseconds(100)) }
        m.enter(.open); m.look(inside: Guide.ownID); try? await Task.sleep(for: .seconds(1)); shot("own-page")
        if let r = m.rows.first(where: { $0.key?.pid == getpid() }) { m.meet(r); try? await Task.sleep(for: .milliseconds(500)); shot("own-process"); m.askToStop(r) }
        check("its own process offers to quit", m.ask != nil); try? await Task.sleep(for: .milliseconds(500)); shot("own-question"); print("says:", m.warning?.says ?? "")
        m.enter(.asleep)
        let hand = MenuHand()
        NotificationCenter.default.addObserver(hand, selector: #selector(MenuHand.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        func rightClick() async {
            hand.titles = []
            let f = c.panel.frame
            // Through the app's own queue, as a real click arrives.
            NSApp.postEvent(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: f.width / 2, y: f.height - 8), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            try? await Task.sleep(for: .seconds(1.2))
        }
        await rightClick(); print("menu:", hand.titles); check("a right-click opens the menu", hand.titles.contains("Quit WhoBrokeMyMac")); check("dismissing it keeps the app open", true)
        hand.choice = CommandLine.arguments.contains("--restart") ? "Restart WhoBrokeMyMac" : "Quit WhoBrokeMyMac"; print("choosing", hand.choice!); fflush(stdout)
        await rightClick()
        check("choosing it closes the app", false)
    }

    /// `phone` is the identifier of a simulated phone made for this. It is shut down.
    private static func run(_ dir: URL, phone: String?) async -> Int {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ s: Double, _ done: () -> Bool) async -> Bool {
            let start = Date()
            while !done() { if Date().timeIntervalSince(start) > s { return false }; await wait(0.03) }
            return true
        }
        let suite = "app.whobrokemymac.quit-test"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let settings = Settings(store: UserDefaults(suiteName: suite)!)
        settings.tellsAboutClaude = false
        let m = AppModel(layout: .noScreen, settings: settings), size = NotchLayout.noScreen.size(.open)
        let p = NSPanel(contentRect: CGRect(origin: NSScreen.main?.frame.origin ?? .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window = p
        p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        p.ignoresMouseEvents = true; p.backgroundColor = .black
        p.contentView = NSHostingView(rootView: OpenView(model: m, still: CommandLine.arguments.contains("--still"), showSettings: {}).frame(width: size.width, height: size.height, alignment: .top).background(.black))
        p.orderFrontRegardless()
        func shot(_ n: String) {
            guard let i = SelfTest.picture(of: p) else { return check("a picture of \(n)", false) }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("q-" + n + ".png"))
        }
        m.start(); m.enter(.open)

        if let phone {
            let id = "sim:" + phone
            guard await until(90, { m.snapshot?.apps.contains { $0.app.id.caseInsensitiveCompare(id) == .orderedSame } == true }),
                  let app = m.snapshot?.apps.first(where: { $0.app.id.caseInsensitiveCompare(id) == .orderedSame })?.app else { check("found the phone", false); return failed }
            m.look(inside: app.id); await wait(1); m.askToQuit(app); await wait(0.8); shot("phone-question"); print("says:", m.warning?.says ?? "none")
            check("it knows a test is using the phone", m.phoneTest?.project == "Practice")
            m.confirm(); await wait(0.8); shot("phone-closing"); print("title:", m.title)
            check("the phone goes", await until(40) { m.closing?.stage == .gone }); await wait(0.25); shot("phone-gone")
            print("waiting for the phone to come back"); fflush(stdout)
            check("it says the phone came back", await until(58) { m.comeback != nil }); await wait(0.3); shot("phone-back"); print("title:", m.title)
            return failed
        }

        let quiet = NSWorkspace.OpenConfiguration(); quiet.activates = false
        func open(_ n: String) async -> NSRunningApplication? { try? await NSWorkspace.shared.openApplication(at: dir.appendingPathComponent(n + ".app"), configuration: quiet) }
        guard let polite = await open("Polite"), let stubborn = await open("Stubborn"), let phoenix = await open("Phoenix") else { check("the test apps start", false); return failed }
        var all = [polite, stubborn, phoenix]
        defer { for a in all where !a.isTerminated { a.forceTerminate() } }
        func identity(_ n: String) -> AppIdentity? { m.snapshot?.apps.first { $0.app.id == "app.whobrokemymac.test." + n }?.app }
        check("the test apps are seen", await until(15) { ["Polite", "Stubborn", "Phoenix"].allSatisfy { identity($0) != nil } }); await wait(2.5)

        // One that closes when asked.
        guard let app = identity("Polite") else { return failed }
        m.askToQuit(app); await wait(0.9); shot("1-question"); m.confirm(); await wait(0.4)
        shot("2-trembling"); check("it trembles while closing", m.closing?.stage == .waiting)
        check("it bursts only once it has gone", await until(5) { m.closing?.stage == .gone } && polite.isTerminated)
        for (i, d) in [0.06, 0.12, 0.2, 0.3].enumerated() { await wait(d); shot("3-burst-\(i)") }
        check("the panel returns", await until(2) { m.closing == nil } && m.title.0 == "Polite is gone")
        await wait(0.1); shot("4-back-a"); await wait(0.6); shot("4-back-b")
        check("it says what came back", await until(8) { m.gain?.freed != nil }); shot("5-freed"); print("title:", m.title)
        // The same app again, started by something else.
        if let again = await open("Polite") { all.append(again) }
        check("an app that returns is mentioned", await until(12) { m.comeback?.name == "Polite" }); await wait(0.2); shot("6-came-back"); print("title:", m.title)

        // A helper that its app starts again.
        if let home = identity("Phoenix") {
            m.look(inside: home.id); await wait(1.2)
            if let r = m.rows.first(where: { $0.intro.title == "sleep" }) {
                m.askToStop(r); await wait(0.3); m.confirm()
                check("a process bursts too", await until(5) { m.closing?.stage == .gone }); await wait(0.15); shot("7-process-burst")
                check("its return is explained", await until(12) { m.comeback != nil } && m.comeback?.cause == "Phoenix started it again."); await wait(0.2); shot("8-process-back"); print("title:", m.title)
            } else { check("found the helper", false) }
            m.goBack()
        } else { check("found Phoenix", false) }

        // A process that ignores the request. (An app would be brought to the front, which would interrupt whoever is using the Mac.)
        if let home = identity("Stubborn") {
            m.look(inside: home.id); await wait(1.2)
            if let r = m.rows.first(where: { $0.intro.title == "zsh" }), let k = r.key {
                m.askToStop(r); m.confirm()
                check("one that stays is reported", await until(8) { m.closing?.stage == .stuck } && ProcessControl.isRunning(k)); await wait(0.3); shot("9-stuck")
                m.askToForce(); await wait(0.3); shot("10-force"); m.goBack(); check("backing out of force returns to the choices", m.closing?.stage == .stuck)
                m.dismissClosing(); check("Wait leaves it alone", m.closing == nil && ProcessControl.isRunning(k) && m.departure == nil)
                m.askToStop(r); m.confirm(); await wait(0.2); m.enter(.asleep); m.enter(.open)
                check("reopening the panel finds it still closing", m.closing?.stage == .waiting)
                _ = await until(8) { m.closing?.stage == .stuck }; m.askToForce(); m.confirm()
                check("force ends it", await until(5) { m.closing?.stage == .gone } && !ProcessControl.isRunning(k))
                m.enter(.asleep); check("closing the panel ends the burst", m.closing == nil)
            } else { check("found the stubborn process", false) }
        } else { check("found Stubborn", false) }
        print(failed == 0 ? "all passed" : "\(failed) failed")
        return failed
    }
}
#endif
