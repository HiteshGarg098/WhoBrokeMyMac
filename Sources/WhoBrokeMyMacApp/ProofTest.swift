#if TESTING
import Foundation
import WhoBrokeMyMacCore

/// Two promises that unit tests alone can't settle: that a real leak is noticed, and that Keep awake lets go at 20% by itself.
/// The leaking app is real and measured by the real reader. Only the clock is sped up, unless `fast` is off.
@MainActor
enum ProofTest {
    static let leaker = "app.whobrokemymac.test.LeakTest"

    /// Finds the job in the app's own list and picks it, as a click on its Keep awake button does. `listed` is false for one picked on its own page instead.
    static func hold(_ pid: Int32, listed: Bool) async {
        func say(_ s: String) { print(s); fflush(stdout) }
        let suite = "app.whobrokemymac.hold-job-\(getpid())"
        let m = AppModel(layout: .noScreen, settings: Settings(store: UserDefaults(suiteName: suite)!)), start = Date()
        m.start()
        while !m.awake.isOn {
            if Date().timeIntervalSince(start) > 30 { say("NOTFOUND"); exit(2) }
            try? await Task.sleep(for: .milliseconds(200))
            guard let s = m.snapshot else { continue }
            let jobs = RunningJob.find(in: s)
            if listed { if let j = jobs.first(where: { $0.key.pid == pid }) { say("LISTED \(j.title), \(j.detail)"); m.keepAwake(for: j) } }
            else if let key = ProcessControl.key(pid) { say(jobs.contains { $0.key.pid == pid } ? "LISTED" : "UNLISTED"); m.awake.start(until: .init(key: key, name: "it"), screen: false) }
        }
        say("HOLDING")
        while m.awake.isOn { try? await Task.sleep(for: .milliseconds(50)) }
        say("RELEASED \(m.awake.receipt?.sentence ?? "")")
        // Stay open, so letting go is proved by the request ending and not by the app ending.
        try? await Task.sleep(for: .seconds(6))
        exit(0)
    }

    static func run(fast: Bool) async -> Int {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); fflush(stdout); if !ok { failed += 1 } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let suite = "app.whobrokemymac.proof-test"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let m = AppModel(layout: .noScreen, settings: Settings(store: UserDefaults(suiteName: suite)!)), start = Date(), real = m.clock, zero = real()
        if fast { m.clock = { zero + (real() - zero) * 30 } }
        var notices: [AppModel.Notice] = []
        m.onSurface = { [weak m] in if let n = m?.notice { notices.append(n) } }
        m.start()
        // Open, it reads every second, which a sped-up minute of 2 seconds needs.
        if fast { m.enter(.open) }

        let battery = Task { @MainActor in
            let k = KeepAwake()
            var level: Int? = 80
            k.readBattery = { level }
            @MainActor func held() -> Bool { AwakeReader.lists(getpid(), named: KeepAwake.label) }
            print("battery now, as the app reads it:", KeepAwake.battery.map { "\($0)%, unplugged" } ?? "plugged in")
            k.start(hours: nil, screen: false); check("at 80% macOS lists the request", k.isOn && held())
            level = 21; await wait(27); check("at 21% it is still held", k.isOn && held())
            level = 20
            let began = Date()
            while k.isOn, Date().timeIntervalSince(began) < 30 { await wait(0.2) }
            check("at 20% it lets go by itself (\(Int(Date().timeIntervalSince(began))) s)", !k.isOn && !held())
            print("receipt:", k.receipt?.sentence ?? "none")
            check("the receipt says why", k.receipt?.why == "Your battery reached 20%.")
            k.start(hours: 1, screen: false); check("it won't start at 20%", !k.isOn && !held() && k.note != nil)
            level = nil; k.start(hours: 1, screen: false); check("plugged in, it starts", k.isOn && held()); k.stop()
        }

        var seen = false, last = -1
        while m.growing?.app.id != leaker, Date().timeIntervalSince(start) < (fast ? 100 : 2700) {
            await wait(0.5)
            guard let s = m.snapshot else { continue }
            if s.pressure == .critical { check("memory turned critical, so the test stopped", false); break }
            let a = s.apps.first { $0.app.id == leaker }, minute = Int((m.now - zero) / 60)
            seen = seen || a != nil
            if minute / 5 != last { last = minute / 5; print("minute \(minute): \(a.map { formatBytes($0.usage.memory) } ?? "not running")"); fflush(stdout) }
        }
        check("the leaking app was read", seen)
        let minutes = Int((m.now - zero) / 60)
        check("the leak was noticed, after \(minutes) min", m.growing?.app.id == leaker)
        // Six blocks of 5 minutes, of which the oldest counts once it is more than half full. The first minute may be a part of one.
        check("not before 27 min of evidence", minutes >= 27)
        check("it claims no more time than it watched", (m.growing?.minutes ?? 99) <= minutes + 1)
        m.enter(.asleep)
        let asked = Date()
        while !notices.contains(where: { $0.app == leaker }), Date().timeIntervalSince(asked) < 15 { await wait(0.2) }
        let n = notices.first { $0.app == leaker }
        check("the notch says so", n != nil); print("says:", n.map { "\($0.title). \($0.detail)" } ?? "nothing")
        await battery.value
        print(failed == 0 ? "all passed" : "\(failed) failed"); fflush(stdout)
        return failed
    }
}
#endif
