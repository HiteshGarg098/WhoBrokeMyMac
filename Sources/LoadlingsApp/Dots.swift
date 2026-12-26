import SwiftUI

enum Palette {
    static let lit = Color(red: 0.949, green: 0.949, blue: 0.949)
    static let mid = Color(white: 0.553), alt = Color(white: 0.604)
    static let off = Color(white: 0.11), offBar = Color(white: 0.149)
    static let red = Color(red: 1, green: 0.176, blue: 0.176), midRed = Color(red: 0.69, green: 0.094, blue: 0.094)
    static let soft = Color(white: 0.647)
}

/// Collects dots by colour on a fixed grid, then draws each colour in one go.
struct DotGrid {
    let pitch: CGFloat = 5
    let columns: Int, rows: Int
    private let origin: CGPoint
    private var paths: [Color: Path] = [:]

    init(_ size: CGSize) {
        columns = Int(size.width / 5); rows = Int(size.height / 5)
        origin = CGPoint(x: (size.width - CGFloat(columns) * 5) / 2, y: (size.height - CGFloat(rows) * 5) / 2)
    }

    mutating func set(_ x: Int, _ y: Int, _ c: Color) {
        guard x >= 0, y >= 0, x < columns, y < rows else { return }
        paths[c, default: Path()].addEllipse(in: CGRect(x: origin.x + CGFloat(x) * pitch + 0.3, y: origin.y + CGFloat(y) * pitch + 0.3, width: 4.4, height: 4.4))
    }

    func draw(_ g: GraphicsContext) { for (c, p) in paths { g.fill(p, with: .color(c)) } }

    /// `base` is the row just below its feet.
    mutating func creature(_ who: Creature, x x0: Int, base: Int, color: Color, step: Bool = false, blink: Bool = false, scale z: Int = 1) {
        for y in 0..<7 { for x in 0..<9 where who.isLit(x, y, step: step, blink: blink) {
            for i in 0..<z { for j in 0..<z { set(x0 + x * z + i, base + (y - 7) * z + j, color) } }
        } }
    }
}

/// A 9 by 7 mirrored pixel creature. The same app always gets the same one.
struct Creature {
    let seed: Int
    var angry = false

    init(_ id: String, angry: Bool = false) {
        // Swift's own hash changes on every launch, so use a fixed one.
        seed = Int(id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } % 997)
        self.angry = angry
    }

    func isLit(_ x: Int, _ y: Int, step: Bool, blink: Bool) -> Bool {
        let m = min(x, 8 - x)
        if (y == 2 || y == 3) && m == 2 { return blink && y == 2 }
        if angry && y == 4 && m > 2 { return false }
        switch y {
        case 0: return m == 1 + seed % 3
        case 6: return m == (step ? 1 : 2) || (m == 3 && seed % 2 == 1)
        case 1, 5: return m >= (noise(seed, y) > 0.6 ? 2 : 1)
        default: return m > 1 || noise(seed + 3, y * 9 + m) > 0.25
        }
    }

    private func noise(_ a: Int, _ b: Int) -> Double {
        let s = sin(Double(a) * 127.1 + Double(b) * 311.7) * 43758.5453
        return s - s.rounded(.down)
    }
}
