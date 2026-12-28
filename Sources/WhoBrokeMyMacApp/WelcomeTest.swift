#if TESTING
import AppKit

/// The welcome as a new person gets it, on the real screen and with its sound.
@MainActor
enum WelcomeTest {
    static func run(_ c: NotchController, into dir: URL) async {
        var failed = 0, sounds = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        if Sight.isLockedNow || FullScreen.isOn(c.model.layout.screen) { print("STOPPED: needs an unlocked Mac with no full-screen app"); fflush(stdout); exit(3) }
        c.pointerForTests = false
        let play = c.playWelcome
        c.playWelcome = { sounds += 1; play() }
        c.welcome()
        await wait(3)
        check("it appears", c.model.state == .surfacing && c.model.notice?.title == "You're all set")
        print("     says:", c.model.notice?.detail ?? "nothing")
        let name = c.model.layout.isAside ? "welcome-pill" : "welcome-notch"
        if let i = SelfTest.picture(of: c.panel) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png")) }
        else { check("a picture", false) }
        check("with one sound", sounds == 1)
        await wait(5); check("it stays long enough to read", c.model.state == .surfacing)
        await wait(5); check("then goes away", c.model.state == .asleep)
        c.welcome(); await wait(2); check("and never returns", c.model.state == .asleep && sounds == 1)
        if failed > 0 { exit(1) }
        print("all passed"); fflush(stdout)
    }
}
#endif
