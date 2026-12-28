import AppKit
import Testing
@testable import WhoBrokeMyMacApp

@MainActor @Test func saysHelloOnceWhenSomeoneCanSeeIt() {
    _ = NSApplication.shared
    let suite = "app.whobrokemymac.unit-test-welcome", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    func make() -> (NotchController, Settings) {
        let s = Settings(store: d), c = NotchController(forceVirtual: true, settings: s)
        c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.model.pause(true); c.pointerForTests = false
        c.findNeighbour = { _, _ in nil }; c.isFullScreen = { _ in false }; c.sight = Sight()
        return (c, s)
    }
    let (c, s) = make()
    s.opener = .notch
    var sounds = 0
    c.playWelcome = { sounds += 1 }
    c.sight = Sight(isLocked: true); c.tryWelcome()
    #expect(c.model.state == .asleep && !s.hasWelcomed, "not on a locked screen")
    c.sight = Sight(); c.isFullScreen = { _ in true }; c.tryWelcome()
    #expect(c.model.state == .asleep && !s.hasWelcomed && sounds == 0, "not over a film")
    c.isFullScreen = { _ in false }; c.tryWelcome()
    #expect(c.model.state == .surfacing && c.model.notice?.title == "You're all set" && sounds == 1 && s.hasWelcomed)
    c.go(.asleep); c.tryWelcome()
    #expect(c.model.state == .asleep && sounds == 1 && Settings(store: d).hasWelcomed, "only once, even after a restart")
    c.panel.orderOut(nil)

    // Someone who has found the panel needs no welcome, nor does someone who asked for no messages.
    for quiet in [false, true] {
        d.removeObject(forKey: "hasWelcomed"); d.set(quiet, forKey: "glowOnly")
        let (c, s) = make()
        c.playWelcome = { sounds += 1 }
        if !quiet { c.go(.open) }
        c.tryWelcome()
        #expect(s.hasWelcomed && sounds == 1 && c.model.notice == nil)
        c.go(.asleep); c.panel.orderOut(nil)
    }
}

@MainActor @Test func theWelcomeFitsOnOneLine() {
    _ = NSApplication.shared
    let suite = "app.whobrokemymac.unit-test-greeting", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    let s = Settings(store: d); s.opener = .notch
    let c = NotchController(forceVirtual: true, settings: s)
    c.model.pause(true); defer { c.panel.orderOut(nil) }
    var all = [c.greeting]
    s.opener = .shortcut; s.shortcutIsTaken = false; all.append(c.greeting)
    c.model.layout = c.model.layout.moved(to: CGRect(x: 1100, y: 932, width: 58, height: 22)); all.append(c.greeting)
    #expect(Set(all).count == 3)
    // 420 wide, less the margins, the creature and the gap beside it.
    for t in all { #expect(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size().width <= 420 - 44 - 76, "\(t)") }
}
