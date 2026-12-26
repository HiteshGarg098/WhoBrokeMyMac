import WhoBrokeMyMacCore
import SwiftUI

/// Who is keeping the Mac awake, and a switch to do it yourself.
struct AwakeView: View {
    let model: AppModel
    let stage: Stage
    let rate: Double

    var body: some View {
        let on = model.awake.isOn
        HStack(alignment: .top, spacing: 24) {
            DotDisplay(rate: rate) { d, dt in
                stage.meet(&d, Actor(id: Guide.ownID, share: 1, isHot: false, activity: 0.1), scene: on ? .brew : .cup, scared: false, way: 0, eyes: on ? .wide : .closed, dt)
            }
            .frame(width: 250).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Speech(model.awakeSays, color: Palette.lit)
                VStack(alignment: .leading, spacing: 14) {
                    if on { line(model.awakeProof) }
                    if !model.jobs.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            label("Jobs running now")
                            ForEach(model.jobs.prefix(3)) { job($0) }
                            if model.jobs.count > 3 { label("\(model.jobs.count - 3) more") }
                        }
                    }
                    if !model.holders.isEmpty, model.jobs.count < 2 {
                        part(on ? "Apps doing the same" : "Look inside") {
                            ForEach(model.holders.prefix(3), id: \.app) { h in Pill(h.app.name, small: true) { model.look(inside: h.app.id) }.accessibilityLabel("Look inside \(h.app.name)") }
                        }
                    }
                    part(on ? "Change how long" : "Keep it awake for a while") {
                        Pill("1 hour", small: true) { model.keepAwake(hours: 1) }
                        Pill("2 hours", small: true) { model.keepAwake(hours: 2) }
                        Pill("Until I turn it off", small: true) { model.keepAwake(hours: nil) }
                    }
                    if let note = model.awake.note { line(note) }
                    if !on, let r = model.awake.receipt { line(r.sentence) }
                    Text("\(model.settings.awakeScreen ? "Your screen stays on too." : "Your screen can still turn off.") Closing the lid normally still puts your Mac to sleep. This turns itself off at \(KeepAwake.lowBattery)% battery.")
                        .font(.system(size: 12)).foregroundStyle(Palette.soft).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 4)
            }
        }
    }

    private func job(_ j: RunningJob) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(j.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(j.detail).font(.system(size: 12)).foregroundStyle(Palette.soft)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if model.awake.job?.key == j.key { Text("Waiting for this").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).fixedSize() }
            else { Pill("Keep awake", .main, small: true) { model.keepAwake(for: j) }.accessibilityLabel("Keep awake until \(j.title) finishes") }
        }
    }
    private func line(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true) }
    private func label(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(Palette.soft) }

    private func part(_ name: String, @ViewBuilder _ pills: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.system(size: 12)).foregroundStyle(Palette.soft)
            HStack(spacing: 7, content: pills).lineLimit(1)
        }
    }
}

/// Dots from rows of text, where # is lit.
struct DotArt: View {
    let rows: [String], pitch: Double, color: Color
    static let cup = [".#..#....", "..#..#...", ".........", "#######..", "#######.#", "#######.#", "########.", ".#####..."]

    var body: some View {
        Canvas { g, _ in
            var p = Path()
            for (y, line) in rows.enumerated() { for (x, c) in line.enumerated() where c == "#" {
                p.addEllipse(in: CGRect(x: Double(x) * pitch, y: Double(y) * pitch, width: pitch * 0.88, height: pitch * 0.88))
            } }
            g.fill(p, with: .color(color))
        }
        .frame(width: Double(rows.map(\.count).max() ?? 0) * pitch, height: Double(rows.count) * pitch)
    }

    /// The creature that stays up while Keep awake is on.
    static let watcher: [String] = {
        let c = Creature(Guide.ownID)
        return (0..<7).map { y in String((0..<9).map { x in c.isLit(x, y, step: false, blink: false) ? "#" : "." }) }
    }()
}
