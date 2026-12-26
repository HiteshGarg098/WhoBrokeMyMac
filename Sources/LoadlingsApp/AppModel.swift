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
        case quit(AppIdentity), stop(ProcessRow), forceStop(ProcessRow), forceQuit(AppIdentity), wait(ProcessRow)
        var verb: String { switch self { case .quit(let a): a.simulatedDevice == nil ? "Quit anyway" : "Shut down"; case .wait: "Keep awake anyway"; case .stop: "Stop anyway"; case .forceStop: "Force stop"; case .forceQuit: "Force quit" } }
        var keep: String { switch self { case .quit(let a): a.simulatedDevice == nil ? "Keep it open" : "Keep it running"; case .wait: "Not now"; case .stop: "Keep it running"; case .forceStop, .forceQuit: "Keep waiting" } }
    }
    struct Closing: Equatable {
        enum Target: Equatable { case app(AppIdentity), process(ProcessRow) }
        enum Stage { case waiting, stuck, refused }
        var target: Target
        var stage = Stage.waiting
        var began = Date()
        var isPhone: Bool { if case .app(let a) = target { a.simulatedDevice != nil } else { false } }
        var isApp: Bool { if case .app = target { true } else { false } }
        var name: String { switch target { case .app(let a): a.name; case .process(let p): p.intro.title } }
    }
    /// Something worth a moment in the notch that isn't a problem.
    /// `app` is what opening the notch should then show.
    struct Notice: Equatable { var title: String, detail: String, actor: String, app: String? = nil }
    /// What came back when an app closed. `freed` is measured a few seconds later.
    struct Gain: Equatable { var app: AppIdentity, used: Double, before: Double, at: Double, freed: Double? = nil }
    struct Burst: Equatable { var id: String, at: Date }

    private(set) var state = NotchState.asleep
    private(set) var snapshot: Snapshot?
    private(set) var culprit: Culprit?
    private(set) var isSustained = false
    private(set) var columns: [Column] = []
    var history = History()
    var resource = Resource.cpu { didSet { if resource != oldValue { order = []; rowOrder = []; restOrder = []; restHidden = nil; arrange() } } }
    var layout: NotchLayout
    let settings: Settings
    let awake = KeepAwake()
    private(set) var notice: Notice?
    /// The Keep awake page is on show.
    private(set) var isAwakePage = false
    /// The list of apps too small for a column. An app opened from it goes back to it.
    private(set) var isRestPage = false
    private(set) var restRows: [Column] = []
    private var restUsage = Usage()
    @ObservationIgnored private var restOrder: [String] = []
    /// The apps that had columns on the way in. Fixed, so nothing jumps in or out of the list.
    @ObservationIgnored private var restHidden: Set<String>?
    private(set) var gain: Gain?
    /// Keeps the panel open while other apps are used. Ends when the panel closes.
    var isPinned = false
    @ObservationIgnored private var leaving: (memory: Double, total: Double)?
    private(set) var growing: Growth?
    @ObservationIgnored private var growth = GrowthWatch()
    @ObservationIgnored private var growthMinute = 0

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
    @ObservationIgnored private var claude = ClaudeWatch()
    @ObservationIgnored private var waitingNotices: [(notice: Notice, at: Date)] = []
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
        awake.onFinish = { [weak self] name in self?.tell(Notice(title: "\(name) finished", detail: self?.stayedAwake ?? "Your Mac can sleep again.", actor: Guide.ownID)) }
    }

    func start() { applyRate() }
    func pause(_ on: Bool) { paused = on; applyRate() }

    /// Seconds, still counting while the Mac sleeps.
    var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    func enter(_ new: NotchState) {
        let wasIdle = state == .asleep || state == .surfacing, about = notice?.app
        state = new
        if new != .surfacing && new != .peek { notice = nil }
        back = 0; drill = nil; meeting = nil; ask = nil; rows = []; intros = [:]; chosen = nil; isAwakePage = false; isRestPage = false; restRows = []
        if new != .open { isPinned = false }
        if gain?.freed != nil { gain = nil }
        // An old "hasn't closed" is no longer news. The app was probably kept open on purpose.
        if let c = closing, c.stage != .waiting, c.began.timeIntervalSinceNow < -60 { dismissClosing() }
        if new == .open { resource = culprit?.resource ?? .cpu; order = []; arrange() }
        if new == .open, let about, snapshot?.apps.contains(where: { $0.app.id == about }) == true { resource = .memory; look(inside: about) }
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
        if settings.ignored["Simulator"] != nil { engine.ignored.formUnion(s.apps.map(\.app).filter { $0.simulatedDevice != nil }.map(\.id)) }
        if let job = awake.job, job.isClaude, s.claude.first(where: { $0.key == job.key })?.status != .working { awake.finish() }
        let surfaced = engine.update(s, at: now, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        culprit = engine.current
        isSustained = engine.isSustained
        history.add(s, at: now, culprit: isSustained ? culprit : nil)
        weigh(s)
        if Int(now / 60) != growthMinute { growthMinute = Int(now / 60); lookForGrowth() }
        if let g = growing, !s.apps.contains(where: { $0.app == g.app }) { growing = nil }
        arrange()
        findJobs()
        onReading()
        let stopped = claude.update(s.claude, at: now)
        if let stopped, settings.tellsAboutClaude { waitingNotices.append((Self.notice(stopped), .now)) }
        if surfaced != nil {
            if state == .asleep { notice = nil }
            onSurface()
        } else { tellNext() }
    }

    // MARK: Memory

    func lookForGrowth() {
        let new = growth.update(history, at: now, ignored: engine.ignored)
        growing = growth.current
        if let new { tell(Notice(title: new.app.name, detail: Self.sentence(new), actor: new.app.id, app: new.app.id)) }
    }
    static func sentence(_ g: Growth) -> String { "Memory up from \(formatBytes(g.from)) to \(formatBytes(g.to)) in \(g.minutes) min" }

    /// Follows an app's memory until it closes, then compares the whole Mac before and after.
    private func weigh(_ s: Snapshot) {
        if case .app(let a) = closing?.target, let old = leaving, let m = s.apps.first(where: { $0.app == a })?.usage.memory, m >= old.memory * 0.9 { leaving = (m, s.total.memory) }
        guard var g = gain else { return }
        if g.freed == nil, now - g.at >= 3 {
            // Other apps move too, so never claim more than the app was using.
            g.freed = min(max(0, g.before - s.total.memory), g.used); g.at = now; gain = g
            if state != .open {
                gain = nil
                // Small change isn't worth a moment in the notch.
                if g.freed! >= 200 * 1_048_576 { tell(Notice(title: "\(g.app.name) is gone", detail: Self.sentence(g), actor: g.app.id)) }
            }
        } else if g.freed != nil, now - g.at > 8 { gain = nil }
    }
    static func sentence(_ g: Gain) -> String {
        guard let freed = g.freed else { return "Counting what came back." }
        return freed >= max(50 * 1_048_576, g.used / 10) ? "About \(formatBytes(freed)) of memory freed." : "It was using \(formatBytes(g.used)) of memory."
    }

    private func tell(_ n: Notice) {
        waitingNotices.append((n, .now))
        tellNext()
    }

    /// One at a time, and only while asleep. A message that has waited over a minute is old news.
    private func tellNext() {
        waitingNotices.removeAll { $0.at.timeIntervalSinceNow < -60 }
        guard state == .asleep, !waitingNotices.isEmpty else { return }
        notice = waitingNotices.removeFirst().notice
        onSurface()
        // Glow-only and full-screen apps keep the notch closed. Don't bring this up later.
        if state != .surfacing { notice = nil }
    }

    static func notice(_ s: ClaudeSession) -> Notice {
        s.status == .waiting ? Notice(title: "Claude needs you", detail: "It has a question in \(s.folder).", actor: "claude-\(s.key.pid)")
            : Notice(title: "Claude is done", detail: "It has stopped working in \(s.folder).", actor: "claude-\(s.key.pid)")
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
        arrangeRest()
        arrangeRows()
    }

    private func arrangeRest() {
        guard isRestPage, let s = snapshot else { return }
        let hidden = restHidden ?? Set(order)
        restHidden = hidden
        let apps = s.apps.filter { !hidden.contains($0.app.id) }.sorted { ($0.usage[resource], $1.app.name) > ($1.usage[resource], $0.app.name) }
        restUsage = Usage()
        for r in Resource.allCases { restUsage[r] = apps.reduce(0) { $0 + $1.usage[r] } }
        let sum = max(restUsage[resource], .leastNonzeroMagnitude)
        restOrder = Self.settle(restOrder, apps.map(\.app.id), limit: 10_000, urgent: 0)
        let byID = Dictionary(apps.map { ($0.app.id, $0) }, uniquingKeysWith: { a, _ in a })
        restRows = restOrder.compactMap { byID[$0] }.map {
            Column(id: $0.app.id, name: $0.app.name, value: $0.usage[resource], share: $0.usage[resource] / sum,
                   isHot: culprit?.app.id == $0.app.id && culprit?.resource == resource, activity: min(0.9, $0.usage.cpu / engine.limits.cpu))
        }
        if restRows.isEmpty { isRestPage = false }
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
        // Shown even when next to nothing, because it is the only way to reach the smaller apps.
        if rest / sum > 0.001 || (back == 0 && all.count > out.count) { out.append(Column(id: "rest", name: "Other apps", value: max(0, rest), share: max(0, rest / sum), isHot: false, activity: 0.1)) }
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
        let sum = max(app.usage[resource], .leastNonzeroMagnitude), hotApp = culprit?.app.id == drill.id && culprit?.resource == resource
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
        if let s = snapshot?.claude.first(where: { $0.key == p.key }) { return Guide.introduce(s) }
        if let known = intros[p.key] { return known }
        let main = NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier == Self.bundleID(app)
        let i = Guide.introduce(.read(p.key, path: p.path), app: app, isMain: main)
        intros[p.key] = i
        return i
    }

    // MARK: Moving around

    func showRest() {
        guard back == 0, drill == nil else { return }
        isRestPage = true; restOrder = []; restHidden = nil; chosen = nil
        arrange()
    }

    func look(inside id: String) {
        if id == "rest" { return showRest() }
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
            let text = await Task.detached { Guide.facts(.read(key, path: r.path), developer: LaunchDetails.developer(of: r.path)) }.value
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
        else if isRestPage { isRestPage = false; restRows = [] }
        else if back > 0 { back = 0 } else { return false }
        chosen = nil
        return true
    }

    // MARK: Keep awake

    func showAwake() { isAwakePage = true; back = 0; chosen = nil; findJobs() }
    /// What could be waited for, for the Keep awake page.
    private(set) var jobs: [RunningJob] = []
    private func findJobs() { if isAwakePage, let snapshot { jobs = RunningJob.find(in: snapshot) } }
    func keepAwake(for j: RunningJob) { awake.start(until: KeepAwake.Job(key: j.key, name: j.title), screen: settings.awakeScreen) }
    /// Short enough for the notch.
    private var stayedAwake: String? {
        awake.receipt.map { $0.slept < 1 ? "Your Mac stayed awake for it." : "Your Mac slept for \(RunningJob.length($0.slept)) of it." }
    }
    var awakeProof: String {
        let time = RunningJob.length(-(awake.began?.timeIntervalSinceNow ?? 0))
        return awake.isConfirmed ? "macOS confirms it. On for \(time)." : "macOS doesn't list this yet. Your Mac may still sleep."
    }
    func keepAwake(hours: Double?) { awake.start(hours: hours, screen: settings.awakeScreen) }
    var holders: [AwakeHolder] { snapshot?.awake ?? [] }
    /// Whether "Keep awake until this finishes" makes sense for a process.
    func canWait(for r: ProcessRow) -> Bool {
        guard canStop(r), let drill, !drill.isLeftover, awake.job?.key != r.key else { return false }
        return session(r).map { $0.status == .working } ?? true
    }
    private func session(_ r: ProcessRow) -> ClaudeSession? { snapshot?.claude.first { $0.key == r.key } }

    /// Starts at once for jobs that end by themselves, and asks first about anything that may stay open.
    func askToWait(for r: ProcessRow) {
        guard canWait(for: r) else { return }
        if r.intro.isJob || session(r) != nil { wait(for: r) } else { ask = .wait(r) }
    }
    private func wait(for r: ProcessRow) {
        guard let key = r.key else { return }
        awake.start(until: KeepAwake.Job(key: key, name: r.intro.title, isClaude: session(r) != nil), screen: settings.awakeScreen)
    }

    var awakeUntil: String { awake.job.map { "until \($0.name) \($0.isClaude ? "stops working" : "finishes")" } ?? awake.until.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "until you turn it off" }

    var awakeSays: String {
        if awake.isOn { return "I'm keeping your Mac awake \(awake.until == nil && awake.job == nil ? "until you turn me off" : awakeUntil)." }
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
            } else if shift, drill == nil, !isRestPage { back = min(History.length - 1, max(0, back - step)) }
            else { choose(step) }
        case 125, 126:
            if meeting == nil, ask == nil, drill != nil || isRestPage { choose(code == 125 ? 1 : -1) } else { return false }
        case 51 where command:
            if ask != nil || closing != nil { return true }
            if let m = meeting { askToStop(m) } else if let drill, canQuit(drill) { askToQuit(drill) } else { return false }
        case 35:
            guard !command, ask == nil else { return false }
            isPinned.toggle()
        default:
            // The number row, 1 to 6.
            guard let n = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5][Int(code)], ask == nil, !command else { return false }
            resource = Resource.allCases[n]
        }
        return true
    }

    private func choose(_ step: Int) {
        let ids = drill == nil ? (isRestPage ? restRows : columns).map(\.id) : rows.filter { $0.key != nil }.map(\.id)
        guard !ids.isEmpty else { return }
        let i = chosen.flatMap(ids.firstIndex).map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        chosen = ids[min(max(i, 0), ids.count - 1)]
    }

    /// "Simulator" covers every phone. It was one group before each phone had its own.
    func isIgnored(_ app: AppIdentity) -> Bool { settings.ignored[app.id] != nil || (app.simulatedDevice != nil && settings.ignored["Simulator"] != nil) }
    func toggleIgnore(_ app: AppIdentity) {
        if isIgnored(app) {
            settings.ignored[app.id] = nil
            if app.simulatedDevice != nil { settings.ignored["Simulator"] = nil }
        } else { settings.ignored[app.id] = app.name }
    }

    // MARK: Simulated phones

    private static let developerFolder = Simulators.developerFolder(xcode: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode"))
    private func launcher(_ app: AppIdentity) -> ProcessKey? { snapshot?.apps.first { $0.app == app }?.processes.first { $0.name == "launchd_sim" }?.key }
    /// Xcode's two apps that show simulated phones. With neither open, there is no window to see.
    private var phonesHaveWindows: Bool {
        ["com.apple.iphonesimulator", "com.apple.dt.Devices"].contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    // MARK: Quitting

    static func bundleID(_ app: AppIdentity) -> String { app.id == "Simulator" ? "com.apple.iphonesimulator" : app.id }
    static func isProtected(_ app: AppIdentity) -> Bool { app == .macOS || app.id == "com.apple.finder" || app.id == Guide.ownID }
    private static func running(_ app: AppIdentity) -> [NSRunningApplication] {
        isProtected(app) ? [] : NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(app)).filter { $0.processIdentifier != getpid() }
    }
    func canQuit(_ app: AppIdentity) -> Bool { app.simulatedDevice == nil ? !Self.running(app).isEmpty : Self.developerFolder != nil && launcher(app) != nil }
    func canStop(_ r: ProcessRow) -> Bool { r.key != nil && r.intro.ifStopped != nil && drill.map(Self.isProtected) == false }

    func askToQuit(_ app: AppIdentity) { if canQuit(app) { ask = .quit(app) } }

    /// What the creature says while a question is being asked: who, on what scene, and what would be lost.
    var warning: (id: String, scene: Scene, says: String)? {
        switch ask {
        case .quit(let a) where a.simulatedDevice != nil: (a.id, .boss, "If you shut me down, the apps running on me close. My installed apps and saved data stay.")
        case .wait(let r): (r.id, r.intro.scene, "I may stay open for days. Until I close, your Mac won't sleep by itself.")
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
        case .wait(let r): wait(for: r)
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

    /// Quitting an app can bring it, or the next app, to the front. That isn't the person moving on.
    func causedSwitch(to id: String?) -> Bool {
        if let c = closing { if c.stage == .waiting { return true }; if case .app(let a) = c.target, let id, Self.bundleID(a) == id { return true } }
        return burst.map { $0.at.timeIntervalSinceNow > -2 } ?? false
    }

    func dismissClosing() { watching?.cancel(); closing = nil; arrange() }

    private func close(_ target: Closing.Target, force: Bool) {
        watching?.cancel()
        closing = Closing(target: target)
        gain = nil; leaving = nil
        if case .app(let a) = target, let s = snapshot { leaving = (s.apps.first { $0.app == a }?.usage.memory ?? 0, s.total.memory) }
        if case .app(let a) = target, let device = a.simulatedDevice { return shutDown(a, device) }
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

    private func shutDown(_ app: AppIdentity, _ device: String) {
        guard let folder = Self.developerFolder, let key = launcher(app) else { closing?.stage = .refused; return }
        watching = Task { [weak self] in
            async let accepted = Task.detached { Simulators.shutDown(device, developerFolder: folder) }.value
            let start = Date()
            while ProcessControl.isRunning(key), Date().timeIntervalSince(start) < 30 {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled else { return }
            if !ProcessControl.isRunning(key) { finished(.app(app)) } else { let ok = await accepted; if !Task.isCancelled { closing?.stage = ok ? .stuck : .refused } }
        }
    }

    private func finished(_ target: Closing.Target) {
        closing = nil; ask = nil; meeting = nil; chosen = nil
        switch target {
        case .app(let a):
            burst = Burst(id: a.id, at: .now)
            if let leaving { gain = Gain(app: a, used: leaving.memory, before: leaving.total, at: now) }
            leaving = nil
            if growing?.app == a { growing = nil }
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
            if a.simulatedDevice != nil { return (a.name, "Frees about \(formatBytes(snapshot?.apps.first { $0.app == a }?.usage.memory ?? 0)) of memory.") }
            return (a.name, n > 1 ? "\(n) processes will close." : "1 process will close.")
        case .stop(let r): return (r.intro.title, "Part of \(drill?.name ?? "an app"), process \(r.key?.pid ?? 0)")
        case .forceStop(let r): return (r.intro.title, "It ends at once. Unsaved work will be lost.")
        case .wait(let r): return (r.intro.title, "This may never finish by itself.")
        case .forceQuit(let a): return (a.name, "Unsaved work will be lost.")
        case nil: break
        }
        if let c = closing {
            if case .app(let a) = c.target, a.simulatedDevice != nil {
                return switch c.stage {
                case .waiting: ("Shutting down \(c.name)", "This can take a few seconds.")
                case .stuck: ("\(c.name) hasn't shut down", "Try again, or shut it down from Xcode.")
                case .refused: ("Couldn't shut down \(c.name)", "Apple's simulator tool didn't allow it.")
                }
            }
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
            return (drill.name, (n == 1 ? "1 process" : "\(n) processes") + (drill.simulatedDevice != nil && !phonesHaveWindows ? ", with no window open" : claudeCount) + (isIgnored(drill) ? ". Alerts are off" : "") + (growing.map { $0.app == drill ? ". " + Self.sentence($0) : "" } ?? ""))
        }
        if back > 0 {
            guard let past else { return ("No readings", "Loadlings wasn't watching \(back) min ago.") }
            guard let c = past.culprit else { return ("All was calm", "\(back) min ago") }
            return (Self.headline(c).replacingOccurrences(of: " is ", with: " was ").replacingOccurrences(of: " are ", with: " were "), "\(back) min ago")
        }
        if let gain { return ("\(gain.app.name) is gone", Self.sentence(gain)) }
        if isRestPage { return ("Other apps", restRows.count == 1 ? "1 smaller app" : "\(restRows.count) smaller apps") }
        return (headline, detail)
    }

    /// How many of the sessions in this app are working.
    private var claudeCount: String {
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
