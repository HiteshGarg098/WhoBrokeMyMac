#if TESTING
import AppKit

/// Leaves the open panel behind, as a swipe to a full-screen app does, and times how long it stays in the way there.
/// DIR holds two stand-ins: Full.app fills a screen of its own, and Small.app has a window on the desktop.
@MainActor
enum SwipeTest {
    /// Asks the window server, not AppKit, what is on the screen. Runs on its own thread so a busy app can't hide a flicker.
    final class Watch: @unchecked Sendable {
        struct Look { var at: Date, isShown: Bool, height: Double }
        private let lock = NSLock()
        private var all: [Look] = [], on = true
        init(_ window: Int) {
            Thread.detachNewThread { [self] in
                while lock.withLock({ on }) {
                    let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window)) as? [[String: Any]])?.first
                    let b = (w?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
                    let l = Look(at: .now, isShown: w?[kCGWindowIsOnscreen as String] as? Bool ?? false, height: b.map { Double($0.height) } ?? 0)
                    lock.withLock { all.append(l) }
                    usleep(8000)
                }
            }
        }
        func stop() -> [Look] { lock.withLock { on = false; return all } }
    }

    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ s: Double, _ done: () -> Bool) async -> Bool {
            let end = Date(timeIntervalSinceNow: s)
            while !done(), Date() < end { await wait(0.05) }
            return done()
        }
        func open(_ app: String) { _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: [dir.appendingPathComponent(app + ".app").path]) }
        var landed: Date?
        let token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { landed = .now } }
        defer { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        func go(to app: String) async -> Bool { landed = nil; open(app); let ok = await until(6) { landed != nil }; return ok }
        c.pointerForTests = false; c.swipesInTests = true
        let closed = c.model.layout.frame(.asleep).height

        for round in 1...3 {
            // The last round is Command-Tab, which brings the app forward before the desktop moves.
            c.swipesInTests = round < 3
            if await !go(to: "Small") && round > 1 { check("back to the desktop", false) }
            await wait(1)
            c.go(.open); await wait(1)
            check("\(round): opens on the desktop", c.model.state == .open && c.panel.isOnActiveSpace)
            let watch = Watch(c.panel.windowNumber)
            check("\(round): switches to the full-screen app", await go(to: "Full"))
            await wait(1.2)
            let looks = watch.stop(), after = looks.filter { $0.at >= landed ?? .now }
            var last: (Bool, Double)?
            for l in looks where last == nil || last! != (l.isShown, l.height) { last = (l.isShown, l.height); print(String(format: "     %+.3f s  %@, %.0f high", l.at.timeIntervalSince(landed ?? .now), l.isShown ? "shown" : "hidden", l.height)) }
            let inTheWay = after.last { $0.isShown && $0.height > closed + 1 }.map { $0.at.timeIntervalSince(landed!) } ?? 0
            check(String(format: "\(round): gone on arrival (in the way for %.0f ms)", inTheWay * 1000), inTheWay < 0.03)
            check("\(round): closed, and there for the next time", c.model.state == .asleep && c.panel.isVisible && c.panel.isOnActiveSpace && abs(c.panel.frame.height - closed) < 1)
            check("\(round): the keyboard is the other app's", !c.panel.isKeyWindow)
        }
        c.swipesInTests = true
        c.go(.open); await wait(1)
        check("the shortcut opens it over a full-screen app", c.model.state == .open && c.panel.isVisible && c.panel.isOnActiveSpace)
        c.model.isPinned = true; await wait(0.2)
        check("back to the desktop", await go(to: "Small")); await wait(0.8)
        check("a pinned panel comes along", c.model.state == .open && c.panel.isVisible && c.panel.isOnActiveSpace)
        c.model.isPinned = false; await wait(0.3)
        check("unpinned, it is left behind again", await go(to: "Full")); await wait(1)
        check("and closed", c.model.state == .asleep && c.panel.isOnActiveSpace)
        c.go(.open); await wait(0.6); c.go(.asleep); await wait(0.8)
        check("then closes", c.model.state == .asleep && c.panel.isOnActiveSpace)
        print(failed == 0 ? "all passed" : "\(failed) failed"); fflush(stdout)
        if failed > 0 { exit(1) }
    }
}
#endif
