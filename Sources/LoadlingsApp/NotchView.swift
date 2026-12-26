import LoadlingsCore
import SwiftUI

/// The black body. It flares into the screen edge beside a real notch, and is a plain pill elsewhere.
struct NotchShape: Shape {
    var flare: CGFloat, corner: CGFloat
    var animatableData: CGFloat { get { corner } set { corner = newValue } }

    func path(in r: CGRect) -> Path {
        if flare == 0 { return Path(roundedRect: r, cornerRadius: min(corner, r.height / 2), style: .continuous) }
        let l = r.minX + flare, rt = r.maxX - flare, c = min(corner, (r.height - flare) / 2 + 4)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: l, y: r.minY + flare), control: CGPoint(x: l, y: r.minY))
        p.addLine(to: CGPoint(x: l, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: l + c, y: r.maxY), control: CGPoint(x: l, y: r.maxY))
        p.addLine(to: CGPoint(x: rt - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: rt, y: r.maxY - c), control: CGPoint(x: rt, y: r.maxY))
        p.addLine(to: CGPoint(x: rt, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: rt, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    let model: AppModel
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let l = model.layout, state = model.state, size = l.size(state), side = l.isVirtual ? 0 : NotchLayout.flare
        ZStack(alignment: .top) {
            NotchShape(flare: side, corner: l.corner(state)).fill(.black)
            Group {
                switch state {
                case .asleep: Glow(strained: model.isSustained, still: still).frame(height: 7).frame(maxHeight: .infinity, alignment: .bottom)
                case .surfacing, .peek: MiniView(model: model, still: still).padding(.top, l.headroom)
                case .open: OpenView(model: model, still: still).padding(.top, l.headroom)
                }
            }
            .padding(.horizontal, side)
            .transition(.opacity.animation(.easeOut(duration: 0.18)))
        }
        .frame(width: size.width + side * 2, height: size.height)
        .clipShape(NotchShape(flare: side, corner: l.corner(state)))
        .contentShape(Rectangle())
        .onTapGesture { if state != .open { open() } }
        .accessibilityElement(children: state == .open ? .contain : .ignore)
        .accessibilityLabel(state == .open ? "Loadlings" : "Loadlings. \(model.headline). \(model.detail)")
        .accessibilityAddTraits(state == .open ? [] : .isButton)
        .accessibilityAction { if state != .open { open() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(still ? nil : .spring(duration: 0.36, bounce: 0.12), value: state)
        .environment(\.colorScheme, .dark)
    }
}

/// Breathes using Core Animation, which the window server runs, so an idle Loadlings draws nothing itself.
struct Glow: NSViewRepresentable {
    var strained: Bool, still: Bool

    func makeNSView(context: Context) -> GlowNSView { GlowNSView() }
    func updateNSView(_ v: GlowNSView, context: Context) { v.set(strained: strained, still: still) }

    final class GlowNSView: NSView {
        private let glow = CAGradientLayer()
        private var shown: [Bool]?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0); glow.endPoint = CGPoint(x: 1, y: 1)
            layer?.addSublayer(glow)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); glow.frame = bounds }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func set(strained: Bool, still: Bool) {
            guard shown != [strained, still] else { return }
            shown = [strained, still]
            let c = strained ? NSColor(red: 1, green: 0.176, blue: 0.176, alpha: 1) : NSColor(white: 0.95, alpha: 1)
            glow.colors = [c.cgColor, c.withAlphaComponent(0.45).cgColor, c.withAlphaComponent(0).cgColor]
            glow.locations = [0, 0.35, 1]
            glow.opacity = strained ? 0.95 : 0.4
            glow.removeAllAnimations()
            guard !still else { return }
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = glow.opacity; a.toValue = strained ? 0.5 : 0.18
            a.duration = strained ? 1.1 : 2.6
            a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
            glow.add(a, forKey: "breathe")
        }
    }
}

extension Font {
    /// Doto at its heaviest. It is a variable font, so the weight (900) and dot roundness (100) are set by axis code.
    static func dots(_ size: CGFloat) -> Font {
        let axes: [Int: Int] = [0x77676874: 900, 0x524F4E44: 100]
        let d = NSFontDescriptor(fontAttributes: [.family: "Doto", .variation: axes])
        return Font((NSFont(descriptor: d, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .black)) as CTFont)
    }
}

struct MiniView: View {
    let model: AppModel
    let still: Bool

    var body: some View {
        let hot = model.culprit != nil
        HStack(alignment: .top, spacing: 16) {
            Beat(still: still, every: hot ? 0.25 : 0.6) { n in
                Canvas { g, size in
                    var d = DotGrid(size)
                    d.creature(Creature(model.culprit?.app.id ?? "loadlings", angry: hot), x: (d.columns - 9) / 2, base: 9 - (hot && n % 2 == 1 ? 2 : 0),
                               color: hot ? Palette.red : Palette.lit, step: n % 2 == 1, blink: n % 7 == 6)
                    d.draw(g)
                }
            }
            .frame(width: 60, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.culprit?.app.name ?? model.headline).font(.dots(24)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white)
                Text(model.detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                if model.state == .peek {
                    Text(model.overall).font(.system(size: 12)).foregroundStyle(Palette.soft).padding(.top, 3)
                }
            }
            .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.top, 12)
    }
}

/// Steps a counter for simple creature movement. Holds still under Reduce Motion.
struct Beat<Content: View>: View {
    var still: Bool, every: Double
    @ViewBuilder var content: (Int) -> Content

    var body: some View {
        if still { content(0) } else {
            TimelineView(.periodic(from: .now, by: every)) { t in content(Int(t.date.timeIntervalSinceReferenceDate / every)) }
        }
    }
}

struct OpenView: View {
    @Bindable var model: AppModel
    let still: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.headline).font(.dots(26)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            Text(model.detail).font(.system(size: 14)).foregroundStyle(Palette.soft).padding(.top, 2)
            HStack {
                Text("Whole Mac").fontWeight(.semibold)
                Spacer()
                Text(model.overallForResource)
            }
            .font(.system(size: 13)).foregroundStyle(.white).padding(.top, 18)
            bar.frame(height: 15).padding(.top, 5).accessibilityHidden(true)
            columns.frame(height: 234).padding(.top, 14)
            resources.padding(.top, 14)
        }
        .monospacedDigit()
        .padding(.horizontal, 26).padding(.top, 12)
    }

    private var bar: some View {
        Canvas { g, size in
            var d = DotGrid(size)
            for x in 0..<d.columns { for y in 0..<d.rows { d.set(x, y, Palette.offBar) } }
            var lit = DotGrid(size), run = 0.0
            let total = model.snapshot?.total[model.resource] ?? 0, sum = max(model.columns.reduce(0) { $0 + $1.value }, .leastNonzeroMagnitude)
            for (n, c) in model.columns.sorted(by: { $0.value > $1.value }).enumerated() {
                let from = Int((run / model.capacity * Double(d.columns)).rounded())
                run += c.value * min(1, total / sum)
                let to = Int((run / model.capacity * Double(d.columns)).rounded())
                for x in from..<max(from, to) { for y in 0..<d.rows { lit.set(x, y, c.isHot ? Palette.red : n % 2 == 0 ? Palette.lit : Palette.alt) } }
            }
            d.draw(g); lit.draw(g)
        }
    }

    @ViewBuilder private var columns: some View {
        if model.columns.isEmpty {
            Text(model.snapshot?.unavailable.contains(model.resource) == true ? "macOS isn't sharing this reading right now." : "Nothing is using \(model.resource.title.lowercased()) right now.")
                .font(.system(size: 14)).foregroundStyle(Palette.soft).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Beat(still: still, every: 0.25) { n in Canvas { g, size in draw(g, size, n) } }.accessibilityHidden(true)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(model.columns) { c in
                        VStack(spacing: 1) {
                            Text(c.name).fontWeight(.semibold).lineLimit(1).truncationMode(.tail)
                            Text(model.resource.format(c.value)).foregroundStyle(c.isHot ? Palette.red : Palette.soft)
                        }
                        .font(.system(size: 11.5)).foregroundStyle(c.isHot ? Palette.red : .white)
                        .padding(.horizontal, 2).frame(maxWidth: .infinity)
                        .help(c.name)
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(height: 30)
            }
        }
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize, _ n: Int) {
        var back = DotGrid(size), d = DotGrid(size)
        for x in 0..<back.columns { for y in 0..<back.rows { back.set(x, y, Palette.off) } }
        let slot = Double(d.columns) / Double(model.columns.count), w = min(13, Int(slot) - 2)
        for (i, c) in model.columns.enumerated() {
            let x0 = Int((Double(i) * slot + (slot - Double(w)) / 2).rounded())
            let h = max(1, Int((c.share.squareRoot() * Double(d.rows - 10)).rounded()))
            for y in 0..<h { for x in 0..<w {
                let edge = y == h - 1 || x == 0 || x == w - 1
                if edge || (x + y) % 3 == 0 { d.set(x0 + x, d.rows - 1 - y, edge ? (c.isHot ? Palette.red : Palette.lit) : (c.isHot ? Palette.midRed : Palette.mid)) }
            } }
            let phase = n + i * 3, busy = c.isHot || c.share > 0.25
            d.creature(Creature(c.id, angry: c.isHot), x: x0 + (w - 9) / 2, base: d.rows - h - (c.isHot && n % 2 == 1 ? 2 : 0),
                       color: c.isHot ? Palette.red : Palette.lit, step: (busy ? phase : phase / 4) % 2 == 1, blink: phase % 17 == 0)
        }
        back.draw(g); d.draw(g)
    }

    private var resources: some View {
        HStack(spacing: 6) {
            ForEach(Resource.allCases, id: \.self) { r in
                let on = model.resource == r
                Button { model.resource = r } label: {
                    VStack(spacing: 1) {
                        Text(r.title).font(.system(size: 12, weight: .semibold))
                        Text(value(r)).font(.system(size: 11)).opacity(0.75)
                    }
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .foregroundStyle(on ? .black : .white)
                    .background(on ? Palette.lit : Color(white: 0.13), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func value(_ r: Resource) -> String {
        guard let s = model.snapshot else { return "" }
        return s.unavailable.contains(r) ? "n/a" : r.format(s.total[r])
    }
}
