import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import Observation

/// Stops the Mac from sleeping on its own, for a while. macOS drops the request by itself if Loadlings quits.
@MainActor @Observable
final class KeepAwake {
    static let lowBattery = 20

    private(set) var isOn = false
    /// Nil while on means until it is turned off.
    private(set) var until: Date?
    /// Why it turned itself off.
    private(set) var note: String?
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var assertion = IOPMAssertionID(0)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var screen = false

    func start(hours: Double?, screen: Bool) {
        if Self.isLow(Self.battery) { stop(note: "Your battery is too low for this. Plug in first."); return }
        hold(until: hours.map { Date(timeIntervalSinceNow: $0 * 3600) }, screen: screen)
    }

    func stop(note: String? = nil) {
        release()
        timer?.invalidate(); timer = nil
        isOn = false; until = nil; self.note = note
        onChange()
    }

    /// Applies a changed screen setting to what is already running.
    func setScreen(_ on: Bool) { if isOn, on != screen { hold(until: until, screen: on) } }

    private func hold(until end: Date?, screen: Bool) {
        let old = assertion
        var new = IOPMAssertionID(0)
        let type = (screen ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep) as CFString
        // The time limit is macOS's own, so it holds even if Loadlings stops responding.
        let ok = IOPMAssertionCreateWithDescription(type, "Loadlings: Keep awake" as CFString, nil, nil, nil, end.map { max(1, $0.timeIntervalSinceNow) } ?? 0,
                                                    kIOPMAssertionTimeoutActionRelease as CFString, &new) == kIOReturnSuccess
        guard ok else { stop(note: "macOS didn't allow it."); return }
        if old != 0 { IOPMAssertionRelease(old) }
        assertion = new; self.screen = screen
        isOn = true; until = end; note = nil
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
        if let until, until <= .now { stop() }
        else if Self.isLow(Self.battery) { stop(note: "Turned off, because your battery reached \(Self.lowBattery)%.") }
    }

    static func isLow(_ percentOnBattery: Int?) -> Bool { percentOnBattery.map { $0 <= lowBattery } ?? false }

    /// Charge in percent while running on the battery. Nil when plugged in or without a battery.
    private static var battery: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue ? d[kIOPSCurrentCapacityKey] as? Int : nil
        }
        return nil
    }
}
