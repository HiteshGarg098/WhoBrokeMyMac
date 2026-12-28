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
        #expect(titles.contains("Quit WhoBrokeMyMac") && titles.contains("Restart WhoBrokeMyMac"), "\(state), \(type.rawValue): \(titles)")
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

/// A restart must wait for the old copy to end, then open exactly the same app, whatever its folder is called.
@Test func restartOpensTheAppOnceTheOldCopyHasGone() async throws {
    let old = Process(); old.executableURL = URL(fileURLWithPath: "/bin/sleep"); old.arguments = ["30"]
    try old.run()
    defer { old.terminate() }
    let path = "/tmp/It's \"mine\" $(x)/WhoBrokeMyMac.app", out = Pipe()
    let p = Relaunch.helper(waitingFor: old.processIdentifier, app: path, open: "/bin/echo")
    p.standardOutput = out
    try p.run()
    try await Task.sleep(for: .milliseconds(400))
    #expect(p.isRunning && old.isRunning)
    // Ended from here, not by a timer, so a slow Mac can't get the order wrong.
    old.terminate(); old.waitUntilExit()
    // echo takes the -n for itself.
    let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    #expect(said == path)
}

@MainActor @Test func keepAwakeEndsWithTheBattery() {
    let k = KeepAwake()
    var level: Int? = 21
    k.readBattery = { level }
    k.start(hours: nil, screen: false); defer { k.stop() }
    k.check(); #expect(k.isOn)
    level = 20; k.check()
    #expect(!k.isOn && k.receipt?.why == "Your battery reached 20%.")
    k.start(hours: 1, screen: false)
    #expect(!k.isOn && k.note != nil)
}

@MainActor @Test func claudeMessagesAreOffUntilChosen() {
    let suite = "app.whobrokemymac.unit-test-claude", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    #expect(!Settings(store: d).tellsAboutClaude)
    d.set(true, forKey: "tellsAboutClaude")
    #expect(Settings(store: d).tellsAboutClaude)
}

/// macOS reports the file that really runs, which for Apple's tools isn't always the name people type.
@Test(arguments: [("usr/bin/gnumake", ["/x/make"], "make", true), ("usr/bin/gnumake", ["make", "serve"], "make", false),
                  ("usr/bin/swift-package", ["/x/swift-build", "-j", "2"], "swift-build", true), ("usr/bin/swift-package", ["/x/swift-test"], "swift-test", true),
                  ("usr/bin/swift-package", ["/x/swift-run"], "swift-run", false)])
func buildsAreJobsUnderTheirRealNames(path: String, arguments: [String], title: String, isJob: Bool) {
    let full = "/Applications/Xcode.app/Contents/Developer/" + path
    let i = Guide.introduce(LaunchDetails(path: full, arguments: arguments), app: AppIdentity(id: "t", name: "Terminal"), isMain: false)
    #expect(i.title == title && i.isJob == isJob && Guide.mayBeJob(full))
}
