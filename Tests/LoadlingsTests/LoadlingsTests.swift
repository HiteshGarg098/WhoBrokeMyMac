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

private func reading(_ name: String, cpu: Double = 0, memory: Double = 0, gpu: Double = 0, pressure: MemoryPressure = .normal) -> Snapshot {
    var u = Usage(); u.cpu = cpu; u.memory = memory; u.gpu = gpu
    return Snapshot(seconds: 5, total: u, memoryCapacity: 100, pressure: pressure, swapUsed: 0,
                    apps: [AppUsage(app: AppIdentity(id: name, name: name), usage: u, processes: [])], hiddenProcessCount: 0, unavailable: [])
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
