import AppKit
import SwiftUI

// MARK: - Timeline

struct TimelineChart: View {
    @EnvironmentObject var engine: Engine
    @Binding var selectedMinute: Int?
    var highlighted: UUID?
    var onPickStop: (UUID) -> Void
    @State private var scrub: Double?

    private let left: CGFloat = 50, right: CGFloat = 12, top: CGFloat = 22, bandH: CGFloat = 0, axisH: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - left - right
            let plotH = geo.size.height - top - bandH - axisH - 8
            let sched = engine.schedule
            let x = { (m: Double) -> CGFloat in left + CGFloat(m / 1440) * w }
            // Up = warmer. Bottom of the plot = off.
            let y = { (k: Double) -> CGFloat in top + CGFloat(1 - WarmthScale.position(k)) * plotH }   // like f.lux: normal at top, dips at night
            let bandY = top + plotH

            Canvas { ctx, size in
                let plotRect = CGRect(x: left, y: top, width: w, height: plotH)
                ctx.fill(Path(roundedRect: plotRect, cornerRadius: 6), with: .color(.secondary.opacity(0.08)))

                for k in [6500.0, 2700, 1200] {
                    var p = Path(); p.move(to: CGPoint(x: left, y: y(k))); p.addLine(to: CGPoint(x: left + w, y: y(k)))
                    ctx.stroke(p, with: .color(.secondary.opacity(k == 6500 ? 0.35 : 0.2)), style: StrokeStyle(lineWidth: 1, dash: k == 6500 ? [] : [3, 4]))
                    ctx.draw(Text(k == 6500 ? "Normal" : Fmt.kelvin(k)).font(.system(size: 10)).foregroundStyle(.secondary),
                             at: CGPoint(x: left - 7, y: y(k)), anchor: .trailing)
                }
                for h in stride(from: 0, through: 24, by: 3) {
                    let xx = x(Double(h * 60))
                    var p = Path(); p.move(to: CGPoint(x: xx, y: top)); p.addLine(to: CGPoint(x: xx, y: top + plotH))
                    ctx.stroke(p, with: .color(.secondary.opacity(0.13)), lineWidth: 1)
                    let label = h % 24 == 0 ? "12 AM" : h == 12 ? "12 PM" : h < 12 ? "\(h) AM" : "\(h - 12) PM"
                    ctx.draw(Text(label).font(.system(size: 10)).foregroundStyle(.secondary),
                             at: CGPoint(x: xx, y: size.height - axisH / 2),
                             anchor: h == 0 ? .leading : h == 24 ? .trailing : .center)
                }

                // Night (sunset to sunrise), faintly shaded, once a location or sun stop is in use.
                if engine.settings.location != nil || engine.usesSun {
                    let sun = engine.sunToday
                    let night = Color.primary.opacity(0.05)
                    ctx.fill(Path(CGRect(x: x(0), y: top, width: x(Double(sun.sunrise)) - x(0), height: plotH)), with: .color(night))
                    ctx.fill(Path(CGRect(x: x(Double(sun.sunset)), y: top, width: x(1440) - x(Double(sun.sunset)), height: plotH)), with: .color(night))
                    for (m, label) in [(sun.sunrise, "sunrise"), (sun.sunset, "sunset")] {
                        ctx.draw(Text(label).font(.system(size: 9)).foregroundStyle(.tertiary),
                                 at: CGPoint(x: x(Double(m)), y: top + plotH - 7), anchor: .center)
                    }
                }

                // Curve, with the area between it and "Off" filled: the bigger the hill, the warmer.
                var curve = Path(), fill = Path()
                let steps = 720
                for i in 0...steps {
                    let m = Double(i) * 1440 / Double(steps)
                    let pt = CGPoint(x: x(m), y: y(sched.tint(atMinute: m).kelvin))
                    if i == 0 { curve.move(to: pt); fill.move(to: CGPoint(x: x(0), y: top + plotH)); fill.addLine(to: pt) }
                    else { curve.addLine(to: pt); fill.addLine(to: pt) }
                }
                fill.addLine(to: CGPoint(x: x(1440), y: top + plotH)); fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(
                    Gradient(colors: [Color.orange.opacity(0.10), Color.orange.opacity(0.30)]),
                    startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + plotH)))
                ctx.stroke(curve, with: .color(.orange), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                // The open stop's own change, drawn in blue.
                if let mk = markers(sched).first(where: { $0.id == highlighted }) {
                    var seg = Path()
                    let a = mk.startMinute, b = mk.endMinute < a ? mk.endMinute + 1440 : mk.endMinute
                    if b > a {
                        var m = a
                        seg.move(to: CGPoint(x: x(a), y: y(sched.tint(atMinute: a).kelvin)))
                        while m < b {
                            m = min(m + 2, b)
                            let mm = m > 1440 ? m - 1440 : m
                            if m > 1440 && m - 2 <= 1440 { seg.move(to: CGPoint(x: x(0), y: y(sched.tint(atMinute: 0).kelvin))) }
                            seg.addLine(to: CGPoint(x: x(mm), y: y(sched.tint(atMinute: mm).kelvin)))
                        }
                    }
                    ctx.stroke(seg, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }

            }
            .overlay {
                ZStack(alignment: .topLeading) {
                    // One dot per stop, in its own color, where it reaches its warmth.

                    ForEach(markers(sched)) { mk in
                        let on = highlighted == mk.id
                        Circle()
                            .fill(mk.tint.color)
                            .overlay(Circle().stroke(on ? Color.accentColor : Color.orange, lineWidth: on ? 3 : 2))
                            .frame(width: 11, height: 11)
                            .position(x: x(mk.endMinute), y: y(mk.tint.kelvin))
                    }
                    // Now line
                    let nowM = engine.previewClockMinute.map { $0.truncatingRemainder(dividingBy: 1440) } ?? Schedule.minuteOfDay(engine.now)
                    Rectangle().fill(Color.accentColor).frame(width: 2, height: bandY + bandH - top)
                        .position(x: x(nowM), y: top + (bandY + bandH - top) / 2)
                    let pickedM = scrub ?? selectedMinute.map(Double.init)
                    if pickedM == nil || abs(x(pickedM!) - x(nowM)) > 120 || engine.previewClockMinute != nil {
                    Text(engine.previewClockMinute != nil ? Fmt.time(Int(nowM)) : "Now")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Color.accentColor, in: Capsule())
                        .fixedSize()
                        .position(x: min(max(x(nowM), left + 22), left + w - 22), y: top - 11)
                    }
                    // Scrub / picked time
                    if let m = scrub ?? selectedMinute.map(Double.init) {
                        let t = sched.tint(atMinute: m)
                        Rectangle().fill(Color.primary.opacity(0.7)).frame(width: 1.5, height: bandY + bandH - top)
                            .position(x: x(m), y: top + (bandY + bandH - top) / 2)
                        Circle().fill(Color.primary).frame(width: 7, height: 7).position(x: x(m), y: y(t.kelvin))
                        Text("\(Fmt.time(Int(m))) · \(Fmt.tint(t))")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.3)))
                            .fixedSize()
                            .position(x: min(max(x(m), left + 80), left + w - 80), y: top - 11)
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let m = min(max(Double((v.location.x - left) / w) * 1440, 0), 1439)
                        let snapped = (m / 5).rounded() * 5
                        scrub = snapped
                        if engine.settings.previewWhileEditing { engine.preview = sched.tint(atMinute: snapped) }
                    }
                    .onEnded { v in
                        defer { scrub = nil; engine.preview = nil }
                        // A click (not a drag) on a dot opens that stop.
                        if hypot(v.translation.width, v.translation.height) < 4 {
                            let ms = markers(sched)
                            let hit = ms.min { a, b in dist(a, v.location, x, y) < dist(b, v.location, x, y) }
                            if let hit, dist(hit, v.location, x, y) < 12 {
                                onPickStop(hit.id); selectedMinute = nil; return
                            }
                        }
                        if let s = scrub { selectedMinute = Int(s) % 1440 }
                    }
            )
        }
    }

    struct Marker: Identifiable {
        let id: UUID
        let tint: Tint
        let startMinute: Double, startKelvin: Double
        let endMinute: Double
        var hasRamp: Bool { endMinute != startMinute }
    }

    private func markers(_ sched: Schedule) -> [Marker] {
        let all = sched.sorted
        return all.indices.map { i in
            let s = all[i]
            let d = Schedule.duration(all, i)
            let start = Double(s.minute)
            var end = start + d
            if end > 1440 { end -= 1440 }
            let startK = d > 0 ? sched.tint(atMinute: start).kelvin : s.kelvin
            return Marker(id: s.id, tint: s.tint, startMinute: start, startKelvin: startK, endMinute: min(end, 1440))
        }
    }

    private func dist(_ mk: Marker, _ p: CGPoint, _ x: (Double) -> CGFloat, _ y: (Double) -> CGFloat) -> CGFloat {
        min(hypot(x(mk.endMinute) - p.x, y(mk.tint.kelvin) - p.y),
            hypot(x(mk.startMinute) - p.x, y(mk.startKelvin) - p.y))
    }
}

// MARK: - Custom gradient slider

struct GradientSlider: View {
    @Binding var position: Double          // 0...1
    var gradient: LinearGradient
    var thumb: Color
    var onEditing: (Bool) -> Void = { _ in }
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let d: CGFloat = 18
            ZStack(alignment: .leading) {
                Capsule().fill(gradient).frame(height: 8)
                    .overlay(Capsule().stroke(Color.secondary.opacity(0.4), lineWidth: 0.5))
                Circle().fill(thumb)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.75).padding(-1))
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 0.5)
                    .frame(width: d, height: d)
                    .offset(x: CGFloat(position) * (g.size.width - d))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !dragging { dragging = true; onEditing(true) }
                    position = min(max(Double((v.location.x - d / 2) / (g.size.width - d)), 0), 1)
                }
                .onEnded { _ in dragging = false; onEditing(false) })
        }
        .frame(height: 22)
    }
}

