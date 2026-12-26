import WhoBrokeMyMacCore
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
    let showSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let l = model.layout, state = model.state, size = l.size(state), side = l.isVirtual ? 0 : NotchLayout.flare
        ZStack(alignment: .top) {
            NotchShape(flare: side, corner: l.corner(state)).fill(.black)
            Group {
                switch state {
                case .asleep:
                    ZStack {
                        Glow(strained: model.isSustained, still: still).frame(height: 7).frame(maxHeight: .infinity, alignment: .bottom)
                        // Still pictures, so this costs nothing while asleep.
                        if model.awake.isOn {
                            HStack {
                                DotArt(rows: DotArt.watcher, pitch: 2, color: Palette.lit)
                                Spacer()
                                DotArt(rows: DotArt.cup, pitch: 2, color: Palette.lit)
                            }
                            .padding(.horizontal, l.isVirtual ? 14 : 9).padding(.bottom, l.isVirtual ? 0 : NotchLayout.lip)
                        }
                    }
                case .surfacing, .peek: MiniView(model: model, still: still).padding(.top, l.headroom)
                case .open: OpenView(model: model, still: still, showSettings: showSettings).padding(.top, l.headroom)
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
        .accessibilityLabel(state == .open ? "WhoBrokeMyMac" : "WhoBrokeMyMac. \(model.headline). \(model.detail)" + (model.awake.isOn ? " Keeping your Mac awake \(model.awakeUntil)." : ""))
        .accessibilityAddTraits(state == .open ? [] : .isButton)
        .accessibilityAction { if state != .open { open() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(still ? nil : .spring(duration: 0.36, bounce: 0.12), value: state)
        .environment(\.colorScheme, .dark)
    }
}

/// Breathes using Core Animation, which the window server runs, so an idle WhoBrokeMyMac draws nothing itself.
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
    @State private var stage = Stage()

    var body: some View {
        let hot = model.culprit != nil && model.notice == nil
        HStack(alignment: .top, spacing: 16) {
            DotDisplay(rate: still ? 0 : 20) { d, dt in
                stage.mini(&d, Actor(id: model.notice?.actor ?? model.culprit?.app.id ?? model.growing?.app.id ?? "whobrokemymac", share: 1, isHot: hot, activity: 0.1), dt)
            }
            .frame(width: 60, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.notice?.title ?? model.culprit?.app.name ?? model.headline).font(.dots(24)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white)
                Text(model.notice?.detail ?? model.detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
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
