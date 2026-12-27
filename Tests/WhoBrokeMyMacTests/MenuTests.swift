import AppKit
import Testing
@testable import WhoBrokeMyMacApp
@testable import WhoBrokeMyMacCore

/// The menu is a way to quit, so it has to open wherever the notch is clicked, whatever is drawn there.
@MainActor @Test(arguments: [NotchState.asleep, .peek, .open]) func rightClickOpensTheMenu(state: NotchState) {
    _ = NSApplication.shared
    let suite = "app.whobrokemymac.unit-test-menu", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    let s = Settings(store: d); s.opener = .notch
    let c = NotchController(forceVirtual: true, settings: s)
    var titles: [String] = []
    c.panel.showMenu = { menu, _, _ in titles = menu.items.map(\.title) }
    c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.model.pause(true); c.pointerForTests = true
    defer { c.go(.asleep); c.panel.orderOut(nil) }
    c.go(state)
    for (type, flags) in [(NSEvent.EventType.rightMouseDown, NSEvent.ModifierFlags()), (.leftMouseDown, .control)] {
        titles = []
        c.panel.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: c.panel.frame.width / 2, y: c.panel.frame.height - 8), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        #expect(titles.contains("Quit WhoBrokeMyMac"), "\(state), \(type.rawValue): \(titles)")
    }
}

@MainActor @Test func theAppCanQuitItself() {
    let suite = "app.whobrokemymac.unit-test-self", d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    let m = AppModel(layout: .noScreen, settings: Settings(store: d)), me = AppIdentity(id: Guide.ownID, name: "WhoBrokeMyMac")
    var quits = 0
    m.quitSelf = { quits += 1 }
    #expect(m.canQuit(me) && !m.canQuit(.macOS) && !m.canQuit(AppIdentity(id: "com.apple.finder", name: "Finder")))
    m.askToQuit(me)
    #expect(m.ask == .quit(me) && quits == 0 && m.warning?.says.contains("stop watching") == true)
    m.confirm()
    #expect(quits == 1 && m.closing == nil)
}
