import WhoBrokeMyMacCore
import Foundation

/// Keep awake, as the panel offers it.
extension AppModel {
    func showAwake() { isAwakePage = true; back = 0; chosen = nil; findJobs() }
    func findJobs() { if isAwakePage, let snapshot { jobs = RunningJob.find(in: snapshot) } }
    func keepAwake(for j: RunningJob) { awake.start(until: KeepAwake.Job(key: j.key, name: j.title), screen: settings.awakeScreen) }
    /// Short enough for the notch.
    var stayedAwake: String? {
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
    func session(_ r: ProcessRow) -> ClaudeSession? { snapshot?.claude.first { $0.key == r.key } }

    /// Starts at once for jobs that end by themselves, and asks first about anything that may stay open.
    func askToWait(for r: ProcessRow) {
        guard canWait(for: r) else { return }
        if r.intro.isJob || session(r) != nil { wait(for: r) } else { ask = .wait(r) }
    }
    func wait(for r: ProcessRow) {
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

    /// Lets go when the session being waited for stops working.
    func followClaude(_ s: Snapshot) {
        guard let job = awake.job, job.isClaude else { claudeWait = nil; return }
        if claudeWait?.key != job.key { claudeWait = (job.key, ClaudeWait(at: now)) }
        if claudeWait?.wait.isOver(s.claude.first { $0.key == job.key }?.status, at: now) == true { awake.finish() }
    }
}
