import AppKit
import WhoBrokeMyMacCore

let usage = """
Shows what is using this Mac, overall and per app. 100% CPU means the whole Mac.

  whobrokemymac                  one reading, taken over 2 seconds
  whobrokemymac --watch          keep reading until you press Control-C
  whobrokemymac --app NAME       show the processes inside one app
  whobrokemymac --explain        with --app, say what each process is for
  whobrokemymac --seconds N      length of each reading
  whobrokemymac --json           machine-readable output
  whobrokemymac --check          test each source of readings, for example after a macOS update
  whobrokemymac --cost           measure what WhoBrokeMyMac itself uses, over 30 seconds
  whobrokemymac --network N      with --cost, seconds between network readings
"""
var args = Array(CommandLine.arguments.dropFirst())
func fail(_ message: String) -> Never { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(2) }
@MainActor func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
@MainActor func value(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n) else { return nil }
    guard i + 1 < args.count else { fail("\(n) needs a value.\n\n\(usage)") }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
if flag("--check") {
    let results = SourceCheck.run()
    for r in results { print((r.works ? "ok    " : "FAIL  ") + r.name + (r.note.isEmpty ? "" : ": " + r.note)) }
    exit(results.allSatisfy(\.works) ? 0 : 1)
}
if flag("--help") || flag("-h") { print(usage); exit(0) }
let watch = flag("--watch"), json = flag("--json"), cost = flag("--cost"), explain = flag("--explain"), only = value("--app")
var seconds = 2.0
if let s = value("--seconds") {
    guard let n = Double(s), n >= 0.2, n <= 3600 else { fail("--seconds must be between 0.2 and 3600.") }
    seconds = n
}
var networkEvery = 5.0
if let s = value("--network") {
    guard let n = Double(s), n >= 1, n <= 3600 else { fail("--network must be between 1 and 3600.") }
    networkEvery = n
}
if let extra = args.first { fail("Unknown option \(extra).\n\n\(usage)") }

func pad(_ s: String, _ n: Int, left: Bool = false) -> String {
    let t = s.count > n ? s.prefix(n - 1) + "…" : s[...], space = String(repeating: " ", count: n - t.count)
    return left ? space + t : t + space
}
func row(_ name: String, _ u: Usage, _ missing: [Resource]) -> String {
    pad(name, 26) + Resource.allCases.map { pad(missing.contains($0) ? "n/a" : $0.format(u[$0]), 12, left: true) }.joined()
}
let header = pad("", 26) + ["CPU", "Memory", "GPU", "Energy*", "Network", "Disk"].map { pad($0, 12, left: true) }.joined()

@MainActor func report(_ s: Snapshot) {
    if json {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        print(String(decoding: try! e.encode(s), as: UTF8.self)); return
    }
    if let only {
        guard let a = s.apps.first(where: { $0.app.name.localizedCaseInsensitiveCompare(only) == .orderedSame }) else {
            fail("No running app called \(only).")
        }
        if explain {
            for p in a.processes {
                let d = LaunchDetails.read(p.key, path: p.path), i = Guide.introduce(d, app: a.app, isMain: NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier == a.app.id)
                print("\(i.title) (\(p.pid)): \(i.says)" + (i.isRecognised ? "" : " " + Guide.facts(d, developer: LaunchDetails.developer(of: p.path))))
            }
            return
        }
        print(header); print(row(a.app.name, a.usage, s.unavailable))
        for p in a.processes.sorted(by: { ($0.usage.cpu, $0.usage.memory) > ($1.usage.cpu, $1.usage.memory) }).prefix(20) {
            print(row("  \(p.name) \(p.pid)", p.usage, s.unavailable))
        }
        return
    }
    print(header); print(row("Whole Mac", s.total, s.unavailable))
    // The apps that matter for any resource, heaviest CPU first.
    var keep = Set<AppIdentity>()
    for r in Resource.allCases { keep.formUnion(s.ranked(by: r).prefix(4).map(\.app)) }
    for a in s.apps.filter({ keep.contains($0.app) }).sorted(by: { $0.usage.cpu > $1.usage.cpu }) { print(row(a.app.name, a.usage, s.unavailable)) }
    if !s.awake.isEmpty { print("\nKeeping your Mac awake: " + s.awake.map(\.app.name).joined(separator: ", ")) }
    if !s.claude.isEmpty { print("\nClaude sessions: " + s.claude.map { "\($0.folder) \($0.status)" }.joined(separator: ", ")) }
    print("\nMemory \(formatBytes(s.total.memory)) of \(formatBytes(s.memoryCapacity)), pressure \(s.pressure), swap \(formatBytes(s.swapUsed)). "
        + "\(s.hiddenProcessCount) private processes are estimated under macOS.\n* Energy is an estimate and covers readable processes only.\n")
}

setbuf(stdout, nil)
let sampler = Sampler(networkInterval: cost ? networkEvery : min(seconds, 5))
if cost {
    // Runs at the real pace, because an idle Mac slows its cores and each reading then costs more.
    func cpu() -> Double {
        [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
            var u = rusage(); getrusage(who, &u)
            return sum + Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
    }
    _ = sampler.next(); Thread.sleep(forTimeInterval: 1); _ = sampler.next()
    let c = cpu(), t = Date()
    while Date().timeIntervalSince(t) < 30 { _ = sampler.next(); Thread.sleep(forTimeInterval: seconds) }
    print(String(format: "Reading every %g s, network every %g s: %.2f%% of one core over 30 s.",
                 seconds, networkEvery, (cpu() - c) / Date().timeIntervalSince(t) * 100))
    exit(0)
}
_ = sampler.next()
repeat {
    Thread.sleep(forTimeInterval: seconds)
    if let s = sampler.next() { report(s) }
} while watch
