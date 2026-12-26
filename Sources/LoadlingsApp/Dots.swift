import AppKit
import SwiftUI

enum Palette {
    static let lit = Color(red: 0.949, green: 0.949, blue: 0.949)
    static let red = Color(red: 1, green: 0.176, blue: 0.176)
    static let soft = Color(white: 0.647)
}

/// The dot display's few colours, as pixels.
enum Lamp {
    static let lit: UInt32 = 0xFFF2F2F2, mid: UInt32 = 0xFF8D8D8D, alt: UInt32 = 0xFF9A9A9A, dim: UInt32 = 0xFF5A5A5A, faint: UInt32 = 0xFF444444
    static let off: UInt32 = 0xFF1C1C1C, offBar: UInt32 = 0xFF262626
    static let red: UInt32 = 0xFF2D2DFF, midRed: UInt32 = 0xFF1818B0 // blue, green, red from the left
}

/// One pixel per dot.
struct Dots {
    static let pitch: CGFloat = 5
    let columns: Int, rows: Int
    private(set) var pixels: [UInt32]

    init(columns: Int, rows: Int) {
        self.columns = columns; self.rows = rows
        pixels = Array(repeating: 0xFF000000, count: columns * rows)
    }

    mutating func set(_ x: Int, _ y: Int, _ c: UInt32) {
        guard x >= 0, y >= 0, x < columns, y < rows else { return }
        pixels[y * columns + x] = c
    }

    mutating func fill(_ c: UInt32) { for i in pixels.indices { pixels[i] = c } }

    /// `base` is the row just below its feet.
    mutating func creature(_ who: Creature, x x0: Int, base: Int, color: UInt32, step: Bool = false, blink: Bool = false, scale z: Int = 1) {
        for y in 0..<7 { for x in 0..<9 where who.isLit(x, y, step: step, blink: blink) {
            for i in 0..<z { for j in 0..<z { set(x0 + x * z + i, base + (y - 7) * z + j, color) } }
        } }
    }

    var image: CGImage? {
        pixels.withUnsafeBytes { raw in
            CGContext(data: UnsafeMutableRawPointer(mutating: raw.baseAddress!), width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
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
}

func noise(_ a: Int, _ b: Int) -> Double {
    let s = sin(Double(a) * 127.1 + Double(b) * 311.7) * 43758.5453
    return s - s.rounded(.down)
}

/// Shows `Dots` cheaply. A tiny picture is enlarged by the window server beneath a fixed black sheet with round holes,
/// so a frame costs one small image however large the display is.
struct DotDisplay: NSViewRepresentable {
    /// Frames per second. Zero draws only when something changes.
    var rate: Double = 0
    /// Receives the time in seconds since the last frame, or nil when it should settle at once.
    var paint: @MainActor (inout Dots, Double?) -> Void

    func makeNSView(context: Context) -> DotView { DotView() }
    func updateNSView(_ v: DotView, context: Context) { v.paint = paint; v.rate = rate; v.refresh() }
}

final class DotView: NSView {
    var paint: @MainActor (inout Dots, Double?) -> Void = { _, _ in }
    var rate = 0.0 { didSet { if rate != oldValue { restart() } } }
    private let picture = CALayer(), sheet = CALayer()
    private var link: CADisplayLink?
    private var last = 0.0
    private(set) var shown: CGImage?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.magnificationFilter = .nearest
        for l in [picture, sheet] { l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]; layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restart() }

    private func restart() {
        link?.invalidate(); link = nil
        guard rate > 0, window != nil else { return }
        last = 0
        link = displayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: Float(rate), preferred: Float(rate))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ l: CADisplayLink) {
        // A display may only offer rates above the one asked for.
        guard l.timestamp - last > 0.75 / rate else { return }
        draw(elapsed: last == 0 ? 1 / rate : min(l.timestamp - last, 0.1))
        last = l.timestamp
    }

    func refresh() { if rate == 0 || shown == nil { draw(elapsed: nil) } }

    private func draw(elapsed: Double?) {
        let columns = Int(bounds.width / Dots.pitch), rows = Int(bounds.height / Dots.pitch)
        guard columns > 0, rows > 0 else { return }
        var d = Dots(columns: columns, rows: rows)
        paint(&d, elapsed)
        shown = d.image
        let size = CGSize(width: CGFloat(columns) * Dots.pitch, height: CGFloat(rows) * Dots.pitch)
        let frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        if sheet.frame != frame {
            picture.frame = frame; sheet.frame = frame
            sheet.contents = Self.holes(columns, rows)
        }
        picture.contents = shown
    }

    private static func holes(_ columns: Int, _ rows: Int) -> CGImage? {
        let p = 10 // two pixels to the point
        guard let g = CGContext(data: nil, width: columns * p, height: rows * p, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.fill(CGRect(x: 0, y: 0, width: columns * p, height: rows * p))
        g.setBlendMode(.clear)
        for y in 0..<rows { for x in 0..<columns { g.fillEllipse(in: CGRect(x: Double(x * p) + 0.6, y: Double(y * p) + 0.6, width: 8.8, height: 8.8)) } }
        return g.makeImage()
    }
}
