/// An app whose memory has climbed steadily, which is how a leak looks from outside.
public struct Growth: Sendable, Equatable {
    public var app: AppIdentity
    public var from: Double, to: Double
    public var minutes: Int
}

/// Looks for steady growth in the last hour. Opening a big file is one jump, so it doesn't count.
public struct GrowthWatch: Sendable {
    public struct Limits: Sendable {
        /// The least growth worth mentioning, in bytes and as a multiple of the start.
        public var bytes = 1_073_741_824.0, times = 1.5
        /// Averages over this many minutes, and how many of them in a row are needed.
        public var window = 5, windows = 6
        public init() {}
    }
    public var limits: Limits
    /// The app growing the most right now.
    public private(set) var current: Growth?
    private var told: [String: Double] = [:]

    public init(limits: Limits = Limits()) { self.limits = limits }

    /// Feed once a minute. Returns growth that hasn't been mentioned, or has become much worse since.
    public mutating func update(_ h: History, at now: Double, ignored: Set<String> = []) -> Growth? {
        let latest = h.moment(minutesAgo: 1, at: now)?.apps ?? [:]
        // A big drop means it was restarted or let go of the memory, so later growth is news again.
        for (app, u) in latest { if let t = told[app.id], u.memory < t / 2 { told[app.id] = nil } }
        current = latest.filter { $0.key != .macOS && !ignored.contains($0.key.id) && $0.value.memory >= limits.bytes }
            .compactMap { growth(of: $0.key, in: h, at: now, latest: $0.value.memory) }.max { $0.to - $0.from < $1.to - $1.from }
        guard let g = current else { return nil }
        if let t = told[g.app.id], g.to < t * 1.5 { return nil }
        told[g.app.id] = g.to
        return g
    }

    private func growth(of app: AppIdentity, in h: History, at now: Double, latest: Double) -> Growth? {
        // Newest first, up to the first gap. The current minute isn't finished, so it is left out.
        var averages: [Double] = []
        for w in 0..<(History.length / limits.window) {
            let v = (1...limits.window).compactMap { h.moment(minutesAgo: w * limits.window + $0, at: now)?.apps[app]?.memory }.filter { $0 > 0 }
            guard v.count * 2 > limits.window else { break }
            averages.append(v.reduce(0, +) / Double(v.count))
        }
        // The longest steady stretch that reaches the present.
        for n in stride(from: averages.count, through: limits.windows, by: -1) {
            let v = Array(averages.prefix(n).reversed()), gained = v[n - 1] - v[0], fair = gained / Double(n - 1) / 4
            guard gained >= limits.bytes, v[n - 1] >= v[0] * limits.times else { continue }
            let climbs = (1..<n).map { v[$0] - v[$0 - 1] >= fair }
            if climbs[n - 2], climbs.count(where: { $0 }) * 5 >= climbs.count * 4 {
                // The oldest block may be only partly filled, so count the minutes really seen.
                let seen = (1...n * limits.window).last { (h.moment(minutesAgo: $0, at: now)?.apps[app]?.memory ?? 0) > 0 }
                return Growth(app: app, from: v[0], to: latest, minutes: seen ?? n * limits.window)
            }
        }
        return nil
    }
}
