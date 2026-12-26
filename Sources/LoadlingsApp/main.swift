import AppKit

/// Launch options for development:
///   --virtual-notch   draw the pill even on a Mac with a notch
///   --log             print each state change
///   --self-test DIR   walk through every state, save a picture of each, then quit
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController!

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        notch = NotchController(forceVirtual: args.contains("--virtual-notch"))
        // Opening the app makes it the one in front. Hand that straight back, so typing isn't interrupted.
        NSApp.hide(nil)
        NSApp.unhideWithoutActivation()
        let start = Date()
        if args.contains("--log") {
            notch.log = { print(String(format: "%.1fs", Date().timeIntervalSince(start)), $0); fflush(stdout) }
        }
        let ok = HotKey.register { [weak self] in self?.notch.toggle() }
        if !ok { NSLog("Loadlings: Control-Option-L is already used by another app.") }
        if let i = args.firstIndex(of: "--self-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await SelfTest.run(notch, into: dir, hotKey: ok); NSApp.terminate(nil) }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
