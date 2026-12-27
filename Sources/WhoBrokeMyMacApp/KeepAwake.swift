import Foundation
import WhoBrokeMyMacCore
import IOKit.ps
import IOKit.pwr_mgt
import Observation

/// Stops the Mac from sleeping on its own, for a while. macOS drops the request by itself if WhoBrokeMyMac quits.
@MainActor @Observable
final class KeepAwake {
    static let lowBattery = 20
    /// Something to wait for. A Claude session counts as finished when it stops working, though it stays open.
    struct Job: Equatable { var key: ProcessKey, name: String, isClaude = false }

    /// What happened last time, measured and not assumed.
    struct Receipt: Equatable {
        var from: Date, to: Date, slept: Double, why: String
        var sentence: String {
            func t(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
            let times = t(from) == t(to) ? "at \(t(from))" : "from \(t(from)) to \(t(to))"
            return "Last on \(times). Your Mac " + (slept < 1 ? "didn't sleep." : "slept for \(RunningJob.length(slept)) of that.") + " " + why
        }
    }
    static let label = "WhoBrokeMyMac: Keep awake"

    private(set) var isOn = false
    /// When it was turned on.
    private(set) var began: Date?
    /// macOS lists the request, checked again with each reading.
    private(set) var isConfirmed = false
    private(set) var receipt: Receipt?
    /// Nil while on means until it is turned off.
    private(set) var until: Date?
    /// What it is waiting for, if it ends with a job and not a time.
    private(set) var job: Job?
    /// Why it turned itself off.
    private(set) var note: String?
    /// Replaced in tests, which can't drain a real battery.
    @ObservationIgnored var readBattery: () -> Int? = { KeepAwake.battery }
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onFinish: (String) -> Void = { _ in }
    @ObservationIgnored private var exit: DispatchSourceProcess?
    @ObservationIgnored private var assertion = IOPMAssertionID(0)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var screen = false
    @ObservationIgnored private var asleepBefore = 0.0

    func start(hours: Double?, screen: Bool) {
        if Self.isLow(readBattery()) { stop(note: "Your battery is too low for this. Plug in first."); return }
        forget()
        hold(until: hours.map { Date(timeIntervalSinceNow: $0 * 3600) }, screen: screen)
    }

    func start(until job: Job, screen: Bool) {
        start(hours: nil, screen: screen)
        guard isOn else { return }
        self.job = job
        // macOS says when it ends, so nothing has to keep looking.
        let s = DispatchSource.makeProcessSource(identifier: job.key.pid, eventMask: .exit, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.finish() } }
        s.resume()
        exit = s
        check()
    }

    func finish() {
        guard let job else { return }
        stop(why: "\(job.name) \(job.isClaude ? "stopped working" : "finished").")
        onFinish(job.name)
    }

    private func forget() { exit?.cancel(); exit = nil; job = nil }

    /// `why` goes on the receipt. `note` is for when it couldn't start.
    func stop(why: String = "You turned it off.", note: String? = nil) {
        if let began, isOn { receipt = Receipt(from: began, to: .now, slept: SleepClock.asleep - asleepBefore, why: why) }
        began = nil; isConfirmed = false
        release()
        timer?.invalidate(); timer = nil
        forget()
        isOn = false; until = nil; self.note = note
        onChange()
    }

    /// Applies a changed screen setting to what is already running.
    func setScreen(_ on: Bool) { if isOn, on != screen { hold(until: until, screen: on) } }

    private func hold(until end: Date?, screen: Bool) {
        let old = assertion
        var new = IOPMAssertionID(0)
        let type = (screen ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep) as CFString
        // The time limit is macOS's own, so it holds even if WhoBrokeMyMac stops responding.
        let ok = IOPMAssertionCreateWithDescription(type, Self.label as CFString, nil, nil, nil, end.map { max(1, $0.timeIntervalSinceNow) } ?? 0,
                                                    kIOPMAssertionTimeoutActionRelease as CFString, &new) == kIOReturnSuccess
        guard ok else { stop(note: "macOS didn't allow it."); return }
        if old != 0 { IOPMAssertionRelease(old) }
        assertion = new; self.screen = screen
        if !isOn { began = .now; asleepBefore = SleepClock.asleep }
        isOn = true; until = end; note = nil
        isConfirmed = AwakeReader.lists(getpid(), named: Self.label)
        timer?.invalidate()
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        onChange()
    }

    private func release() { if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 } }

    /// Also called with each reading, so the panel is never behind.
    func check() {
        guard isOn else { return }
        isConfirmed = AwakeReader.lists(getpid(), named: Self.label)
        if let job, !ProcessControl.isRunning(job.key) { finish() }
        else if let until, until <= .now { stop(why: "The time was up.") }
        else if Self.isLow(readBattery()) { stop(why: "Your battery reached \(Self.lowBattery)%.") }
    }

    static func isLow(_ percentOnBattery: Int?) -> Bool { percentOnBattery.map { $0 <= lowBattery } ?? false }

    /// Charge in percent while running on the battery. Nil when plugged in or without a battery.
    static var battery: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue ? d[kIOPSCurrentCapacityKey] as? Int : nil
        }
        return nil
    }
}
