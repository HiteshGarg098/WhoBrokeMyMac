import WhoBrokeMyMacCore
import SwiftUI

struct OpenView: View {
    @Bindable var model: AppModel
    let still: Bool
    let showSettings: () -> Void
    @State private var stage = Stage()
    private var rate: Double { still ? 0 : 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.frame(height: 54, alignment: .top)
            // The bar is about usage, so it leaves when a process introduces itself, and the resource buttons leave too when a
            // question is being asked. What remains takes up the room, so the panel never changes size.
            let bare = model.ask != nil || model.isAwakePage || model.closing != nil, short = bare || model.meeting != nil
            if !short {
                HStack {
                    Text(model.barTitle).fontWeight(.semibold)
                    Spacer()
                    Text(model.barDetail)
                }
                .font(.system(size: 13)).foregroundStyle(.white).lineLimit(1).frame(height: 16).padding(.top, 12)
                .accessibilityElement(children: .combine)
                DotDisplay { d, _ in bar(&d) }.frame(height: 15).padding(.top, 5).accessibilityHidden(true)
            }
            Group {
                if model.isAwakePage { AwakeView(model: model, stage: stage, rate: rate) }
                else if let w = model.warning { WarnView(model: model, id: w.id, scene: w.scene, says: w.says, stage: stage, rate: rate) }
                else if let c = model.closing { ClosingView(model: model, closing: c, stage: stage, rate: rate) }
                else if let m = model.meeting { MeetView(model: model, who: m, stage: stage, rate: rate) }
                else if model.drill != nil { drill }
                else if model.isRestPage { rest }
                else { VStack(spacing: 10) { columns.frame(height: 238); TimelineStrip(model: model) } }
            }
            .frame(height: 292 + (short ? 48 : 0) + (bare ? 52 : 0), alignment: .top).padding(.top, 14)
            if !bare { resources.padding(.top, 12) }
        }
        .monospacedDigit()
        .padding(.horizontal, 26).padding(.top, 12)
    }

    // MARK: Header

    private var header: some View {
        let (title, detail) = model.title
        return HStack(alignment: .top, spacing: 8) {
            if model.isAwakePage { BackArrow(label: "Back to all apps") { model.goBack() } }
            else if model.ask != nil { BackArrow(label: "Back, without closing anything") { model.goBack() } }
            else if model.drill != nil, model.closing == nil {
                BackArrow(label: model.meeting == nil ? "Back to all apps" : "Back to \(model.drill?.name ?? "the app")") { model.goBack() }
            }
            else if model.isRestPage, model.closing == nil { BackArrow(label: "Back to all apps") { model.goBack() } }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.dots(26)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Text(detail).font(.system(size: 14)).foregroundStyle(Palette.soft).lineLimit(1)
            }
            Spacer(minLength: 8)
            actions
        }
    }

    @ViewBuilder private var actions: some View {
        if model.isAwakePage {
            if model.awake.isOn { Pill("Turn off", .main) { model.awake.stop() } }
        } else if model.ask != nil {
            // The answers sit under the creature's warning, so they can't be mistaken for the button that asked.
        } else if model.closing != nil {
            // So do the choices when it hasn't closed.
        } else if let m = model.meeting {
            if model.canStop(m) { Pill("Stop", .main) { model.askToStop(m) } }
            else if model.drill?.id == Guide.ownID { Pill("Quit", .main) { model.askToStop(m) } }
        } else if let app = model.drill {
            pin
            if !AppModel.isProtected(app) || app == .macOS { Pill(model.isIgnored(app) ? "Stop ignoring" : "Ignore") { model.toggleIgnore(app) }.help("Turn alerts about \(app.name) off or on") }
            if model.canQuit(app) { Pill(app.simulatedDevice == nil ? "Quit" : "Shut down", .main) { model.askToQuit(app) } }
        } else if model.back == 0, !model.isRestPage {
            // While the title is about an app that has just closed, a Quit button here would seem to mean that one.
            if model.gain == nil, model.comeback == nil, let c = model.culprit {
                if model.canQuit(c.app), c.app.simulatedDevice == nil { Pill("Quit", .main) { model.askToQuit(c.app) }.accessibilityLabel("Quit \(c.app.name)") }
                else { Pill("Look inside", .main) { model.look(inside: c.app.id) } }
            } else if model.gain == nil, model.comeback == nil, let g = model.growing { Pill("Look inside", .main) { model.look(inside: g.app.id) } }
            pin
            Button { model.showAwake() } label: {
                DotArt(rows: DotArt.cup, pitch: 2.1, color: model.awake.isOn ? Palette.lit : Palette.soft).frame(width: 32, height: 32)
                    .background(model.awake.isOn ? Color(white: 0.25) : .clear, in: Circle()).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Keep awake").accessibilityLabel(model.awake.isOn ? "Keep awake, on \(model.awakeUntil)" : "Keep awake, off")
            Button(action: showSettings) { Image(systemName: "gearshape.fill").font(.system(size: 14)).foregroundStyle(Palette.soft).frame(width: 32, height: 32).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Settings").accessibilityLabel("Settings")
        } else if model.isRestPage { pin }
    }

    private var pin: some View {
        let on = model.isPinned
        return Button { model.isPinned.toggle() } label: {
            Image(systemName: on ? "pin.fill" : "pin").font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Palette.lit : Palette.soft).frame(width: 32, height: 32)
                .background(on ? Color(white: 0.25) : .clear, in: Circle()).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(on ? "Unpin, so this closes when you move on" : "Keep this open while you use other apps")
        .accessibilityLabel("Keep open").accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Whole Mac

    private func bar(_ d: inout Dots) {
        d.fill(Lamp.offBar)
        var run = 0.0
        let sum = max(model.columns.reduce(0) { $0 + $1.value }, .leastNonzeroMagnitude)
        if model.drill != nil || model.isRestPage {
            // This app first and bright, then everything else in use, dimly.
            let r = model.resource, mine = AppModel.fill(model.shownUsage[r], of: model.capacity) * Double(d.columns), hot = model.drill != nil && model.culprit?.app.id == model.drill?.id && model.culprit?.resource == r
            let own = mine >= 0.02 ? max(1, Int(mine.rounded())) : 0
            for x in 0..<min(d.columns, max(own, Int((AppModel.fill(model.total[r], of: model.capacity) * Double(d.columns)).rounded()))) { for y in 0..<d.rows { d.set(x, y, x >= own ? Lamp.dim : hot ? Lamp.red : Lamp.lit) } }
            return
        }
        for (n, c) in model.columns.sorted(by: { $0.value > $1.value }).enumerated() {
            let from = Int((AppModel.fill(run, of: model.capacity) * Double(d.columns)).rounded())
            run += c.value * min(1, model.total[model.resource] / sum)
            let to = Int((AppModel.fill(run, of: model.capacity) * Double(d.columns)).rounded())
            let color = c.isHot ? Lamp.red : n % 2 == 0 ? Lamp.lit : Lamp.alt
            for x in from..<max(from, to) { for y in 0..<d.rows { d.set(x, y, color) } }
        }
    }

    // MARK: Apps

    @ViewBuilder private var columns: some View {
        if model.columns.isEmpty {
            Text(model.back > 0 ? "Nothing to show for this minute." : model.snapshot?.unavailable.contains(model.resource) == true ? "macOS isn't sharing this reading right now." : "Nothing is using \(model.resource.title.lowercased()) right now.")
                .font(.system(size: 14)).foregroundStyle(Palette.soft).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Creatures(actors: model.columns.map { Actor(id: $0.id, share: $0.share, isHot: $0.isHot, activity: $0.activity, isChosen: $0.id == model.chosen) },
                      labels: model.columns.map { c in
                          Creatures.Label(id: c.id, name: c.name, value: model.resource.format(c.value), isHot: c.isHot,
                                          action: model.back > 0 ? nil : { model.look(inside: c.id) })
                      }, burst: model.burst, stage: stage, rate: rate)
        }
    }

    // MARK: Smaller apps

    private var rest: some View {
        let top = Array(model.restRows.prefix(AppModel.stageLimit))
        return HStack(alignment: .top, spacing: 22) {
            Creatures(actors: top.map { Actor(id: $0.id, share: min(1, $0.share), isHot: $0.isHot, activity: $0.activity, isChosen: $0.id == model.chosen) },
                      labels: top.map { c in Creatures.Label(id: c.id, name: c.name, value: model.resource.format(c.value), isHot: c.isHot, action: { model.look(inside: c.id) }) },
                      burst: model.burst, stage: stage, rate: rate)
                .frame(width: 290)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.restRows) { c in
                            Button { model.look(inside: c.id) } label: {
                                HStack(spacing: 8) {
                                    Text(c.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text(model.resource.format(c.value)).font(.system(size: 13, weight: .semibold))
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.soft)
                                }
                                .foregroundStyle(c.isHot ? Palette.red : .white)
                                .frame(height: 36).padding(.horizontal, 6)
                                .background(c.id == model.chosen ? Color(white: 0.16) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("\(c.name), \(model.resource.format(c.value)). Look inside").id(c.id)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onChange(of: model.chosen) { if let id = model.chosen { scroll.scrollTo(id) } }
            }
        }
    }

    // MARK: Inside an app

    private var drill: some View {
        let top = Array(model.rows.prefix(AppModel.stageLimit))
        return HStack(alignment: .top, spacing: 22) {
            Creatures(actors: top.map { Actor(id: $0.id, share: min(1, $0.share), isHot: $0.isHot, activity: $0.activity, isChosen: $0.id == model.chosen) },
                      labels: top.map { r in Creatures.Label(id: r.id, name: r.intro.title, value: model.resource.format(r.value), isHot: r.isHot, action: r.key == nil ? nil : { model.meet(r) }) },
                      burst: model.burst, stage: stage, rate: rate)
                .frame(width: 290)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(model.rows) { row($0).id($0.id) } }
                }
                .scrollIndicators(.automatic)
                .onChange(of: model.chosen) { if let id = model.chosen { scroll.scrollTo(id) } }
            }
        }
    }

    private func row(_ r: ProcessRow) -> some View {
        HStack(spacing: 8) {
            Button { model.meet(r) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(r.intro.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        if r.key != nil {
                            Text("i").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.soft).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(Palette.soft, lineWidth: 1.3))
                        }
                    }
                    Text(r.key.map { "Process " + String($0.pid) } ?? "macOS doesn't share these").font(.system(size: 12)).foregroundStyle(Palette.soft)
                }
                .foregroundStyle(r.isHot ? Palette.red : .white)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(r.key == nil)
            .accessibilityLabel("\(r.intro.title), \(model.resource.format(r.value)). About this process")
            Text(model.resource.format(r.value)).font(.system(size: 13, weight: .semibold)).foregroundStyle(r.isHot ? Palette.red : .white)
            if model.canStop(r) { Pill("Stop", small: true) { model.askToStop(r) }.accessibilityLabel("Stop \(r.intro.title)") }
        }
        .frame(height: 44).padding(.horizontal, 6)
        .background(r.id == model.chosen ? Color(white: 0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Resources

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
        return s.unavailable.contains(r) ? "n/a" : r.format(model.shownUsage[r])
    }
}

/// A row of creatures on columns with their names beneath. Each whole column is a button.
struct Creatures: View {
    struct Label: Identifiable { var id, name, value: String; var isHot: Bool; var action: (() -> Void)? }
    var actors: [Actor], labels: [Label]
    var burst: AppModel.Burst?
    let stage: Stage
    let rate: Double

    var body: some View {
        ZStack {
            VStack(spacing: 6) {
                DotDisplay(rate: rate) { d, dt in stage.columns(&d, actors, burst: burst, dt) }.accessibilityHidden(true)
                // Room for a name on two lines and its value.
                Color.clear.frame(height: 44)
            }
            HStack(spacing: 0) {
                ForEach(labels) { l in
                    let content = VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        Text(l.name).fontWeight(.semibold).foregroundStyle(l.isHot ? Palette.red : .white).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                        Text(l.value).foregroundStyle(l.isHot ? Palette.red : Palette.soft)
                    }
                    .font(.system(size: 11.5)).padding(.horizontal, 1).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).help(l.name)
                    if let action = l.action {
                        Button(action: action) { content }.buttonStyle(.plain).accessibilityLabel("\(l.name), \(l.value). Look inside")
                    } else { content.accessibilityElement(children: .combine) }
                }
            }
        }
    }
}

/// A process introducing itself.
struct MeetView: View {
    let model: AppModel
    let who: ProcessRow
    let stage: Stage
    let rate: Double
    @State private var hovered: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            DotDisplay(rate: rate) { d, dt in
                stage.meet(&d, Actor(id: who.id, share: 1, isHot: who.isHot, activity: who.activity), scene: who.intro.scene, scared: false, way: model.way, dt)
            }
            .frame(width: 250).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Speech(who.intro.says, color: Palette.lit)
                VStack(alignment: .leading, spacing: 9) {
                    if !who.intro.isRecognised { fact("What WhoBrokeMyMac can tell", model.facts ?? "Checking who made it.") }
                    if let busy = who.intro.busyWhen { fact("Busy when", busy + ".") }
                    if let stop = who.intro.ifStopped { fact("If you stop it", stop.prefix(1).uppercased() + stop.dropFirst()) }
                    if model.awake.job?.key == who.key, who.key != nil {
                        HStack(spacing: 8) { Text("Keeping your Mac awake for this.").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white); Pill("Turn off", small: true) { model.awake.stop() } }
                    } else if model.canWait(for: who) {
                        Pill("Keep awake until this finishes", small: true) { model.askToWait(for: who) }
                    }
                }
                .padding(.top, 14).padding(.leading, 4)
                Spacer(minLength: 8)
                if model.lineUp.count > 1 { line }
            }
        }
    }

    private func fact(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 12)).foregroundStyle(Palette.soft)
            Text(text).font(.system(size: 14)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        HStack(spacing: 0) {
            Text(model.lineUp.first { $0.id == hovered }?.intro.title ?? "\(model.rows.count) in \(model.drill?.name ?? "app")")
                .font(.system(size: 12)).foregroundStyle(Palette.soft).lineLimit(1)
            Spacer(minLength: 6)
            ForEach(model.lineUp) { r in
                let here = r.id == who.id
                Button { if !here { model.meet(r) } } label: {
                    VStack(spacing: 3) {
                        Canvas { g, _ in
                            let c = Creature(r.id, angry: r.isHot)
                            var p = Path()
                            for y in 0..<7 { for x in 0..<9 where c.isLit(x, y, step: false, blink: false) { p.addEllipse(in: CGRect(x: Double(x) * 2.6, y: Double(y) * 2.6, width: 2.4, height: 2.4)) } }
                            g.fill(p, with: .color(r.isHot ? Palette.red : Palette.lit))
                        }
                        .frame(width: 24, height: 19).offset(y: hovered == r.id && !here ? -4 : 0)
                        Rectangle().fill(here ? Palette.lit : .clear).frame(width: 22, height: 2)
                    }
                    .frame(width: 34, height: 32).opacity(here || hovered == r.id ? 1 : 0.5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? r.id : hovered == r.id ? nil : hovered }
                .accessibilityLabel(r.intro.title).accessibilityAddTraits(here ? .isSelected : [])
            }
        }
    }
}

/// The same creature after the answer: trembling while it closes, bursting once it has really gone, or calm if it stays.
struct ClosingView: View {
    let model: AppModel
    let closing: AppModel.Closing
    let stage: Stage
    let rate: Double

    var body: some View {
        let c = closing, leaving = c.stage == .waiting || c.stage == .gone
        HStack(alignment: .top, spacing: 24) {
            DotDisplay(rate: rate) { d, dt in
                stage.meet(&d, Actor(id: c.actor, share: 1, isHot: leaving, activity: 0.2), scene: c.scene, scared: leaving, way: 0, leaving: leaving ? c.began : nil,
                           burst: c.stage == .gone ? model.burst : nil, dt)
            }
            .frame(width: 250).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                if let says = model.closingSays { Speech(says, color: leaving ? Palette.red : Palette.lit) }
                HStack(spacing: 8) {
                    if c.stage == .stuck {
                        Pill(c.isPhone ? "OK" : "Wait") { model.dismissClosing() }
                        if !c.isPhone { Pill(c.isApp ? "Force quit" : "Force stop", .danger) { model.askToForce() } }
                    } else if c.stage == .refused { Pill("OK", .main) { model.dismissClosing() } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The creature, frightened, saying what would be lost. Shown for every question about quitting or stopping.
struct WarnView: View {
    let model: AppModel
    let id: String, scene: WhoBrokeMyMacCore.Scene, says: String
    let stage: Stage
    let rate: Double

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            DotDisplay(rate: rate) { d, dt in
                stage.meet(&d, Actor(id: id, share: 1, isHot: true, activity: 0.2), scene: scene, scared: true, way: 0, dt)
            }
            .frame(width: 250).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Speech(says, color: Palette.red)
                if let ask = model.ask {
                    HStack(spacing: 8) {
                        Pill(ask.keep) { model.goBack() }
                        Pill(ask.verb, .danger) { model.answerYes() }
                    }
                }
            }
        }
    }
}

struct Speech: View {
    let says: String, color: Color
    init(_ says: String, color: Color) { self.says = says; self.color = color }

    var body: some View {
        Text(says)
            .font(.system(size: 17, weight: .bold)).foregroundStyle(.black).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 13).padding(.trailing, 16).padding(.leading, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Bubble().fill(color))
            .padding(.leading, -12)
    }
}

/// A speech bubble with stepped corners and a tail on the left.
struct Bubble: Shape {
    func path(in r: CGRect) -> Path {
        let s = 5.0, l = r.minX + 12
        var p = Path()
        p.addRect(CGRect(x: l + s * 2, y: r.minY, width: r.width - 12 - s * 4, height: r.height))
        p.addRect(CGRect(x: l + s, y: r.minY + s, width: r.width - 12 - s * 2, height: r.height - s * 2))
        p.addRect(CGRect(x: l, y: r.minY + s * 2, width: r.width - 12, height: r.height - s * 4))
        for i in 0..<3 { p.addRect(CGRect(x: l - Double(i + 1) * 4, y: r.minY + 19, width: 4.5, height: 12 - Double(i) * 4)) }
        return p
    }
}

struct BackArrow: View {
    var label: String, action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Canvas { g, _ in
                var p = Path()
                for (y, line) in ["...#...", "..##...", ".######", "#######", ".######", "..##...", "...#..."].enumerated() {
                    for (x, c) in line.enumerated() where c == "#" { p.addEllipse(in: CGRect(x: Double(x) * 3.4, y: Double(y) * 3.4, width: 3, height: 3)) }
                }
                g.fill(p, with: .color(Palette.lit))
            }
            .frame(width: 24, height: 24).offset(x: over ? -3 : 0).frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.leading, -6).onHover { over = $0 }.accessibilityLabel(label)
    }
}

struct Pill: View {
    enum Kind { case plain, main, danger }
    var title: String, kind: Kind, small: Bool, action: () -> Void
    init(_ title: String, _ kind: Kind = .plain, small: Bool = false, action: @escaping () -> Void) { self.title = title; self.kind = kind; self.small = small; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: small ? 12 : 13, weight: .semibold)).fixedSize()
                .foregroundStyle(kind == .plain ? .white : .black)
                .padding(.horizontal, small ? 10 : 14).frame(height: small ? 26 : 32)
                .background(kind == .plain ? Color(white: 0.16) : kind == .main ? Palette.lit : Palette.red, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The last hour, two dots a minute. Drag to replay a moment.
struct TimelineStrip: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                DotDisplay { d, _ in draw(&d) }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        let n = Double(History.length)
                        let dots = (g.size.width / Dots.pitch).rounded(.down), edge = (dots - n * 2) / 2 + 0.5
                        model.back = Int(min(n - 1, max(0, n - 1 - ((v.location.x / Dots.pitch - edge) / 2).rounded(.down))))
                    })
            }
            .frame(height: 25)
            HStack {
                Text(model.back == 0 ? "1 hour ago" : "\(model.back) min ago")
                Spacer()
                if model.back == 0 { Text("Now") } else { Button("Back to now") { model.back = 0 }.buttonStyle(.plain).foregroundStyle(.white).fontWeight(.semibold) }
            }
            .font(.system(size: 11.5)).foregroundStyle(Palette.soft).frame(height: 17)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last hour").accessibilityValue(model.back == 0 ? "Now" : "\(model.back) minutes ago. \(model.title.0)")
        .accessibilityAdjustableAction { model.back = min(History.length - 1, max(0, model.back + ($0 == .decrement ? 1 : -1))) }
    }

    private func draw(_ d: inout Dots) {
        let n = History.length, edge = (d.columns - n * 2 + 1) / 2, now = model.now
        for i in 0..<n {
            let ago = n - 1 - i, x = edge + i * 2, here = ago == model.back, m = model.history.moment(minutesAgo: ago, at: now)
            let full = AppModel.fill(m?.total[model.resource] ?? 0, of: model.capacity), h = m == nil ? 0 : max(1, Int((full * Double(d.rows)).rounded()))
            let hot = m?.culprit?.resource == model.resource
            for y in 0..<d.rows { d.set(x, y, d.rows - y <= h ? (hot ? Lamp.red : here ? Lamp.lit : Lamp.mid) : here ? Lamp.dim : Lamp.off) }
        }
    }
}
