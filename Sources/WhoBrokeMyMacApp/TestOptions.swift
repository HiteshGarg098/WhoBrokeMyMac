#if TESTING
import AppKit

/// Launch options for development. Only `scripts/build-app.sh --testing` includes them, never the app people use:
///   --virtual-notch   draw the pill even on a Mac with a notch
///   --no-notch        behave as on a Mac that has never had a notch
///   --no-notch-test DIR  check that, then pretend a notch appears, saving pictures. Needs --no-notch
///   --welcome-test DIR  show the first-launch welcome with its sound, saving a picture. Takes about 15 seconds
///   --swipe-test DIR  leave the open panel behind by switching to a full-screen app. Use scripts/swipe-test.sh
///   --log             print each state change
///   --cost            measure the app's own processor use, asleep and open, then quit
///   --check-login     turn "open at login" on, then back to how it was, and report what macOS said
///   --show ID DIR    look inside one running app and save pictures. A simulated phone is then shut down, so name only a test one
///   --demo DIR        save the README's pictures, using made-up readings, then quit
///   --quit-test DIR   quit and stop throwaway apps in a window hidden behind the desktop, saving pictures, so the Mac can stay in use
///   --hold-job PID    keep the Mac awake until that job ends, as the Keep awake page would, with nothing on screen. scripts/awake-test.py uses it
///   --proof-test      watch a real leaking app and a pretend battery, with nothing on screen. Use scripts/proof-test.sh
///   --share-test DIR  share the notch with another notch app that is already running, saving pictures
///   --self-test DIR   walk through every state, save a picture of each, then quit
@MainActor
enum TestOptions {
    static func start(_ args: [String]) -> NotchController {
        // A test must not change the person's own settings.
        let suite = "app.whobrokemymac.self-test"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let notch = NotchController(forceVirtual: args.contains("--virtual-notch") || args.contains("--no-notch"), settings: Settings(store: UserDefaults(suiteName: suite)!), hasNotch: args.contains("--no-notch") ? false : nil)
        // Someone's real Claude sessions must not interrupt a test.
        notch.settings.tellsAboutClaude = false
        // Another notch app must not interrupt the other tests. Opened by hand, this copy behaves like the real one.
        let tests = ["--self-test", "--demo", "--show", "--cost", "--check-login", "--menu-test", "--no-notch-test", "--welcome-test", "--swipe-test"]
        if args.contains(where: tests.contains) { notch.findNeighbour = { _, _ in nil } }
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
        if let i = args.firstIndex(of: "--demo"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await Demo.run(notch, into: dir); NSApp.terminate(nil) }
        }
        if let i = args.firstIndex(of: "--share-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await ShareTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
        if let i = args.firstIndex(of: "--no-notch-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await NoNotchTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
        if let i = args.firstIndex(of: "--welcome-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await WelcomeTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
        if let i = args.firstIndex(of: "--swipe-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await SwipeTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
        if args.contains("--cost") { Task { await SelfTest.cost(notch); NSApp.terminate(nil) } }
        if let i = args.firstIndex(of: "--self-test"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await SelfTest.run(notch, into: dir); NSApp.terminate(nil) }
        }
        return notch
    }
}
#endif
