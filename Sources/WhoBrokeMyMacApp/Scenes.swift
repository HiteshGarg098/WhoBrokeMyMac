import Foundation
import WhoBrokeMyMacCore

/// Acts out what a process does. Each scene fills a `w` by `h` box; `q` ignores anything outside it.
struct SceneArt {
    let w: Int, h: Int, t: Double
    let q: (Int, Int, UInt32) -> Void

    func draw(_ s: Scene) {
        switch s {
        case .page: page(); case .wave: wave(); case .boss: boss(); case .net: net(); case .build: build(); case .type: type()
        case .chat: chat(); case .draw: drawing(); case .plot: plot(); case .music: music(); case .what: what(); case .beat: beat(); case .store: store()
        case .cup: cup(hot: false); case .brew: cup(hot: true)
        }
    }
    private func wrap(_ v: Double, _ m: Int) -> Double { let r = v.truncatingRemainder(dividingBy: Double(m)); return r < 0 ? r + Double(m) : r }

    private func frame() {
        for x in 0..<w { q(x, 0, Lamp.lit); q(x, h - 1, Lamp.lit); q(x, 4, Lamp.mid) }
        for y in 0..<h { q(0, y, Lamp.lit); q(w - 1, y, Lamp.lit) }
        for x in [2, 4, 6] { q(x, 2, Lamp.lit) }
    }
    private func cup(hot: Bool) {
        let cw = w * 5 / 8, x0 = (w - cw) / 2 - 3, top = hot ? h * 2 / 5 : h / 2, base = h - 4
        for y in top..<base {
            let inset = max(0, y - base + 4)
            for x in inset..<(cw - inset) {
                let edge = x == inset || x == cw - inset - 1 || y == base - 1 || y == top
                if edge { q(x0 + x, y, Lamp.lit) } else if y > top + 2, (x + y) % 2 == 0 { q(x0 + x, y, hot ? Lamp.mid : Lamp.faint) }
            }
        }
        for y in (top + 3)..<max(top + 4, base - 4) { for x in 0..<6 where x > 3 || y < top + 5 || y > base - 7 { q(x0 + cw + x, y, Lamp.lit) } }
        for x in 0..<(cw + 8) { q(x0 - 4 + x, h - 2, Lamp.lit) }
        guard hot else { return }
        for n in 0..<3 { for y in 1..<max(2, top - 1) {
            let x = Double(x0 + cw * (n + 1) / 4) + sin(Double(y) * 0.7 + t * 3 + Double(n) * 2) * 1.6
            if noise(y + Int(t * 5), n) > 0.18 { q(Int(x.rounded()), y, y < top / 2 ? Lamp.dim : Lamp.mid) }
        } }
    }
    private func page() {
        frame()
        let o = Int(t * 4)
        for y in stride(from: 6, to: h - 2, by: 1) {
            let n = y + o, picture = n % 12 < 5
            if n % 3 == 2 { continue }
            let l = picture ? w - 6 : Int(Double(w - 6) * (0.4 + 0.6 * noise(n / 3, 2)))
            for x in 3..<(3 + max(l, 0)) where !picture || (x + n) % 2 == 0 { q(x, y, Lamp.mid) }
        }
    }
    private func wave() {
        frame()
        for x in 2..<(w - 2) {
            let y0 = Double(h + 5) / 2 + sin(Double(x) * 0.28 + t * 4) * Double(h - 9) * 0.3
            for y in max(6, Int(y0.rounded(.up)))..<max(7, h - 2) where Double(y) >= y0 {
                if Double(y) - y0 < 1 { q(x, y, Lamp.lit) } else if (x + y) % 2 == 1 { q(x, y, Lamp.mid) }
            }
        }
    }
    private func boss() {
        let cw = (w - 2) / 3, ch = (h - 2) / 2, on = Int(t * 2) % 6
        for n in 0..<6 {
            let X = n % 3 * (cw + 1), Y = n > 2 ? ch + 2 : 0, a = n == on || n == (on + 2) % 6
            for x in 0..<cw { for y in 0..<ch {
                if x == 0 || y == 0 || x == cw - 1 || y == ch - 1 || y == 2 { q(X + x, Y + y, a ? Lamp.lit : Lamp.dim) }
                else if a, y > 3, y < ch - 2, x > 1, x < cw - 2, y % 2 == 1 { q(X + x, Y + y, Lamp.mid) }
            } }
        }
    }
    private func net() {
        for l in 0..<max(1, (h + 1) / 4) {
            let d = l % 2 == 1 ? 1 : -1, y = l * 4 + 1
            for x in stride(from: 0, to: w, by: 3) { q(x, y, Lamp.faint) }
            for n in 0..<3 {
                let x = Int(wrap(Double(d) * t * Double(12 + l * 3) + Double(n * w) / 3 + Double(l * 7), w))
                for k in 0..<4 { for j in -1...1 where k > 0 || j == 0 { q(x - d * k, y + j, k < 2 ? Lamp.lit : Lamp.mid) } }
            }
        }
    }
    private func build() {
        let per = max(1, w / 6), total = per * (h / 3), n = Int(t * 7) % (total + 8)
        for i in 0..<min(n, total) {
            let row = i / per, X = i % per * 6 + row % 2 * 2, Y = h - 3 - row * 3
            for x in 0..<5 { for y in 0..<2 { q(X + x, Y + y, i == n - 1 ? Lamp.lit : Lamp.mid) } }
        }
    }
    private func type() {
        frame()
        let c = Int(t * 9), lines = (h - 8) / 3, len = max(1, w - 12), row = c / len
        for l in 0..<max(0, lines) {
            let r = row - lines + 1 + l, y = 6 + l * 3, last = l == lines - 1, n = last ? c % len : Int(Double(len) * (0.35 + 0.6 * noise(r, 4)))
            q(2, y, Lamp.lit); q(3, y + 1, Lamp.lit)
            for x in 0..<n where noise(r, x) > 0.22 { q(6 + x, y + 1, Lamp.mid) }
            if last, wrap(t * 3, 1) < 0.6 { for (x, z) in [(7, 0), (7, 1), (8, 0), (8, 1)] { q(x + n, y + z, Lamp.lit) } }
        }
    }
    private func chat() {
        for i in 0..<min(Int(t * 1.3) % 5 + 1, h / 6) {
            let l = Int(Double(w) * (0.45 + 0.25 * noise(i, 9))), X = i % 2 == 1 ? w - l : 0, Y = i * 6
            for x in 0..<l { for y in 0..<5 {
                let side = x == 0 || x == l - 1, end = y == 0 || y == 4
                if side != end { q(X + x, Y + y, Lamp.lit) } else if y == 2, x > 1, x < l - 2 { q(X + x, Y + y, Lamp.mid) }
            } }
        }
    }
    private func drawing() {
        let m = wrap(t * 0.35, 1) * 1.25, a = Int(Double(w) * 0.45), b = h - 5
        var box: [(Int, Int)] = (0..<a).map { ($0, 0) }
        box += (1..<b).map { (a - 1, $0) }; box += (0..<(a - 1)).reversed().map { ($0, b - 1) }; box += (1..<(b - 1)).reversed().map { (0, $0) }
        for (i, p) in box.enumerated() where Double(i) / Double(box.count) < m { q(p.0, p.1, Lamp.mid) }
        let r = min(Double(h) / 2 - 1, Double(w) * 0.27)
        func ring(_ i: Int) -> (Int, Int) { let u = Double(i) / 80 * 2 * .pi; return (Int(Double(w) - r - 1 + cos(u) * r), Int(Double(h) / 2 + sin(u) * r)) }
        for i in 0..<80 where Double(i) / 80 < m { let p = ring(i); q(p.0, p.1, Lamp.lit) }
        if m < 1 { let e = ring(min(79, Int(m * 80))); for (x, y) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-2, 0), (2, 0), (0, 2), (0, -2)] { q(e.0 + x, e.1 + y, Lamp.lit) } }
    }
    private func plot() {
        for y in 0..<h { q(0, y, Lamp.mid) }
        for x in 0..<w { q(x, h - 1, Lamp.mid) }
        let n = Int(wrap(t * 0.2, 1) * 1.2 * Double(w))
        for x in 2..<max(3, min(w, n)) {
            let y = Int(1 + Double(h - 5) * (1 - exp(-Double(x) / Double(w) * 3.4)) + (noise(x, 1) - 0.5) * 3)
            q(x, y, Lamp.lit); q(x, y + 1, Lamp.lit)
        }
    }
    private func music() {
        for i in 0..<max(1, (w + 1) / 4) {
            let l = Int(2 + Double(h - 3) * abs(sin(t * (1.6 + noise(i, 1) * 2.4) + Double(i))) * (0.5 + 0.5 * noise(i, 2)))
            for y in 0..<l { for x in 0..<3 { q(i * 4 + x, h - 1 - y, y >= l - 2 ? Lamp.lit : Lamp.mid) } }
        }
    }
    private func what() {
        for x in 0..<w { for y in 0..<h where noise(x + Int(t * 4) % 1000, y) > 0.93 { q(x, y, Lamp.dim) } }
        let z = max(1, h / 8), X = (w - 6 * z) / 2
        for (y, line) in [".####.", "##..##", "....##", "...##.", "..##..", "......", "..##.."].enumerated() {
            for (x, c) in line.enumerated() where c == "#" { for i in 0..<z { for j in 0..<z { q(X + x * z + i, y * z + j, Lamp.lit) } } }
        }
    }
    private func beat() {
        var before: Int?
        for x in 0..<w {
            let u = wrap(Double(x) - t * 14, 22)
            let f = u < 2 ? -u * 4 : u < 4 ? -8 + (u - 2) * 7 : u < 6 ? 6 - (u - 4) * 3 : 0
            let y = Int((Double(h) / 2 + f * Double(h) / 18).rounded())
            for v in min(y, before ?? y)...max(y, before ?? y) { q(x, v, Lamp.lit) }
            before = y
        }
    }
    /// Drawers that slide open in turn as cards drop in.
    private func store() {
        let n = max(1, h / 7), on = Int(t * 0.9) % n, u = wrap(t * 0.9, 1)
        for i in 0..<n {
            let y = i * 7, out = i == on ? Int(sin(u * .pi) * 5) : 0, c = i == on ? Lamp.lit : Lamp.dim
            for x in 0..<(w - 6) { for z in 0..<6 where x == 0 || z == 0 || x == w - 7 || z == 5 { q(x + out, y + z, c) } }
            for x in -2...2 { q((w - 6) / 2 + x + out, y + 2, c); if x.magnitude == 2 { q((w - 6) / 2 + x + out, y + 3, c) } }
        }
    }
}
