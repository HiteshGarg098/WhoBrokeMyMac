import WhoBrokeMyMacCore
import Foundation

/// What the panel and the notch say.
extension AppModel {
    /// The panel's title and the line beneath it.
    var title: (String, String) {
        if isAwakePage { return ("Keep awake", awake.isOn ? "On \(awakeUntil)" : "Off") }
        switch ask {
        case .quit(let a):
            let n = snapshot?.apps.first { $0.app == a }?.processes.count ?? 0
            if a.simulatedDevice != nil { return (a.name, "Frees about \(formatBytes(snapshot?.apps.first { $0.app == a }?.usage.memory ?? 0)) of memory.") }
            return (a.name, n > 1 ? "\(n) processes will close." : "1 process will close.")
        case .stop(let r): return (r.intro.title, "Part of \(drill?.name ?? "an app"), process \(r.key?.pid ?? 0)")
        case .forceStop(let r): return (r.intro.title, "It ends at once. Unsaved work will be lost.")
        case .wait(let r): return (r.intro.title, "This may never finish by itself.")
        case .forceQuit(let a): return (a.name, "Unsaved work will be lost.")
        case nil: break
        }
        if let c = closing, c.stage == .gone {
            if case .process = c.target { return ("\(c.name) has stopped", drill.map { "\($0.name) is still running." } ?? "") }
            return (c.isPhone ? "\(c.name) is off" : "\(c.name) is gone", gain.map(Self.sentence) ?? "")
        }
        if let c = closing {
            if case .app(let a) = c.target, a.simulatedDevice != nil {
                return switch c.stage {
                case .waiting: ("Shutting down \(c.name)", "This can take a few seconds.")
                case .stuck: ("\(c.name) hasn't shut down", "Try again, or shut it down from Xcode.")
                case .refused: ("Couldn't shut down \(c.name)", "Apple's simulator tool didn't allow it.")
                case .gone: ("", "")
                }
            }
            if case .app = c.target {
                return switch c.stage {
                case .waiting: ("Asking \(c.name) to close", "It can still ask you to save your work.")
                case .stuck: ("\(c.name) hasn't closed", "It may be waiting for you to save your work.")
                case .refused: ("\(c.name) wouldn't close", "macOS didn't pass on the request.")
                case .gone: ("", "")
                }
            }
            return switch c.stage {
            case .waiting: ("Stopping \(c.name)", "This usually takes a moment.")
            case .stuck: ("\(c.name) hasn't stopped", "It is ignoring the request.")
            case .refused: ("Couldn't stop \(c.name)", "macOS didn't allow it.")
            case .gone: ("", "")
            }
        }
        if let m = meeting { return (m.intro.title, "Part of \(drill?.name ?? "an app"), \(resource.format(m.value)) \(resource.title)") }
        if let drill {
            if let c = comeback, c.home == drill { return (drill.name, "\(c.name) came back. \(c.cause)") }
            let n = (snapshot?.apps.first { $0.app == drill }?.processes.count ?? 0) + (drill == .macOS ? snapshot?.hiddenProcessCount ?? 0 : 0)
            return (drill.name, (n == 1 ? "1 process" : "\(n) processes") + (drill.simulatedDevice != nil && !phonesHaveWindows ? ", with no window open" : claudeCount) + (isIgnored(drill) ? ". Alerts are off" : "") + (growing.map { $0.app == drill ? ". " + Self.sentence($0) : "" } ?? ""))
        }
        if back > 0 {
            guard let past else { return ("No readings", "WhoBrokeMyMac wasn't watching \(back) min ago.") }
            guard let c = past.culprit else { return ("All was calm", "\(back) min ago") }
            return (Self.headline(c).replacingOccurrences(of: " is ", with: " was ").replacingOccurrences(of: " are ", with: " were "), "\(back) min ago")
        }
        if let c = comeback { return ("\(c.name) came back", c.cause) }
        if let gain { return ("\(gain.app.name) is gone", Self.sentence(gain)) }
        if isRestPage { return ("Other apps", restRows.count == 1 ? "1 smaller app" : "\(restRows.count) smaller apps") }
        return (headline, detail)
    }

    /// What the creature says once the question has been answered. Nothing when it has gone.
    var closingSays: String? {
        guard let c = closing else { return nil }
        return switch (c.stage, c.isPhone, c.isApp) {
        case (.waiting, true, _): "I'm shutting down."
        case (.waiting, _, true): "I'm closing. If I have unsaved work, I may ask you about it."
        case (.waiting, _, false): "I'm stopping."
        case (.stuck, true, _): "I'm still on. That was a long time to wait."
        case (.stuck, _, true): "I'm still here. I may be waiting for an answer from you."
        case (.stuck, _, false): "I'm still here. I didn't listen."
        case (.refused, _, _): "I'm still here. The request never reached me."
        case (.gone, _, _): nil
        }
    }

    /// How many of the sessions in this app are working.
    var claudeCount: String {
        let keys = Set(rows.compactMap(\.key)), here = snapshot?.claude.filter { keys.contains($0.key) } ?? []
        let waiting = here.count { $0.status == .waiting }
        return here.isEmpty ? "" : ". Claude: \(here.count { $0.status == .working }) working, \(here.count { $0.status == .idle }) idle" + (waiting == 0 ? "" : ", \(waiting) waiting for you")
    }

    var headline: String {
        guard let c = culprit else { return snapshot == nil ? "Waking up" : growing.map { "\($0.app.name) keeps growing" } ?? "All calm" }
        return Self.headline(c)
    }

    private static func headline(_ c: Culprit) -> String {
        if c.app.isLeftover { return "\(c.app.name) is still busy" }
        return switch c.resource {
        case .cpu: "\(c.app.name) is using the most CPU"
        case .memory: "\(c.app.name) \(c.app.name == CulpritEngine.phones ? "are" : "is") filling your memory"
        case .gpu: "\(c.app.name) is working your GPU hard"
        case .disk: "\(c.app.name) is keeping your disk busy"
        case .energy: "\(c.app.name) is draining your battery"
        case .network: "\(c.app.name) is using most of your network"
        }
    }

    var detail: String {
        guard let c = culprit else { return snapshot == nil ? "Taking a first reading." : growing.map(Self.sentence) ?? "Nothing is straining your Mac." }
        let time = c.duration < 5 ? "just now" : "for \(formatDuration(c.duration))"
        return switch c.resource {
        case .cpu, .gpu: "\(c.resource.format(c.value)) of all \(c.resource.title), \(time)"
        case .memory: "Memory is low. \(formatBytes(c.value)) used"
        default: "\(c.resource.format(c.value)), \(time)"
        }
    }

    var overall: String {
        guard let s = snapshot else { return "" }
        return "Whole Mac: \(Resource.cpu.format(s.total.cpu)) CPU, \(formatBytes(s.total.memory)) memory"
    }

    /// What the resource buttons show: the whole Mac, the app being looked inside, or the process being met.
    var shownUsage: Usage {
        if let meeting { return meeting.usage }
        if let drill { return snapshot?.apps.first { $0.app == drill }?.usage ?? Usage() }
        if isRestPage { return restUsage }
        return total
    }

    /// The bar's name: the whole Mac, or one app's part of it.
    var barTitle: String { drill.map { Self.possessive($0.name) + " share of your Mac" } ?? (isRestPage ? "Other apps' share of your Mac" : "Whole Mac") }
    static func possessive(_ name: String) -> String { name + (name.hasSuffix("s") ? "'" : "'s") }

    var barDetail: String {
        guard let s = snapshot else { return "" }
        if s.unavailable.contains(resource) { return "Unavailable" }
        if drill != nil || isRestPage {
            let v = resource.format(shownUsage[resource])
            return switch resource {
            case .cpu, .gpu: "\(v) of \(resource.title)"
            case .memory: "\(v) of \(formatBytes(s.memoryCapacity))"
            case .energy: "\(v), estimated. Full bar is the last hour's peak, \(resource.format(capacity))"
            default: "\(v) now. Full bar is the last hour's peak, \(resource.format(capacity))"
            }
        }
        let v = resource.format(total[resource])
        return switch resource {
        case .cpu, .gpu: "\(v) of \(resource.title) used"
        case .memory: "\(v) of \(formatBytes(s.memoryCapacity)) used"
        default: "\(v)\(back == 0 ? " now" : ""). Full bar is the last hour's peak, \(resource.format(capacity))"
        }
    }
}
