import AppKit
import Testing
@testable import WhoBrokeMyMacApp

private let screen = CGRect(x: 0, y: 0, width: 1470, height: 956), notch = CGRect(x: 646, y: 0, width: 179, height: 32)
private let atoll = Neighbour.Window(pid: 7, layer: 27, alpha: 1, frame: CGRect(x: 415, y: -4, width: 640, height: 222))
private func owner(_ w: Neighbour.Window...) -> pid_t? { Neighbour.owner(of: w, notch: notch, screen: screen, menuBar: 24) { $0 != 1 } }

@Test func findsAnotherNotchAppAndNothingElse() {
    #expect(owner(atoll) == 7)
    var w = atoll; w.pid = 1; #expect(owner(w) == nil, "macOS or WhoBrokeMyMac itself")
    #expect(owner(w, atoll) == 7)
    w = atoll; w.alpha = 0; #expect(owner(w) == nil, "invisible")
    w = atoll; w.layer = 0; #expect(owner(w) == nil, "an ordinary window")
    w = atoll; w.frame = CGRect(x: 0, y: 0, width: 1470, height: 33); #expect(owner(w) == nil, "as wide as the menu bar")
    w = atoll; w.frame = CGRect(x: 700, y: 0, width: 300, height: 400); #expect(owner(w) == nil, "a menu that reaches the notch")
    w = atoll; w.frame = CGRect(x: 415, y: 33, width: 640, height: 222); #expect(owner(w) == nil, "below the notch")
}

@MainActor @Test func thePillGrowsLeftAndStaysOnScreen() throws {
    let l = NotchLayout(screen: screen, topInset: 32, left: CGRect(x: 0, y: 924, width: 646, height: 32), right: CGRect(x: 825, y: 924, width: 645, height: 32))
    for x in [830.0, 1100, 1412] {
        let a = l.moved(to: try #require(MenuBarSpot.pill(in: CGRect(x: x, y: 923, width: 58, height: 33), beside: l)))
        // The hardware notch is 32 points high. Anything opened must leave that much blank at the top.
        for s in [NotchState.surfacing, .peek, .open] { #expect(a.headroom == 32 && a.frame(s).maxY == screen.maxY && a.frame(s).contains(CGPoint(x: a.notch.midX, y: a.notch.midY))) }
        #expect(a.frame(.asleep) == a.notch && !a.coversFullScreen)
        for s in [NotchState.asleep, .surfacing, .peek, .open] { #expect(screen.contains(a.frame(s)) && a.frame(s).maxX == a.notch.maxX) }
    }
    let plain = NotchLayout(screen: screen, topInset: 0, left: nil, right: nil)
    #expect(plain.coversFullScreen && plain.moved(to: CGRect(x: 1100, y: 932, width: 58, height: 22)).coversFullScreen && !l.coversFullScreen)
    // A full menu bar hides items behind the notch or off the screen.
    for x in [700.0, -4000, 1440] { #expect(MenuBarSpot.pill(in: CGRect(x: x, y: 923, width: 58, height: 33), beside: l) == nil) }
}

@MainActor @Test func asksOnceAboutAnotherNotchApp() {
    _ = NSApplication.shared
    let suite = "app.whobrokemymac.unit-test-sharing", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    let s = Settings(store: d); s.opener = .notch
    let c = NotchController(forceVirtual: true, settings: s)
    c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.model.pause(true); c.pointerForTests = false
    defer { c.go(.asleep); c.panel.orderOut(nil) }
    var there: Neighbour? = Neighbour(name: "Atoll", pid: 7)
    c.findNeighbour = { _, _ in there }
    c.isFullScreen = { _ in false }
    // Nobody can answer on a locked screen, so it doesn't ask. The Mac running this test may be locked.
    c.sight = Sight(isLocked: true); c.lookAround(); c.lookAround()
    #expect(c.neighbour == nil && c.model.sharingWith == nil, "not while locked")
    c.sight = Sight()
    c.lookAround()
    #expect(c.neighbour == nil && c.model.state == .asleep, "one glimpse isn't enough")
    c.lookAround()
    #expect(c.model.sharingWith == "Atoll" && c.model.state == .peek)
    c.model.onShare(.stay)
    #expect(s.sharing == .stay && Settings(store: d).sharing == .stay && c.model.sharingWith == nil && c.model.state == .asleep)
    s.sharing = .ask
    #expect(c.model.state == .asleep, "asked already")
    #expect(s.home == .notch && !s.pillInFullScreen)
    s.pillInFullScreen = true; #expect(Settings(store: d).pillInFullScreen)
    d.set(true, forKey: "inMenuBar"); d.removeObject(forKey: "home"); #expect(Settings(store: d).home == .menuBar)
    d.set("both", forKey: "home"); #expect(Settings(store: d).home == .both)
    there = nil; c.lookAround(); c.lookAround()
    #expect(c.neighbour == nil)
}

@MainActor @Test func settingsSitInTheMiddleClearOfTheNotch() {
    let l = NotchLayout(screen: screen, topInset: 32, left: CGRect(x: 0, y: 924, width: 646, height: 32), right: CGRect(x: 825, y: 924, width: 645, height: 32))
    // No Dock, a tall Dock, and a Dock on the left.
    for v in [CGRect(x: 0, y: 0, width: 1470, height: 923), CGRect(x: 0, y: 95, width: 1470, height: 828), CGRect(x: 80, y: 0, width: 1390, height: 923)] {
        let f = SettingsWindow.frame(on: v, below: l.frame(.peek).minY)
        #expect(abs(f.midX - v.midX) <= 1 && abs(f.midY - v.midY) <= 1 && v.contains(f) && f.height >= 360)
        #expect(!f.intersects(l.frame(.peek)) && !f.intersects(l.frame(.surfacing)))
    }
}

/// Window lists copied from macOS 26.6.
@Test func knowsFullScreenFromAZoomedWindow() {
    let bar = (layer: 24, frame: CGRect(x: 0, y: 0, width: 1470, height: 33)), icons = (layer: -2147483603, frame: screen), wallpaper = (layer: -2147483624, frame: screen)
    func window(_ x: Double, _ width: Double, _ height: Double = 923) -> (layer: Int, frame: CGRect) { (0, CGRect(x: x, y: 33, width: width, height: height)) }
    #expect(FullScreen.isOn(screen, [bar, window(0, 1470), wallpaper]), "the menu bar is still listed")
    #expect(FullScreen.isOn(screen, [bar, window(0, 733), window(737, 733), wallpaper]), "two apps side by side")
    #expect(!FullScreen.isOn(screen, [bar, window(0, 1470), icons, wallpaper]), "zoomed, with the Dock hidden")
    #expect(!FullScreen.isOn(screen, [bar, window(0, 1470, 861), icons, wallpaper]), "zoomed")
    #expect(!FullScreen.isOn(screen, [bar, icons, wallpaper]) && !FullScreen.isOn(screen, [bar, wallpaper]), "an empty desktop")
}

/// Window positions recorded on macOS 26.6 on 27 December 2026.
@Test func chromeInFullScreenCounts() {
    let icons = Int(CGWindowLevelForKey(.desktopIconWindow)), bar = (layer: Int(CGWindowLevelForKey(.mainMenuWindow)), frame: CGRect(x: 0, y: 0, width: 1470, height: 33))
    // Chrome keeps its tabs and toolbar in a separate window, so the page starts far down.
    let chrome = (layer: 0, frame: CGRect(x: 0, y: 155, width: 1470, height: 801)), code = (layer: 0, frame: CGRect(x: 0, y: 33, width: 1470, height: 923))
    #expect(FullScreen.isOn(screen, [bar, chrome]) && FullScreen.isOn(screen, [bar, code]))
    // The same windows on an ordinary desktop, which has icons behind them.
    let desktop = (layer: icons, frame: screen)
    #expect(!FullScreen.isOn(screen, [bar, chrome, desktop]) && !FullScreen.isOn(screen, [bar, code, desktop]))
    // A short window at the bottom isn't enough.
    #expect(!FullScreen.isOn(screen, [bar, (layer: 0, frame: CGRect(x: 0, y: 700, width: 1470, height: 256))]))
}

@MainActor @Test func aMacWithoutANotchLivesInTheMenuBar() {
    _ = NSApplication.shared
    let suite = "app.whobrokemymac.unit-test-no-notch", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    let s = Settings(store: d)
    s.home = .both; s.opener = .shortcut
    let c = NotchController(forceVirtual: true, settings: s, hasNotch: false)
    c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.model.pause(true); c.pointerForTests = false
    defer { c.spot.hide(); c.go(.asleep); c.panel.orderOut(nil); c.pill.orderOut(nil) }
    #expect(!s.hasNotch && s.livesIn == .menuBar && c.spot.isShown && s.notchOpens)
    c.isFullScreen = { _ in false }; c.sight = Sight()
    c.findNeighbour = { _, _ in Neighbour(name: "Atoll", pid: 7) }
    c.lookAround(); c.lookAround()
    #expect(c.model.sharingWith == nil, "nothing to share")
    // The lid opens. The earlier choices are still there.
    c.notchForTests = true; c.lookForNotch()
    #expect(s.hasNotch && s.livesIn == .both && !s.notchOpens)
    // It closes again, or WhoBrokeMyMac restarts with it closed.
    c.notchForTests = false; c.lookForNotch()
    #expect(s.hasNotch && Settings(store: d).hasNotch)
    // The settings are moved to another Mac.
    d.set("Macmini99,1", forKey: "notchedMac")
    #expect(!Settings(store: d).hasNotch)
}
