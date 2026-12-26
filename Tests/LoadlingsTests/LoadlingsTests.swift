import Foundation
import Testing
@testable import LoadlingsApp
@testable import LoadlingsCore

private let cores = UInt64(ProcessInfo.processInfo.processorCount)
private let second: UInt64 = 1_000_000_000

private func sample(at t: UInt64, _ ps: [ProcessCounters], busy: UInt64 = 0, ticks: UInt64 = 0, used: UInt64 = 0) -> RawSample {
    var s = SystemCounters()
    s.cpuBusyTicks = busy; s.cpuTotalTicks = ticks; s.memoryUsed = used; s.diskBytes = 0
    return RawSample(machTime: t, nanos: t, processes: Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, $0) }), system: s)
}
/// Pids under 100 belong to Alpha, the rest to Beta.
private func who(_ p: ProcessCounters) -> (app: AppIdentity, path: String) {
    p.pid < 100 ? (AppIdentity(id: "a", name: "Alpha"), "/x/alpha") : (AppIdentity(id: "b", name: "Beta"), "/x/beta")
}
private func app(_ s: Snapshot, _ n: String) -> Usage { s.apps.first { $0.app.name == n }?.usage ?? Usage() }
private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

@Test func oneFullCoreIsOneShareOfTheMac() {
    let s = Comparison.snapshot(from: sample(at: second, [.init(pid: 1, cpuNanos: 5)]),
                                to: sample(at: 2 * second, [.init(pid: 1, cpuNanos: 5 + second)], busy: 50, ticks: 100), identify: who)
    #expect(near(app(s, "Alpha").cpu, 1 / Double(cores)))
    #expect(near(s.total.cpu, 0.5))
    #expect(near(app(s, "macOS").cpu, 0.5 - 1 / Double(cores)))
}

@Test func appsAddUpToTheTotal() {
    let s = Comparison.snapshot(from: sample(at: second, [.init(pid: 1), .init(pid: 200)]),
                                to: sample(at: 2 * second, [.init(pid: 1, cpuNanos: second / 2), .init(pid: 200, cpuNanos: second / 4)], busy: 80, ticks: 100), identify: who)
    #expect(near(s.apps.reduce(0) { $0 + $1.usage.cpu }, s.total.cpu))
}

@Test func oldProcessSeenForTheFirstTimeIsNotASpike() {
    let s = Comparison.snapshot(from: sample(at: 5 * second, []),
                                to: sample(at: 6 * second, [.init(pid: 1, started: second, cpuNanos: 900 * second)]), identify: who)
    #expect(app(s, "Alpha").cpu == 0)
}

@Test func newProcessCountsFromLaunch() {
    let s = Comparison.snapshot(from: sample(at: 5 * second, []),
                                to: sample(at: 6 * second, [.init(pid: 1, started: 5 * second + 1, cpuNanos: second / 2)]), identify: who)
    #expect(near(app(s, "Alpha").cpu, 0.5 / Double(cores)))
}

@Test func reusedPidDoesNotInheritHistory() {
    let s = Comparison.snapshot(from: sample(at: 5 * second, [.init(pid: 1, started: 1, cpuNanos: 100)]),
                                to: sample(at: 6 * second, [.init(pid: 1, started: 5 * second + 1, cpuNanos: second)]), identify: who)
    #expect(near(app(s, "Alpha").cpu, 1 / Double(cores)))
}

@Test func shortLivedChildrenAreCreditedToTheirParent() {
    let s = Comparison.snapshot(from: sample(at: second, [.init(pid: 1)]),
                                to: sample(at: 2 * second, [.init(pid: 1, finishedChildrenNanos: second)], busy: 1, ticks: 1), identify: who)
    #expect(near(app(s, "Alpha").cpu, 1 / Double(cores)))
}

@Test func workAlreadySeenInAChildIsNotCountedTwice() {
    let s = Comparison.snapshot(from: sample(at: second, [.init(pid: 1), .init(pid: 2, parent: 1, cpuNanos: 9 * second)]),
                                to: sample(at: 2 * second, [.init(pid: 1, finishedChildrenNanos: 10 * second)]), identify: who)
    #expect(near(app(s, "Alpha").cpu, 1 / Double(cores)))
}

@Test func closedGPUConnectionIsNotNegative() {
    var a = sample(at: second, [.init(pid: 1)]), b = sample(at: 2 * second, [.init(pid: 1)])
    a.gpuClients = [7: .init(pid: 1, nanos: 900), 8: .init(pid: 1, nanos: 0)]
    b.gpuClients = [8: .init(pid: 1, nanos: second / 4)]
    let s = Comparison.snapshot(from: a, to: b, identify: who)
    #expect(near(app(s, "Alpha").gpu, 0.25))
    #expect(!s.unavailable.contains(.gpu) && s.unavailable.contains(.network))
}

@Test func unreadableMemoryGoesToMacOS() {
    let s = Comparison.snapshot(from: sample(at: second, []),
                                to: sample(at: 2 * second, [.init(pid: 1, memoryBytes: 300)], used: 1000), identify: who)
    #expect(app(s, "macOS").memory == 700 && s.total.memory == 1000)
}

@Test func parsesNettop() {
    let r = NetworkReader.parse(",bytes_in,bytes_out,\nGoogle Chrome H.812,10,5,\ncom.apple.x.9,1,1,\nodd, name.44,3,4,\n")
    #expect(r == [812: 15, 9: 2, 44: 7])
    #expect(NetworkReader.parse("nonsense") == nil)
}

@Test(arguments: [
    ("/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/h", "Google Chrome"),
    ("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", "Terminal"),
    ("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", "Finder"),
    ("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", "macOS"),
    ("/usr/libexec/secd", "macOS"), ("", "macOS"),
    ("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/SimulatorTrampoline.xpc/Contents/MacOS/SimulatorTrampoline", "Simulator"),
    ("/Users/me/.local/share/claude/versions/2.1.348", "claude"),
    ("/opt/homebrew/opt/postgresql/bin/postgres", "postgres"),
])
func groupsByOutermostApp(path: String, expected: String) {
    #expect(AppGrouper.app(chain: [path], responsible: "") { _ in nil }.name == expected)
}

@Test func readsTheGPUClientOwner() {
    #expect(RegistryReader.pid(from: "pid 161, WindowServer") == 161)
    #expect(RegistryReader.pid(from: "WindowServer") == nil)
}

private let python = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
@Test(arguments: [
    ([python, "/bin/zsh", "/usr/bin/login", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"], "", "Terminal"),
    ([python, "/bin/zsh", "/Users/me/.local/bin/herdr"], "", "herdr"),
    (["/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/c"], "/Applications/Safari.app/Contents/MacOS/Safari", "Safari"),
    (["/opt/homebrew/bin/node", "/bin/zsh", "/Applications/Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/h"], "", "Code"),
])
func creditsToolsToTheAppThatLaunchedThem(chain: [String], responsible: String, expected: String) {
    #expect(AppGrouper.app(chain: chain, responsible: responsible) { _ in nil }.name == expected)
}

@Test func networkRatesUseTheirOwnInterval() {
    let a = NetworkSample(machTime: second, nanos: second, bytes: [1: 100, 2: 50])
    let b = NetworkSample(machTime: 6 * second, nanos: 6 * second, bytes: [1: 600, 2: 10, 3: 70, 4: 25])
    let r = Comparison.networkRates(from: a, to: b, processes: [4: .init(pid: 4, started: 2 * second)])
    #expect(r == [1: 100, 2: 0, 3: 0, 4: 5]) // steady, restarted, first seen but old, newly launched
}

// MARK: Culprit rules

private func reading(_ name: String, cpu: Double = 0, memory: Double = 0, gpu: Double = 0, energy: Double = 0, battery: Bool = false, pressure: MemoryPressure = .normal) -> Snapshot {
    var u = Usage(); u.cpu = cpu; u.energy = energy; u.memory = memory; u.gpu = gpu
    return Snapshot(seconds: 5, total: u, memoryCapacity: 100, pressure: pressure, swapUsed: 0,
                    apps: [AppUsage(app: AppIdentity(id: name, name: name), usage: u, processes: [])], hiddenProcessCount: 0, unavailable: [], onBattery: battery)
}
/// Feeds one reading every 5 seconds and returns the times at which it interrupted.
private func interruptions(_ e: inout CulpritEngine, _ s: Snapshot, from: Double, to: Double, frontmost: String? = nil) -> [Double] {
    stride(from: from, through: to, by: 5).filter { e.update(s, at: $0, frontmost: frontmost) != nil }
}
private var strict: CulpritEngine { var l = CulpritEngine.Limits(); l.cpu = 0.15; return CulpritEngine(limits: l) }

@Test func heavyCPUInterruptsOnceAfterThirtySeconds() {
    var e = strict
    #expect(interruptions(&e, reading("a", cpu: 0.3), from: 0, to: 600) == [30])
    #expect(e.current?.duration == 600 && e.isSustained)
}
@Test func aShortSpikeStaysQuiet() {
    var e = strict
    #expect(interruptions(&e, reading("a", cpu: 0.9), from: 0, to: 25).isEmpty)
    #expect(interruptions(&e, reading("a", cpu: 0.01), from: 30, to: 90).isEmpty && e.current == nil)
}
@Test func aSmallDipDoesNotRestartTheClock() {
    var e = strict
    _ = interruptions(&e, reading("a", cpu: 0.16), from: 0, to: 20)
    #expect(interruptions(&e, reading("a", cpu: 0.13), from: 25, to: 40) == [30])
}
@Test func muchWorseInterruptsAgain() {
    var e = strict
    _ = interruptions(&e, reading("a", cpu: 0.2), from: 0, to: 60)
    #expect(interruptions(&e, reading("a", cpu: 0.5), from: 65, to: 100) == [65])
}
@Test func sleepingTheMacRestartsTheClock() {
    var e = strict
    _ = interruptions(&e, reading("a", cpu: 0.3), from: 0, to: 20)
    #expect(interruptions(&e, reading("a", cpu: 0.3), from: 5000, to: 5040) == [5030])
}
@Test func criticalMemoryInterruptsAtOnceAndWarningWaits() {
    var e = strict, f = strict
    #expect(interruptions(&e, reading("a", memory: 9, pressure: .critical), from: 0, to: 20) == [0])
    #expect(interruptions(&f, reading("a", memory: 9, pressure: .warning), from: 0, to: 90) == [60])
}
@Test func gpuWorkInFrontIsExpected() {
    var e = strict, f = strict
    #expect(interruptions(&e, reading("a", gpu: 0.95), from: 0, to: 120, frontmost: "a").isEmpty)
    #expect(interruptions(&f, reading("a", gpu: 0.95), from: 0, to: 120) == [60])
}

@Test func batteryDrainWaitsFiveMinutesAndNeedsABattery() {
    var e = strict, f = strict
    #expect(interruptions(&e, reading("a", energy: 6, battery: true), from: 0, to: 400) == [300])
    #expect(interruptions(&f, reading("a", energy: 6), from: 0, to: 400).isEmpty)
}
@Test func ignoredAppsNeverInterrupt() {
    var e = strict
    e.ignored = ["a"]
    #expect(interruptions(&e, reading("a", cpu: 0.9, memory: 9, pressure: .critical), from: 0, to: 120).isEmpty && e.current == nil)
}

// MARK: Introductions

private let chrome = AppIdentity(id: "com.google.Chrome", name: "Google Chrome"), slack = AppIdentity(id: "com.tinyspeck.slackmacgap", name: "Slack")
private let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/F/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"

@Test(arguments: [
    (["x", "--type=renderer"], "Tab helper"), (["x", "--type=renderer", "--extension-process"], "Extension helper"), (["x", "--type=gpu-process"], "GPU helper"),
    (["x", "--type=utility", "--utility-sub-type=network.mojom.NetworkService"], "Network helper"), (["x", "--type=utility"], "Background helper"),
])
func chromeHelpersSayWhatTheyAreFor(arguments: [String], title: String) {
    #expect(Guide.introduce(LaunchDetails(path: chromeHelper, arguments: arguments), app: chrome, isMain: false).title == title)
}
@Test func anElectronWindowIsNotATab() {
    let i = Guide.introduce(LaunchDetails(path: "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", arguments: ["x", "--type=renderer"]), app: slack, isMain: false)
    #expect(i.title == "Window helper" && i.says.contains("Slack"))
}
@Test func namesTheScriptButNeverTheRestOfTheCommand() {
    #expect(Guide.script(["node", "/Users/me/my-app/node_modules/vite/bin/vite.js", "--token", "s3cret"]) == "vite")
    #expect(Guide.script(["node", "--require", "/x/hook.js", "server.js"]) == "server.js")
    #expect(Guide.script(["node", "/p/node_modules/.bin/tsx"]) == "tsx" && Guide.script(["node", "/p/node_modules/@scope/tool/cli.js"]) == "tool")
    #expect(Guide.script(["python3", "-m", "http.server"]) == "http.server" && Guide.script(["python3", "-c", "password='x'"]) == nil)
    #expect(Guide.script(["node", "https://me:pw@host/x?y=1"]) == nil)
    let i = Guide.introduce(LaunchDetails(path: "/opt/homebrew/bin/python3.12", arguments: ["python3.12", "train.py"], folder: "/Users/me/models"), app: slack, isMain: false)
    #expect(i.says == "I'm running train.py in the models folder.")
}
@Test func aShellRunningAScriptIsNotATerminalSession() {
    func says(_ a: [String]) -> String { Guide.introduce(LaunchDetails(path: "/bin/zsh", arguments: a, folder: "/Users/me/app"), app: slack, isMain: false).says }
    #expect(says(["-zsh"]).contains("terminal session") && says(["zsh", "build.sh"]) == "I'm running build.sh in the app folder.")
    #expect(says(["/bin/zsh", "-c", "curl -H secret"]) == "I'm running a set of commands in the app folder.")
}
@Test func admitsWhatItDoesNotKnow() {
    let d = LaunchDetails(path: "/Users/me/Downloads/qx-sync", parentPath: "/bin/zsh")
    #expect(!Guide.introduce(d, app: slack, isMain: false).isRecognised)
    #expect(Guide.facts(d, developer: nil, home: "/Users/me") == "Started by zsh, from the Downloads folder. No verified developer.")
    #expect(Guide.facts(LaunchDetails(path: "/x/y", parentPath: "/sbin/launchd"), developer: "Figma, Inc.") == "Runs from the x folder. Signed by Figma, Inc.")
    #expect(Guide.facts(LaunchDetails(path: "/Applications/R.app/Contents/MacOS/r"), developer: "R") == "Runs inside R.app. Signed by R.")
}
@Test func knowsSimulatedDevices() {
    let sim = AppIdentity(id: "Simulator", name: "Simulator")
    #expect(Guide.introduce(LaunchDetails(path: "/x/CoreSimulator/Devices/1/data/Containers/Bundle/Application/2/My.app/My"), app: sim, isMain: false).says.contains("an app running"))
    #expect(Guide.introduce(LaunchDetails(path: "/x/RuntimeRoot/usr/libexec/backboardd"), app: sim, isMain: false).isRecognised)
}
@Test func protectedProcessesOfferNoStop() {
    #expect(Guide.introduce(LaunchDetails(path: "/usr/libexec/x"), app: .macOS, isMain: false).ifStopped == nil)
    #expect(Guide.introduce(LaunchDetails(path: "/x/Loadlings"), app: AppIdentity(id: Guide.ownID, name: "Loadlings"), isMain: true).ifStopped == nil)
}
@Test func readsLaunchArgumentsAndStopsBeforeTheEnvironment() {
    let b: [UInt8] = [2, 0, 0, 0] + Array("/bin/node\0\0\0node\0app.js\0SECRET=1\0".utf8)
    #expect(LaunchDetails.parse(b) == ["node", "app.js"] && LaunchDetails.parse([1, 0]) == [])
}
@Test func shortensDeveloperNames() {
    #expect(LaunchDetails.developerName("Developer ID Application: Figma, Inc. (T8RA8NE3B7)") == "Figma, Inc.")
    #expect(LaunchDetails.developerName("Software Signing") == "Apple")
}

// MARK: Stopping

@Test func stopsOnlyTheSameProcess() throws {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["30"]
    try p.run()
    var u = rusage_info_v0()
    _ = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p.processIdentifier, RUSAGE_INFO_V0, $0) } }
    let key = ProcessKey(pid: p.processIdentifier, started: u.ri_proc_start_abstime)
    #expect(!ProcessControl.stop(ProcessKey(pid: key.pid, started: key.started + 1), force: true) && p.isRunning)
    #expect(ProcessControl.stop(key, force: false))
    p.waitUntilExit()
    #expect(!ProcessControl.isRunning(key) && !ProcessControl.stop(ProcessKey(pid: 1, started: 0), force: false))
}

@Test func aWaitingShellReallyStops() throws {
    var pid: pid_t = 0
    // A shell only ignores requests when it has a terminal, so give it one through `script`.
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/script"); p.arguments = ["-q", "/dev/null", "/bin/zsh", "-f", "-i"]
    p.standardInput = Pipe(); p.standardOutput = Pipe(); try p.run()
    defer { p.terminate() }
    for _ in 0..<40 where pid == 0 {
        usleep(50_000)
        var kids = [pid_t](repeating: 0, count: 8)
        if proc_listchildpids(p.processIdentifier, &kids, 32) > 0 { pid = kids[0] }
    }
    usleep(800_000)
    var u = rusage_info_v0()
    _ = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) } }
    let key = ProcessKey(pid: pid, started: u.ri_proc_start_abstime)
    #expect(ProcessControl.isRunning(key) && ProcessControl.stop(key, force: false))
    for _ in 0..<40 where ProcessControl.isRunning(key) { usleep(50_000) }
    #expect(!ProcessControl.isRunning(key))
}

// MARK: History

@Test func aMinuteIsAveragedByTime() {
    var h = History(), long = reading("a", cpu: 0.2)
    long.seconds = 30
    var short = reading("a", cpu: 0.8); short.seconds = 10
    h.add(long, at: 600, culprit: nil); h.add(short, at: 630, culprit: nil)
    let m = h.moment(minutesAgo: 0, at: 640)
    #expect(near(m?.total.cpu ?? 0, 0.35) && near(m?.apps.values.first?.cpu ?? 0, 0.35) && m?.peak.cpu == 0.8)
}
@Test func forgetsAfterAnHourAndAdmitsGaps() {
    var h = History()
    h.add(reading("a", cpu: 0.9), at: 0, culprit: nil); h.add(reading("a", cpu: 0.1), at: 600, culprit: nil)
    #expect(h.moment(minutesAgo: 10, at: 600) != nil && h.moment(minutesAgo: 5, at: 600) == nil)
    h.add(reading("a", cpu: 0.1), at: 4000, culprit: nil)
    #expect(h.moment(minutesAgo: 66, at: 4000) == nil && h.peak(.cpu) == 0.1)
}

// MARK: Keep awake

@Test func namesWhoIsKeepingTheMacAwake() {
    func a(_ type: String, _ name: String = "x", for pid: Int? = nil, level: Int = 255) -> [String: Any] {
        var d: [String: Any] = ["AssertType": type, "Process Name": name, "AssertLevel": level]
        if let pid { d["AssertionOnBehalfOfPID"] = pid }
        return d
    }
    let r = AwakeReader.holders([
        1: [a("PreventUserIdleSystemSleep", "powerd")], 2: [a("UserIsActive", "WindowServer")], 3: [a("PreventUserIdleSystemSleep", "coreaudiod", for: 30)],
        4: [a("PreventUserIdleSystemSleep"), a("PreventUserIdleDisplaySleep")], 5: [a("PreventUserIdleSystemSleep", level: 0)],
    ])
    #expect(r == [30: false, 4: true])
}
@MainActor @Test func keepAwakeWords() {
    #expect(AppModel.awakeSentence(["Chrome"]) == "Chrome is keeping your Mac awake.")
    #expect(AppModel.awakeSentence(["A", "B"]) == "A and B are keeping your Mac awake." && AppModel.awakeSentence(["A", "B", "C", "D"]).contains("A, B and 2 more"))
    #expect(KeepAwake.isLow(20) && !KeepAwake.isLow(21) && !KeepAwake.isLow(nil))
    #expect(AppModel.possessive("Loadlings") == "Loadlings'" && AppModel.possessive("Google Chrome") == "Google Chrome's")
}

// MARK: Panel

@MainActor @Test func columnsHoldTheirPlaces() {
    #expect(AppModel.settle(["a", "b", "c"], ["c", "b", "a"], limit: 3, urgent: 2) == ["a", "b", "c"])
    #expect(AppModel.settle(["a", "b", "c"], ["d", "c", "b", "a"], limit: 3, urgent: 1) == ["d", "b", "c"])
}
@Test func tellsFullScreenFromAZoomedWindow() {
    let s = CGRect(x: 0, y: 0, width: 1470, height: 956), window = (layer: 0, frame: CGRect(x: 0, y: 33, width: 1470, height: 923))
    #expect(!FullScreen.isOn(s, [(24, CGRect(x: 0, y: 0, width: 1470, height: 33)), window]))
    #expect(FullScreen.isOn(s, [window]) && !FullScreen.isOn(s, [(0, CGRect(x: 0, y: 33, width: 900, height: 700))]))
}
@MainActor @Test func settingsAreRemembered() {
    let d = UserDefaults(suiteName: "app.loadlings.unit-test")!
    d.removePersistentDomain(forName: "app.loadlings.unit-test")
    let a = Settings(store: d)
    #expect(a.shortcut == .standard && !a.glowOnly && a.ignored.isEmpty)
    a.ignored["x"] = "X"; a.glowOnly = true; a.screen = .builtIn; a.shortcut = Shortcut(key: 1, modifiers: 2, label: "⌘S")
    let b = Settings(store: d)
    #expect(b.ignored == ["x": "X"] && b.glowOnly && b.screen == .builtIn && b.shortcut == a.shortcut)
    d.removePersistentDomain(forName: "app.loadlings.unit-test")
}

// MARK: Notch position

@Test func findsTheHardwareNotch() {
    let l = NotchLayout(screen: CGRect(x: 0, y: 0, width: 1470, height: 956), topInset: 32,
                        left: CGRect(x: 0, y: 924, width: 646, height: 32), right: CGRect(x: 825, y: 924, width: 645, height: 32))
    #expect(!l.isVirtual && l.notch == CGRect(x: 646, y: 924, width: 179, height: 32))
    #expect(l.frame(.open).maxY == 956 && l.frame(.open).midX == l.notch.midX)
}
@Test func drawsAPillOnASecondScreenToTheLeft() {
    let l = NotchLayout(screen: CGRect(x: -1920, y: 100, width: 1920, height: 1080), topInset: 0, left: nil, right: nil)
    #expect(l.isVirtual && l.notch.midX == -960)
    for s in [NotchState.asleep, .surfacing, .peek, .open] { #expect(l.screen.contains(l.frame(s))) }
}
