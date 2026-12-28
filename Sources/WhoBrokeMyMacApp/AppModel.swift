import AppKit
import Darwin
import Observation
import WhoBrokeMyMacCore

/// Runs the engine away from the main thread, one reading at a time.
private final class Worker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "whobrokemymac.sampler", qos: .utility)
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
        /// `gone` lasts only as long as the burst.
        enum Stage { case waiting, stuck, refused, gone }
        var target: Target
        /// The creature that was asked, which stays on show until it has really gone.
        var actor: String, scene: Scene
        var stage = Stage.waiting
        var began = Date()
        var isPhone: Bool { if case .app(let a) = target { a.simulatedDevice != nil } else { false } }
        var isApp: Bool { if case .app = target { true } else { false } }
        var name: String { switch target { case .app(let a): a.name; case .process(let p): p.intro.title } }
    }
    /// Something worth a moment in the notch that isn't a problem.
    /// `app` is what opening the notch should then show.
    struct Notice: Equatable { var title: String, detail: String, actor: String, app: String? = nil, seconds = 5.0 }
    /// What came back when an app closed. `freed` is measured a few seconds later.
    struct Gain: Equatable { var app: AppIdentity, used: Double, before: Double, at: Double, freed: Double? = nil }
    struct Burst: Equatable { var id: String, at: Date }
    /// Something that was quit, watched for a minute in case it returns. `moment` is in the units processes are dated in.
    struct Departure { var target: Closing.Target, home: AppIdentity?, moment: UInt64, at: Double, program: Program? }
    struct Return: Equatable { var name: String, cause: String, home: AppIdentity?, at: Double }

    private(set) var state = NotchState.asleep
    var snapshot: Snapshot?
    private(set) var culprit: Culprit?
    private(set) var isSustained = false
    private(set) var columns: [Column] = []
    var history = History()
    var resource = Resource.cpu { didSet { if resource != oldValue { order = []; rowOrder = []; restOrder = []; restHidden = nil; arrange() } } }
    var layout: NotchLayout
    let settings: Settings
    let awake = KeepAwake()
    private(set) var notice: Notice?
    /// The other notch app, while asking whether to share the notch with it.
    var sharingWith: String?
    @ObservationIgnored var onShare: (Sharing) -> Void = { _ in }
    /// What could be waited for, for the Keep awake page.
    var jobs: [RunningJob] = []
    /// The Keep awake page is on show.
    var isAwakePage = false
    /// The list of apps too small for a column. An app opened from it goes back to it.
    private(set) var isRestPage = false
    private(set) var restRows: [Column] = []
    private(set) var restUsage = Usage()
    @ObservationIgnored private var restOrder: [String] = []
    /// The apps that had columns on the way in. Fixed, so nothing jumps in or out of the list.
    @ObservationIgnored private var restHidden: Set<String>?
    var gain: Gain?
    /// Keeps the panel open while other apps are used. Ends when the panel closes.
    var isPinned = false { didSet { if isPinned != oldValue { onPin() } } }
    @ObservationIgnored var onPin: () -> Void = {}
    @ObservationIgnored var leaving: (memory: Double, total: Double)?
    var growing: Growth?
    @ObservationIgnored private var growth = GrowthWatch()
    @ObservationIgnored private var growthMinute = 0

    /// The app being looked inside, the process introducing itself, and the question being asked.
    var drill: AppIdentity?
    var rows: [ProcessRow] = []
    var meeting: ProcessRow?
    private(set) var facts: String?
    /// The side the next creature slides in from: 1 is the right.
    private(set) var way = 0.0
    var ask: Ask? { didSet { if ask != oldValue { asked = .now } } }
    @ObservationIgnored var asked = Date.distantPast
    var closing: Closing?
    var burst: Burst?
    @ObservationIgnored var departure: Departure?
    /// What has just come back after being quit.
    var comeback: Return?
    /// The tests running on the phone that is about to be shut down.
    var phoneTest: PhoneTest?
    /// Minutes ago. Zero is now.
    var back = 0 { didSet { if back != oldValue { chosen = nil; arrange() } } }
    /// The creature picked out with the arrow keys.
    var chosen: String?

    @ObservationIgnored var onSurface: () -> Void = {}
    @ObservationIgnored var onReading: () -> Void = {}
    @ObservationIgnored var onDone: () -> Void = {}
    @ObservationIgnored var quitSelf: () -> Void = { NSApp.terminate(nil) }
    @ObservationIgnored private var engine = CulpritEngine()
    @ObservationIgnored private var claude = ClaudeWatch()
    @ObservationIgnored private var waitingNotices: [(notice: Notice, at: Date)] = []
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var rowOrder: [String] = []
    @ObservationIgnored var intros: [ProcessKey: (path: String, intro: Introduction)] = [:]
    @ObservationIgnored var claudeWait: (key: ProcessKey, wait: ClaudeWait)?
    @ObservationIgnored private var worker: Worker!
    @ObservationIgnored private var paused = false
    @ObservationIgnored var watching: Task<Void, Never>?

    init(layout: NotchLayout, settings: Settings) {
        self.layout = layout
        self.settings = settings
        worker = Worker { [weak self] s in Task { @MainActor in self?.receive(s) } }
        awake.onFinish = { [weak self] name in self?.tell(Notice(title: "\(name) finished", detail: self?.stayedAwake ?? "Your Mac can sleep again.", actor: Guide.ownID)) }
    }

    func start() { applyRate() }
    func pause(_ on: Bool) { if on != paused { paused = on; applyRate() } }

    /// Seconds, still counting while the Mac sleeps.
    var now: Double { clock() }
    /// Replaced in tests, to make an hour pass quickly.
    @ObservationIgnored var clock: () -> Double = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    func enter(_ new: NotchState) {
        let wasIdle = state == .asleep || state == .surfacing, about = notice?.app
        state = new
        if new != .surfacing && new != .peek { notice = nil }
        if new != .peek { sharingWith = nil }
        back = 0; drill = nil; meeting = nil; ask = nil; rows = []; intros = [:]; chosen = nil; isAwakePage = false; isRestPage = false; restRows = []
        if new != .open { isPinned = false }
        if gain?.freed != nil { gain = nil }
        if closing?.stage == .gone { dismissClosing() }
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
        followClaude(s)
        let surfaced = engine.update(s, at: now, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        culprit = engine.current
        isSustained = engine.isSustained
        history.add(s, at: now, culprit: isSustained ? culprit : nil)
        lookForComeback(s)
        weigh(s)
        if case .quit(let a) = ask { phoneTest = tests(on: a) }
        if Int(now / 60) != growthMinute { growthMinute = Int(now / 60); lookForGrowth() }
        if let g = growing, !s.apps.contains(where: { $0.app == g.app }) { growing = nil }
        arrange()
        findJobs()
        onReading()
        let stopped = claude.update(s.claude, at: now)
        if settings.tellsAboutClaude { waitingNotices += stopped.map { (Self.notice($0), .now) } }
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

    func tell(_ n: Notice) {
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

    /// How much of the bar `value` fills, from 0 to 1. Safe before there is anything to measure against.
    nonisolated static func fill(_ value: Double, of capacity: Double) -> Double {
        value > 0 && capacity > 0 ? min(1, value / capacity) : 0
    }

    func arrange() {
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
        if let known = intros[p.key], known.path == p.path { return known.intro }
        let i = introduce(p.key, path: p.path, app)
        intros[p.key] = (p.path, i)
        return i
    }
    private func introduce(_ key: ProcessKey, path: String, _ app: AppIdentity) -> Introduction {
        let main = NSRunningApplication(processIdentifier: key.pid)?.bundleIdentifier == Self.bundleID(app)
        return Guide.introduce(.read(key, path: path), app: app, isMain: main)
    }

    /// The process as it is this moment, because it may have turned into another program since the last reading. A warning must describe what would really stop.
    func upToDate(_ r: ProcessRow) -> ProcessRow {
        guard let key = r.key, let drill, session(r) == nil, let path = ProcessControl.path(key) else { return r }
        var r = r
        r.path = path; r.intro = introduce(key, path: path, drill)
        intros[key] = (path, r.intro)
        return r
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
        if ask != nil { ask = nil } else if isAwakePage { isAwakePage = false }
        else if let c = closing { if c.stage == .waiting { return false }; dismissClosing() }
        else if meeting != nil { meeting = nil } else if drill != nil { drill = nil; rows = [] }
        else if isRestPage { isRestPage = false; restRows = [] }
        else if back > 0 { back = 0 } else { return false }
        chosen = nil
        return true
    }

    /// Returns false for keys WhoBrokeMyMac has no use for.
    func press(_ code: UInt16, shift: Bool = false, command: Bool = false) -> Bool {
        if isAwakePage, code != 53 { return false }
        switch code {
        case 53: if !goBack() { onDone() }
        case 36, 76:
            if ask != nil { answerYes() } else if closing != nil { return true }
            else if meeting == nil, let id = chosen { if drill == nil { look(inside: id) } else if let r = rows.first(where: { $0.id == id }) { meet(r) } }
            else { return false }
        case 123, 124:
            let step = code == 124 ? 1 : -1
            if ask != nil || closing != nil { return true }
            if let m = meeting {
                let line = lineUp, i = (line.firstIndex { $0.id == m.id } ?? 0) + step
                if line.indices.contains(i) { meet(line[i]) }
            } else if shift, drill == nil, !isRestPage { back = min(History.length - 1, max(0, back - step)) }
            else { choose(step) }
        case 125, 126:
            if meeting == nil, ask == nil, closing == nil, drill != nil || isRestPage { choose(code == 125 ? 1 : -1) } else { return false }
        case 51 where command:
            if ask != nil || closing != nil { return true }
            if let m = meeting { askToStop(m) } else if let drill, canQuit(drill) { askToQuit(drill) } else { return false }
        case 35:
            guard !command, ask == nil else { return false }
            isPinned.toggle()
        default:
            // The number row, 1 to 6.
            guard let n = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5][Int(code)], ask == nil, closing == nil, !command else { return false }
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
}
