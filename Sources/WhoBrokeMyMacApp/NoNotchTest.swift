#if TESTING
import AppKit

/// A Mac without a notch: everything lives in the menu bar. The pointer never moves.
@MainActor
enum NoNotchTest {
    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0
        func check(_ name: String, _ ok: Bool) {
            // Full screen hides the menu bar, so nothing here can be judged.
            if FullScreen.isOn(c.model.layout.screen) { print("STOPPED: someone switched to a full-screen app before:", name); fflush(stdout); exit(3) }
            print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 }
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ w: NSWindow?, _ name: String) {
            guard let w, let i = SelfTest.picture(of: w) else { return check("a picture of \(name)", false) }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        c.pointerForTests = false
        await wait(2)
        let l = c.model.layout, s = c.settings
        print("     pill", l.notch)
        check("lives in the menu bar without being told", s.home == .notch && s.livesIn == .menuBar && c.spot.isShown && l.isAside && c.lastPill?.frame == l.notch)
        check("draws nothing at the top centre", !c.panel.isVisible && !c.pill.isVisible)
        c.pointerForTests = true; c.hover(true); await wait(0.6)
        check("pointing does nothing", c.model.state == .asleep)
        c.pointerForTests = false
        c.go(.surfacing); await wait(0.8); shot(c.panel, "1-alert")
        check("an alert grows from the pill, on the screen", c.panel.isVisible && c.panel.frame.maxX == l.notch.maxX && l.screen.contains(c.panel.frame))
        c.go(.asleep); await wait(0.8)
        s.opener = .shortcut; c.spot.press(); await wait(1); shot(c.panel, "2-open")
        check("a click opens it, whatever opens it elsewhere", c.model.state == .open && l.screen.contains(c.panel.frame))
        c.showSettings(); await wait(1.2); shot(c.settingsWindow.window, "3-settings")
        check("Settings opens", c.settingsWindow.window?.isVisible == true)
        c.notchForTests = true; c.lookForNotch(); await wait(0.6); shot(c.settingsWindow.window, "4-settings-with-notch")
        check("a notch that appears brings it back there", s.livesIn == .notch && !c.spot.isShown && !c.model.layout.isAside && c.panel.isVisible)
        print(failed == 0 ? "all passed" : "\(failed) failed"); fflush(stdout)
        if failed > 0 { exit(1) }
    }
}
#endif
