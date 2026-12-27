import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController!

    func applicationDidFinishLaunching(_ n: Notification) {
        HotKey.action = { [weak self] in self?.notch.toggle() }
        #if TESTING
        if QuitTest.start(CommandLine.arguments) { return }
        notch = TestOptions.start(CommandLine.arguments)
        #else
        Settings.moveIn(to: .standard)
        notch = NotchController(forceVirtual: false, settings: Settings())
        #endif
        // Opening the app makes it the one in front. Hand that straight back, so typing isn't interrupted.
        NSApp.hide(nil)
        NSApp.unhideWithoutActivation()
    }

    @objc func showSettings() { notch.showSettings() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
