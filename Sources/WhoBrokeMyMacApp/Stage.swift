import Foundation
import WhoBrokeMyMacCore

/// One creature to draw.
struct Actor: Equatable {
    var id: String
    var share: Double
    var isHot: Bool
    /// 0 to 1. How hard it is working, which sets its speed.
    var activity: Double
    var isChosen = false
}

/// Remembers where everything was in the last frame, so columns ease and sparks fly.
@MainActor
final class Stage {
    private struct Spark { var x, y, vx, vy, life, full: Double; var color: UInt32 }
    private var clock = 0.0
    private var heights: [String: Double] = [:]
    private var places: [String: (x: Double, y: Double)] = [:]
    private var sparks: [Spark] = []
    private var burst: Date?
    /// Set by a burst, so the columns that follow ease in from where they were.
    private var settling = false
    private var met: (id: String, at: Double, way: Double)?

    /// Bursts a creature into dots once for each new event.
    private func explode(_ e: AppModel.Burst?, in d: Dots, _ dt: Double?) {
        guard let e, burst != e.at, dt != nil else { return }
        burst = e.at
        guard Date().timeIntervalSince(e.at) < 1.5 else { return }
        let p = places[e.id] ?? (Double(d.columns) / 2, Double(d.rows) / 2)
        for i in 0..<70 {
            let a = Double(i) * 2.4, v = 9 + 38 * noise(i, 3)
            sparks.append(Spark(x: p.x + cos(a) * 4 * noise(i, 7), y: p.y + sin(a) * 4 * noise(i, 6), vx: cos(a) * v, vy: sin(a) * v - 9,
                                life: 0.6 + noise(i, 5) * 0.8, full: 1, color: i % 4 == 0 ? Lamp.lit : Lamp.red))
        }
    }

    /// The large creature comes apart where it stands, each of its dots flying outwards.
    private func shatter(_ e: AppModel.Burst, _ c: Creature, x: Int, top: Int, scale z: Int, _ dt: Double?) {
        guard burst != e.at, dt != nil else { return }
        burst = e.at; settling = true
        let mx = 4.5 * Double(z), my = 3.5 * Double(z)
        var i = 0
        for y in 0..<7 { for x0 in 0..<9 where c.isLit(x0, y, step: false, blink: false) { for k in 0..<z * z {
            i += 1
            let px = Double(x0 * z + k % z), py = Double(y * z + k / z), dx = px - mx + 0.5, dy = py - my + 0.5
            let a = atan2(dy, dx) + (noise(i, 4) - 0.5) * 0.7, v = 14 + 46 * noise(i, 3)
            sparks.append(Spark(x: Double(x) + px, y: Double(top) + py, vx: cos(a) * v, vy: sin(a) * v - 12, life: 0.45 + noise(i, 5) * 0.7, full: 1,
                                color: i % 5 == 0 ? Lamp.lit : Lamp.red))
        } } }
    }

    private func advance(_ dt: Double?) { clock += dt ?? 0; if dt == nil { sparks = [] } }

    private func fly(_ d: inout Dots, _ dt: Double?) {
        guard let dt else { return }
        sparks = sparks.compactMap { s in
            var s = s
            s.life -= dt; s.vy += 34 * dt; s.x += s.vx * dt; s.y += s.vy * dt
            return s.life > 0 ? s : nil
        }
        for s in sparks { d.set(Int(s.x), Int(s.y), s.life < 0.15 ? Lamp.midRed : s.color) }
    }

    private func pose(_ a: Actor, _ i: Int) -> (step: Bool, blink: Bool, hop: Int) {
        let seed = Double(i) * 1.73, work = a.isHot ? 1 : a.activity
        return (Int(clock * (2 + work * 8)) % 2 == (i % 2), (clock * 0.7 + seed).truncatingRemainder(dividingBy: 4) < 0.14 && clock > 0,
                Int((abs(sin(clock * (1.6 + work * 7) + seed)) * (a.isHot ? 2 : 0.7)).rounded()))
    }

    func columns(_ d: inout Dots, _ actors: [Actor], burst: AppModel.Burst?, _ dt: Double?) {
        advance(dt)
        met = nil
        d.fill(Lamp.off)
        explode(burst, in: d, dt)
        guard !actors.isEmpty else { heights = [:]; fly(&d, dt); return }
        let slot = Double(d.columns) / Double(actors.count), w = min(13, max(9, Int(slot) - 2))
        let ids = Set(actors.map(\.id))
        heights = heights.filter { ids.contains($0.key) }
        for (i, a) in actors.enumerated() {
            let x0 = Int((Double(i) * slot + (slot - Double(w)) / 2).rounded())
            let goal = a.share.squareRoot() * Double(d.rows - 11)
            let level = dt == nil && settling ? heights[a.id] ?? 0 : dt.map { dt in let old = heights[a.id] ?? 0; return old + (goal - old) * (1 - exp(-dt * 7)) } ?? goal
            heights[a.id] = level
            let h = max(1, Int(level.rounded())), run = Int(clock * (a.isHot ? 9 : 2)), edgeColor = a.isHot ? Lamp.red : Lamp.lit
            for y in 0..<h { for x in 0..<w {
                let edge = y == h - 1 || x == 0 || x == w - 1
                if edge || (x + y + run) % 3 == 0 { d.set(x0 + x, d.rows - 1 - y, edge ? edgeColor : a.isHot ? Lamp.midRed : Lamp.mid) }
            } }
            let p = pose(a, i), feet = d.rows - h
            if a.isChosen { for x in 0..<w { d.set(x0 + x, max(0, feet - 11), Lamp.lit) } }
            d.creature(Creature(a.id, angry: a.isHot), x: x0 + (w - 9) / 2, base: feet - p.hop, color: edgeColor, step: p.step, blink: p.blink)
            places[a.id] = (Double(x0) + Double(w) / 2, Double(feet - 4))
            if a.isHot, let dt, sparks.count < 200, Double.random(in: 0..<1) < dt * 9 {
                sparks.append(Spark(x: Double(x0) + Double(w) * .random(in: 0..<1), y: Double(feet - 6), vx: .random(in: -9...9), vy: .random(in: -20 ... -10),
                                    life: 0.8, full: 0.8, color: Lamp.red))
            }
        }
        if dt != nil { settling = false }
        fly(&d, dt)
    }

    enum Eyes { case normal, wide, closed }

    /// One large creature standing on a picture of its job. `way` is the side it slides in from, or 0 to grow in place.
    /// `leaving` is when it was told to go, which makes it tremble harder and harder. With `burst` it has gone.
    func meet(_ d: inout Dots, _ a: Actor, scene: Scene, scared: Bool, way: Double, eyes: Eyes = .normal, leaving: Date? = nil, burst gone: AppModel.Burst? = nil, _ dt: Double?) {
        if met?.id != a.id { met = (a.id, clock, met == nil ? 0 : way) }
        advance(dt)
        d.fill(Lamp.off)
        let z = 3, w = d.columns - 10, x0 = (d.columns - w) / 2, top = 7 * z + 5, h = d.rows - top - 1
        let grow = dt == nil ? 1 : min(1, (clock - met!.at) / 0.26), ease = (1 - grow) * (1 - grow)
        // Its job sinks away after it.
        let after = gone.map { max(0, Date().timeIntervalSince($0.at) - 0.35) } ?? 0, sink = dt == nil ? 0 : Int((min(1, after / 0.6) * min(1, after / 0.6) * Double(h)).rounded())
        let rise = met!.way == 0 ? Int((ease * Double(h)).rounded()) + sink : 0, slide = Int((met!.way * ease * Double(d.columns)).rounded())
        var box = d
        SceneArt(w: w, h: h, t: clock) { x, y, c in
            if x >= 0, y >= 0, x < w, y < h { box.set(x0 + x + slide, top + 1 + y + rise, scared ? 0xFF4A4A4A : c) }
        }.draw(scene)
        d = box
        let mad = scared || a.isHot, p = pose(a, 0), fear = leaving.map { 1 + min(1.6, Date().timeIntervalSince($0) * 2) } ?? 1
        let shake = scared && dt != nil ? Int((sin(clock * 38) * fear).rounded()) : 0
        let cx = (d.columns - 9 * z) / 2 + slide + shake
        if let gone {
            shatter(gone, Creature(a.id, angry: mad), x: (d.columns - 9 * z) / 2, top: top - 7 * z, scale: z, dt)
            return fly(&d, dt)
        }
        d.creature(Creature(a.id, angry: mad), x: cx, base: top + rise - (scared ? 0 : p.hop), color: mad ? Lamp.red : Lamp.lit, step: p.step, blink: eyes == .closed || (eyes == .normal && p.blink), scale: z)
        if scared { for i in 0..<4 {
            let u = (clock * 1.6 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1), side = i % 2 == 1 ? 1.0 : -1.0
            d.set(Int(Double(cx) + 4.5 * Double(z) + side * (4.5 * Double(z) + 1 + u * 4)), Int(2 + u * 9), Lamp.lit)
        } }
    }

    /// The single creature in the small views.
    func mini(_ d: inout Dots, _ a: Actor, _ dt: Double?) {
        advance(dt)
        let p = pose(a, 0)
        d.creature(Creature(a.id, angry: a.isHot), x: (d.columns - 9) / 2, base: 9 - p.hop, color: a.isHot ? Lamp.red : Lamp.lit, step: p.step, blink: p.blink)
    }
}
