import Foundation
import Testing
@testable import WhoBrokeMyMacApp
@testable import WhoBrokeMyMacCore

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
    ("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/SimulatorTrampoline.xpc/Contents/MacOS/SimulatorTrampoline", "Simulator helpers"),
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
    var e = strict, f = strict, off = strict
    #expect(interruptions(&off, reading("a", energy: 6, battery: true), from: 0, to: 400).isEmpty && off.current == nil, "energy blames nobody by default")
    e.limits.blamesEnergy = true; f.limits.blamesEnergy = true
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
/// Code typed into a command can hold a password, and so can what follows it.
@Test(arguments: [["node", "-pe", "hunter2"], ["node", "--eval=1", "hunter2"], ["node", "--print", "hunter2"], ["bun", "-e", "hunter2"], ["perl", "-pe", "hunter2"],
                  ["perl", "-0777", "-ne", "hunter2"], ["perl", "-W", "-E", "hunter2"], ["python3", "-uc", "hunter2"], ["python3", "-I", "-c", "hunter2"],
                  ["ruby", "-W0e", "hunter2"], ["ruby", "-W", "-e", "hunter2"], ["php", "-r", "hunter2", "hunter2"], ["node", "DB=postgres://u:p@h/hunter2"],
                  ["node", "https://h/hunter2"], ["my worker", "hunter2"]])
func neverNamesCodeOrSettings(arguments: [String]) {
    let kind = arguments[0] == "my worker" ? "node" : nil
    #expect(Guide.script(arguments, kind: kind) == nil)
}
@Test(arguments: [(["python3", "-I", "a.py", "x"], "a.py"), (["python3", "-u", "-W", "once", "a.py"], "a.py"), (["python3", "-Wonce", "a.py"], "a.py"), (["python3", "-um", "http.server"], "http.server"),
                  (["perl", "-MData::Dumper", "a.pl"], "a.pl"), (["perl", "-w", "a.pl"], "a.pl"), (["ruby", "-W:no-deprecated", "-I", "lib", "a.rb"], "a.rb"),
                  (["php", "-f", "a.php"], "a.php"), (["java", "-Xmx2g", "-Dserver.port=1", "-jar", "a.jar"], "a.jar"), (["node", "-r", "/x/hook.js", "--inspect", "a.js"], "a.js")])
func stillNamesTheScriptAfterOptions(arguments: [String], script: String) {
    #expect(Guide.script(arguments) == script)
}
/// Renaming itself makes a program write over its arguments, and macOS then hands over its environment as if it were more of them.
@Test func aRenamedProgramNeverShowsItsEnvironment() {
    let b: [UInt8] = [2, 0, 0, 0] + Array("/bin/node\0\0\0\0\0\0\0node server\0DB=postgres://u:p@h/hunter2\0".utf8)
    let i = Guide.introduce(LaunchDetails(path: "/bin/node", arguments: LaunchDetails.parse(b), folder: "/Users/me/app"), app: slack, isMain: false)
    #expect(i.says == "I'm running a Node program in the app folder.")
}
@Test func aShellRunningAScriptIsNotATerminalSession() {
    func says(_ a: [String]) -> String { Guide.introduce(LaunchDetails(path: "/bin/zsh", arguments: a, folder: "/Users/me/app"), app: slack, isMain: false).says }
    #expect(says(["-zsh"]).contains("terminal session") && says(["zsh", "build.sh"]) == "I'm running build.sh in the app folder.")
    for a in [["/bin/zsh", "-c", "curl -H secret"], ["fish", "--command", "hunter2"], ["fish", "-C", "hunter2"], ["zsh", "TOKEN=x/hunter2"]] {
        #expect(says(a) == "I'm running a set of commands in the app folder.")
    }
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
    #expect(Guide.introduce(LaunchDetails(path: "/x/WhoBrokeMyMac"), app: AppIdentity(id: Guide.ownID, name: "WhoBrokeMyMac"), isMain: true).ifStopped == nil)
}
@Test func readsLaunchArgumentsAndStopsBeforeTheEnvironment() {
    let b: [UInt8] = [2, 0, 0, 0] + Array("/bin/node\0\0\0\0\0\0\0node\0app.js\0SECRET=1\0".utf8)
    #expect(LaunchDetails.parse(b) == ["node", "app.js"] && LaunchDetails.parse([1, 0]) == [])
}
@Test func shortensDeveloperNames() {
    #expect(LaunchDetails.developerName("Developer ID Application: Figma, Inc. (T8RA8NE3B7)") == "Figma, Inc.")
    #expect(LaunchDetails.developerName("Software Signing") == "Apple")
}
@Test func anAppStoreAppIsNotSignedByApple() {
    let who = LaunchDetails.developerName("Apple Mac OS Application Signing")
    #expect(Guide.facts(LaunchDetails(path: "/Applications/R.app/Contents/MacOS/r"), developer: who) == "Runs inside R.app. Signed by the Mac App Store.")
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

/// The started program only lingers until its parent asks about it, and this parent never does.
@Test func aFinishedProcessIsNotRunningEvenIfItsParentHasNotNoticed() async throws {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/perl"); p.arguments = ["-e", "$|=1; $p=fork; if(!$p){sleep 1; exit} print \"$p\\n\"; sleep 30"]
    p.standardOutput = out; try p.run(); defer { p.terminate() }
    let text = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
    let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))), key = try #require(ProcessControl.key(pid))
    #expect(ProcessControl.isRunning(key))
    try await Task.sleep(for: .seconds(2))
    // It is still on macOS's list, with the same identity.
    #expect(ProcessControl.key(pid) == key && !ProcessControl.isRunning(key) && !ProcessControl.stop(key, force: true))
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

// MARK: Phones, leftovers and Claude

@Test func findsThePhoneInItsLaunchArguments() {
    let id = "01234567-89AB-CDEF-0123-456789ABCDEF"
    #expect(Simulators.device(in: ["launchd_sim", "/Users/x/Library/Developer/CoreSimulator/Devices/\(id)/data/var/run/launchd_bootstrap.plist"]) == id)
    #expect(Simulators.device(in: ["launchd_sim", "/CoreSimulator/Devices/short"]) == nil && Simulators.device(in: []) == nil)
}
@Test func onlyAppsOnAPhoneCanBeStopped() {
    let phone = AppIdentity(id: "sim:X", name: "iPhone")
    #expect(phone.simulatedDevice == "X" && AppIdentity.macOS.simulatedDevice == nil)
    #expect(Guide.introduce(LaunchDetails(path: "/r/CoreSimulator/SpringBoard"), app: phone, isMain: false).ifStopped == nil)
    #expect(Guide.introduce(LaunchDetails(path: "/d/data/Containers/Bundle/Application/1/My.app/My"), app: phone, isMain: false).ifStopped != nil)
}
@Test func namesOnlyLeftoversThatStayBusy() {
    var w = LeftoverWatch()
    let busy = ProcessKey(pid: 5, started: 1), idle = ProcessKey(pid: 6, started: 1), job = ProcessKey(pid: 7, started: 1)
    var asked: [Int32] = []
    func step(_ t: Double, _ c: [ProcessKey: Double]) { w.update(c, at: t) { asked.append($0); return $0 == 7 } }
    step(0, [busy: 1, idle: 0.01, job: 1]); step(59, [busy: 1, idle: 0.01, job: 1])
    #expect(w.found.isEmpty && asked.isEmpty)
    step(60, [busy: 1, idle: 0.01, job: 1]); step(65, [busy: 1, idle: 0.01, job: 1])
    #expect(w.found == [busy] && asked.sorted() == [5, 7])
    step(70, [busy: 0.1]); #expect(w.found == [busy])
    step(75, [:]); #expect(w.found.isEmpty)
    step(80, [idle: 1]); step(100, [idle: 0]); step(141, [idle: 1]); #expect(w.found.isEmpty)
}
@Test func aLeftoverSpeaksForItself() {
    let key = ProcessKey(pid: 5, started: 9), app = LeftoverWatch.identity(key, path: "/bin/zsh")
    let i = Guide.introduce(LaunchDetails(path: "/bin/zsh", arguments: ["zsh", "-c", "x"], key: key), app: app, isMain: false)
    #expect(app.name == "Leftover zsh" && app.isLeftover && i.says.contains("may be a leftover") && i.ifStopped != nil)
}
@Test func aBusyLeftoverSurfacesAfterFiveMinutes() {
    let app = LeftoverWatch.identity(ProcessKey(pid: 5, started: 9), path: "/bin/zsh")
    var used = Usage(); let share = 1.0 / Double(ProcessInfo.processInfo.processorCount)
    used.cpu = share
    let s = Snapshot(seconds: 5, total: used, memoryCapacity: 1, pressure: .normal, swapUsed: 0,
                     apps: [AppUsage(app: app, usage: used, processes: [])], hiddenProcessCount: 0, unavailable: [])
    var e = CulpritEngine()
    for t in stride(from: 0.0, to: 300, by: 5) { #expect(e.update(s, at: t) == nil) }
    #expect(e.update(s, at: 300)?.app == app)
}
@Test func lowMemoryAlertsOnceWhenTheBiggestAppChanges() {
    func s(_ a: Double, _ b: Double) -> Snapshot {
        func app(_ n: String, _ m: Double) -> AppUsage { var u = Usage(); u.memory = m; return AppUsage(app: AppIdentity(id: n, name: n), usage: u, processes: []) }
        return Snapshot(seconds: 5, total: Usage(), memoryCapacity: 1, pressure: .warning, swapUsed: 0, apps: [app("A", a), app("B", b)], hiddenProcessCount: 0, unavailable: [])
    }
    var e = CulpritEngine(), alerts = 0
    for t in stride(from: 0.0, through: 300, by: 5) where e.update(Int(t / 5) % 2 == 0 ? s(100, 90) : s(90, 100), at: t) != nil { alerts += 1 }
    #expect(alerts == 1)
}
@Test func lowMemoryIsMentionedOncePerProblem() {
    var e = CulpritEngine()
    #expect(interruptions(&e, reading("a", memory: 9, pressure: .warning), from: 0, to: 7200) == [60])
    // A short dip isn't a recovery.
    #expect(interruptions(&e, reading("a", memory: 9), from: 7205, to: 7500).isEmpty)
    #expect(interruptions(&e, reading("a", memory: 9, pressure: .warning), from: 7505, to: 9000).isEmpty)
    #expect(interruptions(&e, reading("a", memory: 9, pressure: .critical), from: 9005, to: 9100) == [9005])
    #expect(interruptions(&e, reading("a", memory: 9), from: 9105, to: 9800).isEmpty)
    #expect(interruptions(&e, reading("a", memory: 9, pressure: .warning), from: 9805, to: 9900) == [9865])
}
/// One reading a minute, oldest first, in GB. A nil is a gap.
private func hour(_ gb: [Double?], name: String = "a") -> History {
    var h = History()
    for (i, v) in gb.enumerated() { if let v { h.add(reading(name, memory: v * 1_073_741_824), at: Double(i) * 60, culprit: nil) } }
    return h
}
@Test func steadyGrowthIsMentionedOnce() {
    let climb = (0..<61).map { Optional(2 + Double($0) / 20) }
    var w = GrowthWatch()
    let g = w.update(hour(climb), at: 3600)
    #expect(g?.app.id == "a" && g?.minutes == 60 && abs((g?.to ?? 0) / 1_073_741_824 - 4.95) < 0.01)
    #expect(w.update(hour(climb), at: 3600) == nil && w.current != nil)
    // Restarted, then growing again.
    #expect(w.update(hour(climb.dropLast(30) + Array(repeating: 0.5, count: 30)), at: 3600) == nil && w.current == nil)
    #expect(w.update(hour(climb), at: 3600) != nil)
    var ignoring = GrowthWatch(); #expect(ignoring.update(hour(climb), at: 3600, ignored: ["a"]) == nil && ignoring.current == nil)
    var system = GrowthWatch(); #expect(system.update(hour(climb, name: "macOS"), at: 3600) == nil)
}
@Test func otherMemoryChangesAreNotGrowth() {
    func minutes(_ level: (Int) -> Double?) -> [Double?] { (0..<61).map(level) }
    func found(_ gb: [Double?]) -> Growth? { var w = GrowthWatch(); return w.update(hour(gb), at: 3600) }
    #expect(found(minutes { $0 < 40 ? 1 : 5 }) == nil, "one jump")
    #expect(found(minutes { 1 + min(3, Double($0) / 10) }) == nil, "it has levelled off")
    #expect(found(minutes { 3 + 1.5 * sin(Double($0) / 4) }) == nil, "up and down")
    #expect(found(minutes { 1 + Double($0) / 100 }) == nil, "too little")
    #expect(found(minutes { $0 < 41 ? nil : 1 + Double($0 - 41) / 4 }) == nil, "only 20 minutes")
    #expect(found(minutes { (38...50).contains($0) ? nil : 1 + Double($0) / 10 }) == nil, "a gap")
    #expect(found(minutes { $0 < 28 ? 2 : 2 + Double($0 - 28) / 10 })?.minutes ?? 0 >= 30, "flat, then climbing")
}
@Test func phonesTakeTheBlameTogether() {
    func s(_ list: [(String, Double)]) -> Snapshot {
        Snapshot(seconds: 5, total: Usage(), memoryCapacity: 100, pressure: .critical, swapUsed: 0, apps: list.map { n, m in
            var u = Usage(); u.memory = m; return AppUsage(app: AppIdentity(id: n, name: n), usage: u, processes: [])
        }, hiddenProcessCount: 0, unavailable: [])
    }
    var a = CulpritEngine(), b = CulpritEngine(), c = CulpritEngine()
    let both = a.update(s([("Chrome", 38), ("sim:A", 25), ("sim:B", 28)]), at: 0)
    #expect(both?.app.name == CulpritEngine.phones && both?.app.id == "sim:B" && both?.value == 53)
    #expect(b.update(s([("Chrome", 60), ("sim:A", 25), ("sim:B", 28)]), at: 0)?.app.name == "Chrome")
    #expect(c.update(s([("Chrome", 20), ("sim:A", 25)]), at: 0)?.app.name == "sim:A")
}
@Test func readsAClaudeSessionsStatus() {
    let key = ProcessKey(pid: 12, started: 3)
    func read(_ s: String) -> ClaudeSession? { ClaudeReader.parse(Data(s.utf8), key: key) }
    #expect(read(#"{"pid":12,"status":"busy","cwd":"/a/My App","more":[1]}"#) == ClaudeSession(key: key, folder: "My App", status: .working))
    #expect(read(#"{"pid":12,"status":"waiting","cwd":"/"}"#)?.status == .waiting)
    #expect(read(#"{"pid":13,"status":"busy","cwd":"/a"}"#) == nil && read(#"{"pid":12,"status":"new","cwd":"/a"}"#) == nil && read("{") == nil)
}
@MainActor @Test func mentionsClaudeOnlyAfterRealWork() {
    let key = ProcessKey(pid: 12, started: 3)
    func s(_ x: ClaudeSession.Status) -> [ClaudeSession] { [ClaudeSession(key: key, folder: "App", status: x)] }
    var w = ClaudeWatch()
    let early = w.update(s(.idle), at: 0) + w.update(s(.working), at: 1) + w.update(s(.idle), at: 30)
    #expect(early.isEmpty)
    let later = w.update(s(.working), at: 40) + w.update(s(.waiting), at: 100) + w.update(s(.waiting), at: 105)
    #expect(later.map(\.status) == [.waiting])
    #expect(AppModel.notice(s(.waiting)[0]).title == "Claude needs you" && AppModel.notice(s(.idle)[0]).detail.contains("App"))
}

// MARK: Keep awake

/// Claude runs a shell, which runs a compiler. When both end together, macOS hands their whole running time to Claude at once.
@Test func timeAlreadyCountedForNestedJobsIsNotCountedAgain() {
    let who: (ProcessCounters) -> (app: AppIdentity, path: String) = { _ in (AppIdentity(id: "claude", name: "Claude Code"), "/x/claude") }
    let cores = UInt64(ProcessInfo.processInfo.processorCount), work = 60 * second
    let s = Comparison.snapshot(
        from: sample(at: second, [.init(pid: 1), .init(pid: 2, parent: 1), .init(pid: 3, parent: 2, cpuNanos: work)]),
        to: sample(at: 2 * second, [.init(pid: 1, finishedChildrenNanos: work + second)], busy: 1, ticks: 1), identify: who)
    #expect(abs(s.apps.first { $0.app.id == "claude" }!.usage.cpu - 1 / Double(cores)) < 0.001)
}

/// Time from programs that were never seen can also arrive in one lump. No app can use more than the whole Mac.
@Test func finishedJobsNeverPushCPUPastTheWholeMac() {
    let who: (ProcessCounters) -> (app: AppIdentity, path: String) = { ($0.pid == 1 ? AppIdentity(id: "a", name: "A") : AppIdentity(id: "b", name: "B"), "/x") }
    let cores = UInt64(ProcessInfo.processInfo.processorCount)
    let s = Comparison.snapshot(
        from: sample(at: second, [.init(pid: 1), .init(pid: 2)]),
        to: sample(at: 2 * second, [.init(pid: 1, finishedChildrenNanos: 900 * second), .init(pid: 2, cpuNanos: cores * second / 4)], busy: 1, ticks: 1), identify: who)
    let cpu = Dictionary(uniqueKeysWithValues: s.apps.map { ($0.app.id, $0.usage.cpu) })
    #expect(abs(cpu["b"]! - 0.25) < 0.001 && abs(cpu["a"]! - 0.75) < 0.001)
}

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
@Test func knowsWhichJobsEnd() {
    #expect(Guide.mayBeJob("/usr/bin/xcodebuild") && Guide.mayBeJob("/bin/sleep") && !Guide.mayBeJob("/bin/zsh") && !Guide.mayBeJob("/x/claude"))
    #expect(Guide.runsOneJob(["npm run build"]) && Guide.runsOneJob(["node", "/x/next", "build"]))
    #expect(!Guide.runsOneJob(["npm run dev"]) && !Guide.runsOneJob(["node", "server.js"]) && !Guide.runsOneJob(["node", "vite", "build", "--watch"]) && !Guide.runsOneJob([]))
}
@Test func gitHelpersAreNotJobs() {
    func isJob(_ a: String...) -> Bool { Guide.introduce(LaunchDetails(path: "/usr/bin/git", arguments: ["git"] + a), app: AppIdentity(id: "h", name: "herdr"), isMain: false).isJob }
    #expect(isJob("clone", "x") && isJob("-C", "/a", "fetch") && !isJob("fsmonitor--daemon", "run") && !isJob("cat-file", "--batch"))
}
@Test func waitsForTheOutermostJob() {
    let parents: [Int32: Int32] = [30: 20, 20: 10, 10: 1]
    #expect(RunningJob.hasAncestor(30, in: [10, 30]) { parents[$0] ?? 0 } && !RunningJob.hasAncestor(10, in: [10, 30]) { parents[$0] ?? 0 })
    let j = RunningJob(key: ProcessKey(pid: 1, started: 1), title: "sleep", app: AppIdentity(id: "h", name: "herdr"), folder: "the Pulse folder", seconds: 200)
    #expect(j.detail == "herdr, the Pulse folder, 3 min" && RunningJob.length(3900) == "1 h 5 min")
}
@MainActor @Test func theReceiptAdmitsSleep() {
    let r = KeepAwake.Receipt(from: .now, to: .now + 600, slept: 0.1, why: "sleep finished.")
    #expect(r.sentence.contains("didn't sleep. sleep finished."))
    #expect(KeepAwake.Receipt(from: .now, to: .now + 600, slept: 180, why: "").sentence.contains("slept for 3 min of that."))
}
@MainActor @Test func keepAwakeWords() {
    #expect(AppModel.awakeSentence(["Chrome"]) == "Chrome is keeping your Mac awake.")
    #expect(AppModel.awakeSentence(["A", "B"]) == "A and B are keeping your Mac awake." && AppModel.awakeSentence(["A", "B", "C", "D"]).contains("A, B and 2 more"))
    #expect(KeepAwake.isLow(20) && !KeepAwake.isLow(21) && !KeepAwake.isLow(nil))
    #expect(AppModel.possessive("Stats") == "Stats'" && AppModel.possessive("Google Chrome") == "Google Chrome's")
}

// MARK: Panel

@MainActor @Test func columnsHoldTheirPlaces() {
    #expect(AppModel.settle(["a", "b", "c"], ["c", "b", "a"], limit: 3, urgent: 2) == ["a", "b", "c"])
    #expect(AppModel.settle(["a", "b", "c"], ["d", "c", "b", "a"], limit: 3, urgent: 1) == ["d", "b", "c"])
}
@Test func tellsFullScreenFromAZoomedWindow() {
    let s = CGRect(x: 0, y: 0, width: 1470, height: 956), window = (layer: 0, frame: CGRect(x: 0, y: 33, width: 1470, height: 923))
    #expect(!FullScreen.isOn(s, [(24, CGRect(x: 0, y: 0, width: 1470, height: 33)), window, (-2147483603, s)]))
    #expect(FullScreen.isOn(s, [window]) && !FullScreen.isOn(s, [(0, CGRect(x: 0, y: 33, width: 900, height: 700))]))
}
@MainActor @Test func settingsAreRemembered() {
    let d = UserDefaults(suiteName: "app.whobrokemymac.unit-test")!
    d.removePersistentDomain(forName: "app.whobrokemymac.unit-test")
    let a = Settings(store: d)
    #expect(a.shortcut == .standard && !a.glowOnly && a.ignored.isEmpty)
    a.ignored["x"] = "X"; a.glowOnly = true; a.screen = .builtIn; a.shortcut = Shortcut(key: 1, modifiers: 2, label: "⌘S"); a.opener = .shortcut
    let b = Settings(store: d)
    #expect(b.ignored == ["x": "X"] && b.glowOnly && b.screen == .builtIn && b.shortcut == a.shortcut && b.opener == .shortcut)
    d.removePersistentDomain(forName: "app.whobrokemymac.unit-test")
}

@MainActor @Test func opensOnlyTheWayThePersonChose() async throws {
    let suite = "app.whobrokemymac.unit-test-opener", d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite); defer { d.removePersistentDomain(forName: suite) }
    let s = Settings(store: d)
    #expect(s.opener == .both && s.notchOpens && s.activeShortcut == .standard)
    // Keys nobody uses, so the real app can stay open.
    s.shortcut = Shortcut(key: 105, modifiers: 0x1A00, label: "test")
    let c = NotchController(forceVirtual: false, settings: s, hasNotch: true)
    c.panel.alphaValue = 0; c.panel.ignoresMouseEvents = true; c.model.pause(true); c.pointerForTests = true
    defer { c.go(.asleep); c.panel.orderOut(nil); _ = HotKey.register(nil) }
    /// Whether pointing at the notch makes it peek.
    func peeks() async throws -> Bool {
        c.hover(true)
        // Up to 3 s for a busy machine. A "no" waits well past the 0.15 s delay.
        for _ in 0..<(s.notchOpens ? 60 : 12) where c.model.state == .asleep { try await Task.sleep(for: .milliseconds(50)) }
        defer { c.go(.asleep); c.hover(false) }
        return c.model.state == .peek
    }
    #expect(HotKey.isOn && !s.shortcutIsTaken); #expect(try await peeks())
    s.opener = .notch
    #expect(!HotKey.isOn && !s.shortcutIsTaken && s.notchOpens); #expect(try await peeks())
    s.opener = .shortcut
    #expect(HotKey.isOn && !s.notchOpens); #expect(try await !peeks())
    c.click(); #expect(c.model.state == .asleep)
    // If another app holds the keys, the notch has to work or there would be no way in.
    s.shortcutIsTaken = true
    #expect(s.notchOpens); #expect(try await peeks())
    s.shortcutIsTaken = false; s.opener = .both
    #expect(HotKey.isOn && s.notchOpens)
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

// MARK: Fixes from the review of 27 December 2026

@Test func twoCopiesOfOneAppDoNotCrashTheAlerts() {
    #expect(AppIdentity(id: "a", name: "Beta") == AppIdentity(id: "a", name: "Beta copy"))
    var u = Usage(); u.cpu = 0.5
    let apps = ["Tool", "Tool copy"].map { AppUsage(app: AppIdentity(id: "x.tool", name: $0), usage: u, processes: []) }
    let s = Snapshot(seconds: 5, total: u, memoryCapacity: 100, pressure: .normal, swapUsed: 0, apps: apps, hiddenProcessCount: 0, unavailable: [], onBattery: false)
    var e = strict
    #expect(interruptions(&e, s, from: 0, to: 60).count == 1)
}

@Test func noticesWhenAProcessBecomesAnotherProgram() throws {
    // The shell waits, then turns into sleep under the same number.
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-c", "read -t 1.5 x; exec /bin/sleep 20"]
    p.standardInput = Pipe()
    try p.run()
    defer { p.terminate() }
    let pid = p.processIdentifier, grouper = AppGrouper()
    func now() throws -> ProcessCounters { try #require(ProcessReader().read().readable[pid]) }
    let first = try now()
    #expect(grouper.identify(first).path == "/bin/zsh")
    for _ in 0..<60 where AppGrouper.path(pid) != "/bin/sleep" { usleep(100_000) }
    grouper.keep([pid: first])
    #expect(grouper.identify(try now()).path == "/bin/sleep" && ProcessControl.path(ProcessKey(pid: pid, started: first.started)) == "/bin/sleep")
    #expect(!AppGrouper.hasChanged(from: "/a", to: "") && !AppGrouper.hasChanged(from: "/a", to: "/a"))
}

@Test func alertsWaitUntilTheMacIsUnlocked() {
    var s = Sight(isAsleep: true, isLocked: true)
    s.isAsleep = false
    #expect(s.isBlocked)
    s.isLocked = false
    #expect(!s.isBlocked)
}

@Test func oneBadReadDoesNotEndKeepAwakeForClaude() {
    var w = ClaudeWait(at: 0)
    let normal = [w.isOver(.working, at: 5), w.isOver(nil, at: 10), w.isOver(.working, at: 15), w.isOver(.waiting, at: 20)]
    #expect(normal == [false, false, false, true])
    var g = ClaudeWait(at: 0)
    let gone = [g.isOver(nil, at: 5), g.isOver(nil, at: 30), g.isOver(nil, at: 61)]
    #expect(gone == [false, false, true])
    // One miss straight after a long sleep.
    var s = ClaudeWait(at: 0)
    let slept = s.isOver(nil, at: 9000)
    #expect(!slept)
}

@Test func claudeSessionsStoppingTogetherAreAllMentioned() {
    func s(_ pid: Int32, _ x: ClaudeSession.Status) -> ClaudeSession { ClaudeSession(key: ProcessKey(pid: pid, started: 1), folder: "App\(pid)", status: x) }
    var w = ClaudeWatch()
    // Session 2 can't be read once, and still counts from the start.
    let before = w.update([s(1, .working), s(2, .working)], at: 0) + w.update([s(1, .working)], at: 50)
    let after = w.update([s(1, .idle), s(2, .waiting)], at: 70)
    #expect(before.isEmpty && after.map(\.key.pid) == [1, 2])
}

@Test func givesUpOnAToolThatHangs() {
    let start = Date()
    guard case .timedOut = Tool.attempt("/bin/sleep", ["30"], limit: 0.5) else { Issue.record("it should have run out of time"); return }
    #expect(Date().timeIntervalSince(start) < 5)
    #expect(Tool.run("/bin/echo", ["hi"], limit: 5) == Data("hi\n".utf8) && Tool.run("/usr/bin/false", [], limit: 5) == nil && Tool.run("/no/such/tool", [], limit: 5) == nil)
}

@Test(arguments: [
    ("make", ["make", "dev"], false), ("make", ["make", "all"], true), ("tsc", ["tsc", "--watch"], false), ("tsc", ["tsc", "-w"], false),
    ("tsc", ["tsc", "-p", "."], true), ("cargo", ["cargo", "run"], false), ("cargo", ["cargo", "build"], true), ("go", ["go", "run", "."], false),
    ("xcodebuild", ["xcodebuild", "-scheme", "server"], true),
])
func endlessBuildCommandsAreNotJobs(name: String, arguments: [String], ends: Bool) {
    let i = Guide.introduce(LaunchDetails(path: "/usr/bin/" + name, arguments: arguments), app: AppIdentity(id: "h", name: "Terminal"), isMain: false)
    #expect(i.isJob == ends)
}

@Test func anEmptyFirstArgumentNeverLetsTheEnvironmentIn() {
    let b: [UInt8] = [2, 0, 0, 0] + Array("/bin/sleep\0\0\0\0\0\0\030\0SECRET=1\0".utf8.map { $0 })
    #expect(!LaunchDetails.parse(b).contains { $0.contains("SECRET") })
}

@MainActor @Test func settingsMoveInOnce() {
    let old = "app.whobrokemymac.unit-test.old", new = "app.whobrokemymac.unit-test.new"
    let store = UserDefaults(suiteName: new)!
    defer { for n in [old, new] { UserDefaults.standard.removePersistentDomain(forName: n) } }
    UserDefaults.standard.setPersistentDomain(["glowOnly": true, "ignored": ["a": "A"], "other": 1], forName: old)
    Settings.moveIn(from: old, to: store)
    let s = Settings(store: store)
    #expect(s.glowOnly && s.ignored == ["a": "A"] && store.object(forKey: "other") == nil)
    s.glowOnly = false
    Settings.moveIn(from: old, to: store)
    #expect(!Settings(store: store).glowOnly)
}

// MARK: Coming back

@Test func findsTheTestsUsingAPhone() {
    let id = "813D6E80-9A84-46F0-B366-BEEA3CACF8A7"
    func find(_ a: String..., phones: [String] = ["iPhone 18 Pro"]) -> PhoneTest? { PhoneTest.match(["xcodebuild"] + a, device: id, name: "iPhone 18 Pro", phones: phones) }
    #expect(find("-project", "a/Stashly.xcodeproj", "-scheme", "S", "-destination", "id=\(id.lowercased())", "test-without-building")?.project == "Stashly")
    #expect(find("test", "-scheme", "App", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3")?.project == "App")
    #expect(find("-quiet", "test", "-destination", "id=\(id)") == PhoneTest(project: nil))
    // Another phone, a build, a scheme called test, and two phones with one name.
    #expect(find("test", "-destination", "id=1C6712A5-B319-42A0-B19E-EB7364F21C29") == nil && find("test", "-destination", "name=iPhone 18 Pro Max") == nil)
    #expect(find("build", "-destination", "id=\(id)") == nil && find("-scheme", "test", "-destination", "id=\(id)") == nil)
    #expect(find("test", "-destination", "name=iPhone 18 Pro", phones: ["iPhone 18 Pro", "iPhone 18 Pro"]) == nil)
}
@Test func onlyALaterLastingStartIsAReturn() {
    let now = mach_absolute_time(), second = UInt64(1e9 * Double(timebase.denom) / Double(timebase.numer))
    func new(_ ago: UInt64, since: UInt64) -> Bool { Program.isNew(ProcessKey(pid: 9, started: now - ago * second), since: now - since * second) }
    #expect(new(5, since: 9) && !new(9, since: 5) && !new(1, since: 9))
    #expect(Program(path: "/bin/x", arguments: ["x"], parent: 1).starter == nil)
}
private let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
@MainActor @Test func saysWhatIsTestingThePhone() {
    #expect(AppModel.sentence(PhoneTest(project: "Stashly"), on: "it") == "Xcode is running Stashly's tests on it.")
    #expect(AppModel.sentence(PhoneTest(project: nil), on: "me") == "Xcode is running tests on me.")
}

/// Turning an impossible number into a whole one would close the app.
@Test func theBarIsSafeBeforeThereIsAnythingToMeasure() {
    #expect(AppModel.fill(0, of: .leastNonzeroMagnitude) == 0 && AppModel.fill(3, of: .leastNonzeroMagnitude) == 1)
    #expect(AppModel.fill(0, of: 0) == 0 && AppModel.fill(5, of: 0) == 0 && AppModel.fill(.nan, of: 1) == 0)
    #expect(AppModel.fill(1, of: 4) == 0.25 && AppModel.fill(5, of: 4) == 1)
}
