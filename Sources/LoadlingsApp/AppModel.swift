import AppKit
import Darwin
import Observation
import LoadlingsCore

/// Runs the engine away from the main thread, one reading at a time.
private final class Worker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "loadlings.sampler", qos: .utility)
    private let sampler = Sampler(networkInterval: 30)
    private var timer: DispatchSourceTimer?
    private let deliver: @Sendable (Snapshot) -> Void

    init(deliver: @escaping @Sendable (Snapshot) -> Void) { self.deliver = deliver }

    func run(every seconds: Double?, network: Double) {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            sampler.networkInterval = network
            guard let seconds else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 100)))
            t.setEventHandler { [self] in if let s = sampler.next() { deliver(s) } }
            t.resume()
            timer = t
        }
    }
}

struct Column: Identifiable, Equatable {
    var id: String
    var name: String
    var value: Double
    var share: Double
    var isHot: Bool
    var activity: Double
}

/// One process inside an app.
struct ProcessRow: Identifiable, Equatable {
    var id: String
    /// Nil for the ones macOS keeps private.
    var key: ProcessKey?
    var path: String
    var intro: Introduction
    var usage: Usage
    var value: Double
    var share: Double
    var isHot: Bool
    var activity: Double
}

@MainActor @Observable
final class AppModel {
    enum Ask: Equatable {
        case quit(AppIdentity), stop(ProcessRow), forceStop(ProcessRow), forceQuit(AppIdentity)
        var verb: String { switch self { case .quit: "Quit anyway"; case .stop: "Stop anyway"; case .forceStop: "Force stop"; case .forceQuit: "Force quit" } }
        var keep: String { switch self { case .quit: "Keep it open"; case .stop: "Keep it running"; case .forceStop, .forceQuit: "Keep waiting" } }
    }
    struct Closing: Equatable {
        enum Target: Equatable { case app(AppIdentity), process(ProcessRow) }
        enum Stage { case waiting, stuck, refused }
        var target: Target
        var stage = Stage.waiting
        var began = Date()
        var isApp: Bool { if case .app = target { true } else { false } }
        var name: String { switch target { case .app(let a): a.name; case .process(let p): p.intro.title } }
    }
    struct Burst: Equatable { var id: String, at: Date }

    private(set) var state = NotchState.asleep
    private(set) var snapshot: Snapshot?
    private(set) var culprit: Culprit?
    private(set) var isSustained = false
    private(set) var columns: [Column] = []
    var history = History()
    var resource = Resource.cpu { didSet { if resource != oldValue { order = []; rowOrder = []; arrange() } } }
    var layout: NotchLayout
    let settings: Settings
    let awake = KeepAwake()
    /// The Keep awake page is on show.
    private(set) var isAwakePage = false

    /// The app being looked inside, the process introducing itself, and the question being asked.
    private(set) var drill: AppIdentity?
    private(set) var rows: [ProcessRow] = []
    private(set) var meeting: ProcessRow?
    private(set) var facts: String?
    /// The side the next creature slides in from: 1 is the right.
    private(set) var way = 0.0
    private(set) var ask: Ask? { didSet { if ask != oldValue { asked = .now } } }
    @ObservationIgnored private var asked = Date.distantPast
    private(set) var closing: Closing?
    private(set) var burst: Burst?
    /// Minutes ago. Zero is now.
    var back = 0 { didSet { if back != oldValue { chosen = nil; arrange() } } }
    /// The creature picked out with the arrow keys.
    private(set) var chosen: String?

    @ObservationIgnored var onSurface: () -> Void = {}
    @ObservationIgnored var onReading: () -> Void = {}
    @ObservationIgnored var onDone: () -> Void = {}
    @ObservationIgnored private var engine = CulpritEngine()
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var rowOrder: [String] = []
    @ObservationIgnored private var intros: [ProcessKey: Introduction] = [:]
    @ObservationIgnored private var worker: Worker!
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var watching: Task<Void, Never>?

    init(layout: NotchLayout, settings: Settings) {
        self.layout = layout
        self.settings = settings
        worker = Worker { [weak self] s in Task { @MainActor in self?.receive(s) } }
    }

    func start() { applyRate() }
    func pause(_ on: Bool) { paused = on; applyRate() }

    /// Seconds, still counting while the Mac sleeps.
    var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    func enter(_ new: NotchState) {
        let wasIdle = state == .asleep || state == .surfacing
        state = new
        back = 0; drill = nil; meeting = nil; ask = nil; rows = []; intros = [:]; chosen = nil; isAwakePage = false
        // An old "hasn't closed" is no longer news. The app was probably kept open on purpose.
        if let c = closing, c.stage != .waiting, c.began.timeIntervalSinceNow < -60 { dismissClosing() }
        if new == .open { resource = culprit?.resource ?? .cpu; order = []; arrange() }
        if wasIdle != (new == .asleep || new == .surfacing) { applyRate() }
    }

    private func applyRate() {
        let idle = state == .asleep || state == .surfacing
        worker.run(every: paused ? nil : idle ? 5 : 1, network: idle ? 30 : 5)
    }

    func receive(_ s: Snapshot) {
        snapshot = s
        awake.check()
        engine.ignored = Set(settings.ignored.keys)
        let surfaced = engine.update(s, at: now, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        culprit = engine.current
        isSustained = engine.isSustained
        history.add(s, at: now, culprit: isSustained ? culprit : nil)
        arrange()
        onReading()
        if surfaced != nil { onSurface() }
    }

    // MARK: What is on show

    /// The minute being replayed. Nil while showing the present.
    var past: History.Moment? { back == 0 ? nil : history.moment(minutesAgo: back, at: now) }
    var total: Usage { back == 0 ? snapshot?.total ?? Usage() : past?.total ?? Usage() }
    var shownCulprit: Culprit? { back == 0 ? culprit : past?.culprit }

    /// What the Whole Mac bar is measured against.
    var capacity: Double {
        switch resource {
        case .cpu, .gpu: 1
        case .memory: snapshot?.memoryCapacity ?? 1
        default: max(history.peak(resource), .leastNonzeroMagnitude)
        }
    }

    private func arrange() {
        guard state == .open else { return }
        arrangeColumns()
        arrangeRows()
    }

    /// Up to 8 apps plus "Other apps". Apps hold their places while the panel is open.
    private func arrangeColumns() {
        let all: [(app: AppIdentity, usage: Usage)] = back == 0 ? snapshot?.apps.map { ($0.app, $0.usage) } ?? [] : past?.apps.map { ($0.key, $0.value) } ?? []
        let ranked = all.filter { $0.usage[resource] > 0 }.sorted { $0.usage[resource] > $1.usage[resource] }
        let sum = ranked.reduce(0) { $0 + $1.usage[resource] }
        guard sum > 0 else { columns = []; return }
        let worth = ranked.filter { $0.usage[resource] / sum >= 0.004 }
        order = Self.settle(order, worth.map(\.app.id), limit: 8, urgent: 5)
        let byID = Dictionary(ranked.map { ($0.app.id, $0) }, uniquingKeysWith: { a, _ in a })
        let hot = shownCulprit
        var out = order.compactMap { byID[$0] }.map {
            Column(id: $0.app.id, name: $0.app.name, value: $0.usage[resource], share: $0.usage[resource] / sum,
                   isHot: hot?.app == $0.app && hot?.resource == resource, activity: min(0.9, $0.usage.cpu / engine.limits.cpu))
        }
        let rest = sum - out.reduce(0) { $0 + $1.value }
        if rest / sum > 0.001 { out.append(Column(id: "rest", name: "Other apps", value: rest, share: rest / sum, isHot: false, activity: 0.1)) }
        columns = out
    }

    /// Keeps places steady: drops what has faded, fills gaps, and lets a newcomer that matters replace the smallest shown.
    static func settle(_ old: [String], _ ranked: [String], limit: Int, urgent: Int) -> [String] {
        let near = Set(ranked.prefix(limit + 2))
        var out = old.filter(near.contains)
        for id in ranked where out.count < limit && !out.contains(id) { out.append(id) }
        for id in ranked.prefix(urgent) where !out.contains(id) {
            if let last = ranked.last(where: out.contains), let i = out.firstIndex(of: last) { out[i] = id }
        }
        return out
    }

    static let stageLimit = 5

    private func arrangeRows() {
        guard let drill else { return }
        guard let app = snapshot?.apps.first(where: { $0.app == drill }) else {
            // It has closed. Keep a question about it from lingering.
            if closing == nil { self.drill = nil; meeting = nil; ask = nil; rows = [] }
            return
        }
        let ranked = app.processes.sorted { ($0.usage[resource], $1.pid) > ($1.usage[resource], $0.pid) }
        let sum = max(app.usage[resource], .leastNonzeroMagnitude), hotApp = culprit?.app == drill && culprit?.resource == resource
        func hot(_ share: Double, _ i: Int) -> Bool { hotApp && (i == 0 || share > 0.4) }
        func row(_ p: ProcessUsage, _ i: Int) -> ProcessRow {
            let share = p.usage[resource] / sum
            return ProcessRow(id: "\(p.pid)-\(p.started)", key: p.key, path: p.path, intro: introduce(p, drill), usage: p.usage, value: p.usage[resource],
                              share: share, isHot: hot(share, i), activity: min(0.9, p.usage.cpu / engine.limits.cpu))
        }
        var all = ranked.enumerated().map { row($1, $0) }
        let rest = app.usage[resource] - ranked.reduce(0) { $0 + $1.usage[resource] }
        if drill == .macOS, rest > 0 {
            all.append(ProcessRow(id: "private", path: "", intro: Introduction(title: "Private processes", scene: .what, says: ""), usage: Usage(),
                                  value: rest, share: rest / sum, isHot: hot(rest / sum, 1), activity: 0.2))
        }
        // The top few hold their places on the stage; the rest follow in order.
        let ids = all.sorted { $0.value > $1.value }.map(\.id)
        rowOrder = Self.settle(rowOrder, ids, limit: Self.stageLimit, urgent: 3)
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        rows = (rowOrder + ids.filter { !rowOrder.contains($0) }).compactMap { byID[$0] }
        if let m = meeting {
            if let live = byID[m.id] { meeting = live } else if closing == nil { meeting = nil; ask = nil }
        }
    }

    private func introduce(_ p: ProcessUsage, _ app: AppIdentity) -> Introduction {
        if let known = intros[p.key] { return known }
        let main = NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier == Self.bundleID(app)
        let i = Guide.introduce(.read(p.pid, path: p.path), app: app, isMain: main)
        intros[p.key] = i
        return i
    }

    // MARK: Moving around

    func look(inside id: String) {
        guard back == 0, let app = snapshot?.apps.first(where: { $0.app.id == id })?.app else { return }
        isAwakePage = false
        drill = app; meeting = nil; ask = nil; rowOrder = []; chosen = nil
        arrange()
    }

    func meet(_ r: ProcessRow) {
        guard let key = r.key else { return }
        if let from = meeting.flatMap({ line.firstIndex(of: $0.id) }), let to = line.firstIndex(of: r.id) {
            way = to > from ? 1 : to < from ? -1 : 0
        } else { way = 0 }
        if meeting == nil || !line.contains(r.id) {
            line = rows.filter { $0.key != nil }.prefix(7).map(\.id)
            if !line.contains(r.id) { line = line.prefix(6) + [r.id] }
        }
        meeting = r; ask = nil; facts = nil; chosen = nil
        guard !r.intro.isRecognised else { return }
        Task {
            let text = await Task.detached { Guide.facts(.read(key.pid, path: r.path), developer: LaunchDetails.developer(of: r.path)) }.value
            if meeting?.id == r.id { facts = text }
        }
    }

    /// The line of creatures at the bottom right. It is chosen on the way in and then holds still, less any that have ended.
    var lineUp: [ProcessRow] { line.compactMap { id in rows.first { $0.id == id } } }
    private var line: [String] = []

    /// One step back. False when there is nowhere left to go.
    @discardableResult func goBack() -> Bool {
        if ask != nil { ask = nil } else if isAwakePage { isAwakePage = false } else if closing?.stage != .waiting, closing != nil { dismissClosing() }
        else if meeting != nil { meeting = nil } else if drill != nil { drill = nil; rows = [] }
        else if back > 0 { back = 0 } else { return false }
        chosen = nil
        return true
    }

    // MARK: Keep awake

    func showAwake() { isAwakePage = true; back = 0; chosen = nil }
    func keepAwake(hours: Double?) { awake.start(hours: hours, screen: settings.awakeScreen) }
    var holders: [AwakeHolder] { snapshot?.awake ?? [] }
    var awakeUntil: String { awake.until.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "until you turn it off" }

    var awakeSays: String {
        if awake.isOn { return "I'm keeping your Mac awake \(awake.until == nil ? "until you turn me off" : awakeUntil)." }
        return Self.awakeSentence(holders.map(\.app.name))
    }
    static func awakeSentence(_ names: [String]) -> String {
        switch names.count {
        case 0: "Nothing is keeping your Mac awake. It can sleep as usual."
        case 1: "\(names[0]) is keeping your Mac awake."
        case 2: "\(names[0]) and \(names[1]) are keeping your Mac awake."
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more are keeping your Mac awake."
        }
    }

    /// Returns false for keys Loadlings has no use for.
    func press(_ code: UInt16, shift: Bool = false, command: Bool = false) -> Bool {
        if isAwakePage, code != 53 { return false }
        switch code {
        case 53: if !goBack() { onDone() }
        case 36, 76:
            if ask != nil { answerYes() }
            else if meeting == nil, let id = chosen { if drill == nil { look(inside: id) } else if let r = rows.first(where: { $0.id == id }) { meet(r) } }
            else { return false }
        case 123, 124:
            let step = code == 124 ? 1 : -1
            if ask != nil { return true }
            if let m = meeting {
                let line = lineUp, i = (line.firstIndex { $0.id == m.id } ?? 0) + step
                if line.indices.contains(i) { meet(line[i]) }
            } else if shift, drill == nil { back = min(History.length - 1, max(0, back - step)) }
            else { choose(step) }
        case 125, 126:
            if meeting == nil, ask == nil, drill != nil { choose(code == 125 ? 1 : -1) } else { return false }
        case 51 where command:
            if ask != nil || closing != nil { return true }
            if let m = meeting { askToStop(m) } else if let drill, canQuit(drill) { askToQuit(drill) } else { return false }
        default:
            // The number row, 1 to 6.
            guard let n = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5][Int(code)], ask == nil, !command else { return false }
            resource = Resource.allCases[n]
        }
        return true
    }

    private func choose(_ step: Int) {
        let ids = drill == nil ? columns.map(\.id).filter { $0 != "rest" } : rows.filter { $0.key != nil }.map(\.id)
        guard !ids.isEmpty else { return }
        let i = chosen.flatMap(ids.firstIndex).map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        chosen = ids[min(max(i, 0), ids.count - 1)]
    }

    func toggleIgnore(_ app: AppIdentity) { settings.ignored[app.id] = settings.ignored[app.id] == nil ? app.name : nil }

    // MARK: Quitting

    static func bundleID(_ app: AppIdentity) -> String { app.id == "Simulator" ? "com.apple.iphonesimulator" : app.id }
    static func isProtected(_ app: AppIdentity) -> Bool { app == .macOS || app.id == "com.apple.finder" || app.id == Guide.ownID }
    private static func running(_ app: AppIdentity) -> [NSRunningApplication] {
        isProtected(app) ? [] : NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(app)).filter { $0.processIdentifier != getpid() }
    }
    func canQuit(_ app: AppIdentity) -> Bool { !Self.running(app).isEmpty }
    func canStop(_ r: ProcessRow) -> Bool { r.key != nil && r.intro.ifStopped != nil && drill.map(Self.isProtected) == false }

    func askToQuit(_ app: AppIdentity) { if canQuit(app) { ask = .quit(app) } }

    /// What the creature says while a question is being asked: who, on what scene, and what would be lost.
    var warning: (id: String, scene: Scene, says: String)? {
        switch ask {
        case .quit(let a): (a.id, .boss, "If you quit me, all my windows close and anything running in them stops. I might not ask about unsaved work.")
        case .forceQuit(let a): (a.id, .boss, "If you force me to quit, I close at once. Anything you haven't saved is lost.")
        case .stop(let r): (r.id, r.intro.scene, "If you stop me, \(r.intro.ifStopped ?? "")")
        case .forceStop(let r): (r.id, r.intro.scene, "If you force me to stop, I end at once and can't save anything. Then \(r.intro.ifStopped ?? "")")
        case nil: nil
        }
    }

    func askToStop(_ r: ProcessRow) {
        guard canStop(r) else { return }
        if meeting?.id != r.id { meet(r) }
        ask = .stop(r)
    }

    /// Yes, from a button or Return. The second half of a double-click doesn't count, wherever it lands.
    func answerYes() { if asked.timeIntervalSinceNow < -0.6 { confirm() } }

    /// The person said yes.
    func confirm() {
        guard let ask else { return }
        self.ask = nil
        switch ask {
        case .quit(let a): close(.app(a), force: false)
        case .stop(let r):
            // Stopping an app's main process is quitting the app, so do it the polite way.
            if let drill, r.intro.scene == .boss, canQuit(drill) { close(.app(drill), force: false) } else { close(.process(r), force: false) }
        case .forceStop(let r): close(.process(r), force: true)
        case .forceQuit(let a): close(.app(a), force: true)
        }
    }

    func askToForce() {
        switch closing?.target {
        case .app(let a): ask = .forceQuit(a)
        case .process(let r): ask = .forceStop(r)
        case nil: break
        }
    }

    func dismissClosing() { watching?.cancel(); closing = nil; arrange() }

    private func close(_ target: Closing.Target, force: Bool) {
        watching?.cancel()
        closing = Closing(target: target)
        var apps: [NSRunningApplication] = []
        let accepted: Bool
        switch target {
        case .app(let a):
            apps = Self.running(a)
            accepted = apps.map { force ? $0.forceTerminate() : $0.terminate() }.contains(true)
        case .process(let r): accepted = r.key.map { ProcessControl.stop($0, force: force) } ?? false
        }
        func isGone() -> Bool {
            switch target {
            case .app: apps.allSatisfy { $0.isTerminated || kill($0.processIdentifier, 0) != 0 }
            case .process(let r): r.key.map { !ProcessControl.isRunning($0) } ?? true
            }
        }
        guard accepted || isGone() else { closing?.stage = .refused; return }
        watching = Task { [weak self] in
            let start = Date()
            var shown = force
            while !isGone() {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                // Still here after a second, so it may be asking about unsaved work. Bring that question into view.
                if !shown, Date().timeIntervalSince(start) > 1 { shown = true; for a in apps { a.activate() } }
                if Date().timeIntervalSince(start) > 5, closing?.stage == .waiting { closing?.stage = .stuck }
            }
            self?.finished(target)
        }
    }

    private func finished(_ target: Closing.Target) {
        closing = nil; ask = nil; meeting = nil; chosen = nil
        switch target {
        case .app(let a):
            burst = Burst(id: a.id, at: .now)
            snapshot?.apps.removeAll { $0.app == a }
            if drill == a { drill = nil; rows = [] }
        case .process(let r):
            burst = Burst(id: r.id, at: .now)
            for i in snapshot?.apps.indices ?? 0..<0 { snapshot?.apps[i].processes.removeAll { $0.key == r.key } }
        }
        arrange()
    }

    // MARK: Words

    /// The panel's title and the line beneath it.
    var title: (String, String) {
        if isAwakePage { return ("Keep awake", awake.isOn ? "On \(awakeUntil)" : "Off") }
        switch ask {
        case .quit(let a):
            let n = snapshot?.apps.first { $0.app == a }?.processes.count ?? 0
            return (a.name, n > 1 ? "\(n) processes will close." : "1 process will close.")
        case .stop(let r): return (r.intro.title, "Part of \(drill?.name ?? "an app"), process \(r.key?.pid ?? 0)")
        case .forceStop(let r): return (r.intro.title, "It ends at once. Unsaved work will be lost.")
        case .forceQuit(let a): return (a.name, "Unsaved work will be lost.")
        case nil: break
        }
        if let c = closing {
            if case .app = c.target {
                return switch c.stage {
                case .waiting: ("Asking \(c.name) to close", "It can still ask you to save your work.")
                case .stuck: ("\(c.name) hasn't closed", "It may be waiting for you to save your work.")
                case .refused: ("\(c.name) wouldn't close", "macOS didn't pass on the request.")
                }
            }
            return switch c.stage {
            case .waiting: ("Stopping \(c.name)", "This usually takes a moment.")
            case .stuck: ("\(c.name) hasn't stopped", "It is ignoring the request.")
            case .refused: ("Couldn't stop \(c.name)", "macOS didn't allow it.")
            }
        }
        if let m = meeting { return (m.intro.title, "Part of \(drill?.name ?? "an app"), \(resource.format(m.value)) \(resource.title)") }
        if let drill {
            let n = (snapshot?.apps.first { $0.app == drill }?.processes.count ?? 0) + (drill == .macOS ? snapshot?.hiddenProcessCount ?? 0 : 0)
            return (drill.name, (n == 1 ? "1 process" : "\(n) processes") + (settings.ignored[drill.id] == nil ? "" : ". Alerts are off"))
        }
        if back > 0 {
            guard let past else { return ("No readings", "Loadlings wasn't watching \(back) min ago.") }
            guard let c = past.culprit else { return ("All was calm", "\(back) min ago") }
            return (Self.headline(c).replacingOccurrences(of: " is ", with: " was "), "\(back) min ago")
        }
        return (headline, detail)
    }

    var headline: String {
        guard let c = culprit else { return snapshot == nil ? "Waking up" : "All calm" }
        return Self.headline(c)
    }

    private static func headline(_ c: Culprit) -> String {
        return switch c.resource {
        case .cpu: "\(c.app.name) is using the most CPU"
        case .memory: "\(c.app.name) is filling your memory"
        case .gpu: "\(c.app.name) is working your GPU hard"
        case .disk: "\(c.app.name) is keeping your disk busy"
        case .energy: "\(c.app.name) is draining your battery"
        case .network: "\(c.app.name) is using most of your network"
        }
    }

    var detail: String {
        guard let c = culprit else { return snapshot == nil ? "Taking a first reading." : "Nothing is straining your Mac." }
        let time = c.duration < 5 ? "just now" : "for \(formatDuration(c.duration))"
        return switch c.resource {
        case .cpu, .gpu: "\(c.resource.format(c.value)) of all \(c.resource.title), \(time)"
        case .memory: "\(formatBytes(c.value)) used. " + (c.duration < 5 ? "Your Mac is running low" : "Your Mac has been low \(time)")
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
        return total
    }

    /// The bar's name: the whole Mac, or one app's part of it.
    var barTitle: String { drill.map { Self.possessive($0.name) + " share of your Mac" } ?? "Whole Mac" }
    static func possessive(_ name: String) -> String { name + (name.hasSuffix("s") ? "'" : "'s") }

    var barDetail: String {
        guard let s = snapshot else { return "" }
        if s.unavailable.contains(resource) { return "Unavailable" }
        if drill != nil {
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
