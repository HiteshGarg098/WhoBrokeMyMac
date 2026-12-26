import AppKit

/// Launch options for development:
///   --virtual-notch   draw the pill even on a Mac with a notch
///   --log             print each state change
///   --cost            measure Loadlings' own processor use, asleep and open, then quit
///   --check-login     turn "open at login" on, then back to how it was, and report what macOS said
///   --show ID DIR    look inside one running app and save pictures. A simulated phone is then shut down, so name only a test one
///   --self-test DIR   walk through every state, save a picture of each, then quit
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController!

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        HotKey.action = { [weak self] in self?.notch.toggle() }
        // A test must not change the person's own settings.
        let testing = args.contains("--self-test") || args.contains("--cost") || args.contains("--show"), suite = "app.loadlings.self-test"
        if testing { UserDefaults.standard.removePersistentDomain(forName: suite) }
        notch = NotchController(forceVirtual: args.contains("--virtual-notch"), settings: Settings(store: testing ? UserDefaults(suiteName: suite)! : .standard))
        // Someone's real Claude sessions must not interrupt a test.
        if testing { notch.settings.tellsAboutClaude = false }
        // Opening the app makes it the one in front. Hand that straight back, so typing isn't interrupted.
        NSApp.hide(nil)
        NSApp.unhideWithoutActivation()
        let start = Date()
        if args.contains("--log") {
            notch.log = { print(String(format: "%.1fs", Date().timeIntervalSince(start)), $0); fflush(stdout) }
        }
        if args.contains("--check-login") {
            func now() -> String { ["off", "on", "needs approval", "not found"][LaunchAtLogin.status.rawValue] }
            let before = LaunchAtLogin.status == .enabled
            print("before:", now())
            do { try LaunchAtLogin.set(true); print("after turning on:", now()) } catch { print("turning on failed:", error) }
            if !before { do { try LaunchAtLogin.set(false); print("after turning off:", now()) } catch { print("turning off failed:", error) } }
            NSApp.terminate(nil)
        }
        if let i = args.firstIndex(of: "--show"), args.count > i + 2 {
            let dir = URL(fileURLWithPath: args[i + 2])
            Task { await SelfTest.show(notch, args[i + 1], into: dir); NSApp.terminate(nil) }
        }
        if args.contains("--cost") { Task { await SelfTest.cost(notch); NSApp.terminate(nil) } }
        if let i = args.firstIndex(of: "--self-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await SelfTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
    }

    @objc func showSettings() { notch.showSettings() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
