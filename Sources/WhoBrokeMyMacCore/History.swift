/// The last hour, one entry a minute. Kept in memory only and never written to disk.
public struct History: Sendable {
    public struct Moment: Sendable {
        /// Averages over the minute.
        public fileprivate(set) var total = Usage()
        public fileprivate(set) var apps: [AppIdentity: Usage] = [:]
        /// The highest reading in the minute.
        public fileprivate(set) var peak = Usage()
        /// A lasting problem during this minute, if there was one.
        public fileprivate(set) var culprit: Culprit?
        fileprivate var seconds = 0.0
    }

    public static let length = 60
    private var minutes: [Int: Moment] = [:]

    public init() {}

    /// `now` is a steady clock in seconds that keeps counting while the Mac sleeps.
    public mutating func add(_ s: Snapshot, at now: Double, culprit: Culprit?) {
        let minute = Int(now / 60)
        var m = minutes[minute] ?? Moment()
        // Weight by length, because readings come more often while the panel is open.
        let weight = s.seconds / (m.seconds + s.seconds)
        func blend(_ a: Usage, _ b: Usage) -> Usage {
            var u = Usage()
            for r in Resource.allCases { u[r] = a[r] + (b[r] - a[r]) * weight }
            return u
        }
        m.total = blend(m.total, s.total)
        let latest = Dictionary(s.apps.map { ($0.app, $0.usage) }, uniquingKeysWith: { a, _ in a })
        for app in Set(m.apps.keys).union(latest.keys) { m.apps[app] = blend(m.apps[app] ?? Usage(), latest[app] ?? Usage()) }
        for r in Resource.allCases { m.peak[r] = max(m.peak[r], s.total[r]) }
        m.culprit = culprit ?? m.culprit
        m.seconds += s.seconds
        minutes[minute] = m
        minutes = minutes.filter { $0.key >= minute - Self.length }
    }

    /// Nil when WhoBrokeMyMac wasn't reading then, for example while the Mac slept.
    public func moment(minutesAgo n: Int, at now: Double) -> Moment? { minutes[Int(now / 60) - n] }

    public func peak(_ r: Resource) -> Double { minutes.values.map { $0.peak[r] }.max() ?? 0 }
}
