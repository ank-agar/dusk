import AppKit
import SwiftUI

// MARK: - Helpers

extension Tint {
    /// What white looks like with this tint applied (for swatches and the timeline band).
    var color: Color {
        let m = ColorMath.multipliers(self)
        return Color(.sRGB, red: m.r, green: m.g, blue: m.b, opacity: 1)
    }
}

/// Warmth is shown on a log-Kelvin scale everywhere (chart + slider): it spreads the
/// useful 1,800K to 4,000K range out instead of cramming it into one corner.
enum WarmthScale {
    static let lo = log(ColorMath.minKelvin), hi = log(ColorMath.maxKelvin)
    /// 0 = warmest (1,000K), 1 = off (6,500K)
    static func position(_ k: Double) -> Double { (log(min(max(k, 1000), 6500)) - lo) / (hi - lo) }
    static func kelvin(_ p: Double) -> Double { exp(lo + min(max(p, 0), 1) * (hi - lo)) }
    static let gradient = LinearGradient(
        colors: stride(from: 0.0, through: 1.0, by: 0.1).map { Tint(kelvin: kelvin($0), dim: 0).color },
        startPoint: .leading, endPoint: .trailing)
}

private func dateFromMinute(_ m: Int) -> Date {
    Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
}
private func minuteFromDate(_ d: Date) -> Int {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

// MARK: - Preferences window (f.lux-style: chart on top, one line per stop)

struct ScheduleView: View {
    @EnvironmentObject var engine: Engine
    @State private var selectedMinute: Int?
    @State private var selected: UUID?
    @State private var undo: [Stop]?
    @State private var loginEnabled = LoginItem.isEnabled
    @State private var showLocation = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(sentence).font(.system(size: 13, weight: .medium))
                    Spacer()
                    presetsMenu
                }
                TimelineChart(selectedMinute: $selectedMinute, highlighted: selected) { id in selected = id }
                    .frame(height: 140)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(spacing: 0) {
                    HStack(spacing: StopLine.gap) {
                        Text("Start fading at").frame(width: StopLine.timeW, alignment: .leading)
                        Text("Finish fading at").frame(width: StopLine.takesW, alignment: .leading)
                        Text("Fade to").padding(.leading, StopLine.arrowW + StopLine.gap)
                        Spacer()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                    ForEach(engine.schedule.sorted) { stop in
                        StopLine(stopID: stop.id, isSelected: selected == stop.id,
                                 onDelete: { delete(stop.id) }, needLocation: { showLocation = true })
                            .contentShape(Rectangle())
                            .onTapGesture { selected = stop.id }
                    }
                    if engine.settings.stops.isEmpty {
                        Text("No stops yet. Your screen stays normal all day.")
                            .font(.callout).foregroundStyle(.secondary).padding(24)
                    }
                }
                .padding(.horizontal, 8)
            }

            Divider()
            bottomBar.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(minWidth: 720, minHeight: 400)
        .onChange(of: engine.uiCommand) { _, c in
            switch c {
            case let c? where c.hasPrefix("selectRow "):
                if let i = Int(c.dropFirst(10)), i < engine.settings.stops.count { selected = engine.schedule.sorted[i].id }
            case let c? where c.hasPrefix("select "): selectedMinute = Int(c.dropFirst(7))
            case "location": showLocation = true
            case "clear": selected = nil; selectedMinute = nil; showLocation = false
            default: break
            }
            engine.uiCommand = nil
        }
    }

    private var sentence: String {
        _ = engine.now
        if let p = engine.pausedUntil, engine.isPaused {
            return p == .distantFuture ? "Dusk is disabled." : "Disabled until \(Fmt.time(Int(Schedule.minuteOfDay(p))))."
        }
        return engine.schedule.sentence(at: Date())
    }

    private var presetsMenu: some View {
        Menu("Presets") {
            Button("Follow the sun (like f.lux)") {
                replace(Presets.followSun)
                if engine.settings.location == nil { showLocation = true }
            }
            Button("Fixed times: warm from 5 PM, back to normal at 6 AM") { replace(Presets.fromFlux) }
            Button("Night only: 2,700K from 9 PM to 7 AM") { replace(Presets.nightOnly) }
            Button("Steps: warmer every two hours after 7 PM") { replace(Presets.stepped) }
            Button("One long gradient, 6 PM to midnight") { replace(Presets.longGradient) }
        }
        .fixedSize()
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                addStop()
            } label: {
                Image(systemName: "plus")
                Text(selectedMinute.map { "Add at \(Fmt.time($0))" } ?? "Add")
            }
            if let u = undo {
                Button("Undo") { engine.settings.stops = u; undo = nil }
            }
            Spacer()
            Button {
                showLocation = true
            } label: {
                Label(engine.settings.location?.name ?? "Set Location", systemImage: "location")
            }
            .help("Used for sunrise and sunset times")
            .popover(isPresented: $showLocation, arrowEdge: .top) {
                LocationPopover().environmentObject(engine)
            }
            Button(engine.previewing24h ? "Stop Preview" : "Preview 24 Hours") {
                engine.previewing24h ? engine.stopPreview24() : engine.preview24Hours()
            }
            Menu {
                Toggle("Start Dusk at login", isOn: $loginEnabled)
                Toggle("Quit f.lux automatically", isOn: $engine.settings.quitFluxOnLaunch)
                Toggle("Preview on screen while editing", isOn: $engine.settings.previewWhileEditing)
                if !engine.settings.disabledApps.isEmpty {
                    Menu("Always off for…") {
                        ForEach(engine.settings.disabledApps.sorted(by: { $0.value < $1.value }), id: \.key) { id, name in
                            Button("Stop disabling for \(name)") { engine.settings.disabledApps[id] = nil }
                        }
                    }
                }
                Divider()
                Button("Show Settings File") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Engine.settingsPath)])
                }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Options")
        }
        .onChange(of: loginEnabled) { _, v in LoginItem.set(v) }
        .onChange(of: engine.settings.quitFluxOnLaunch) { _, v in if v { engine.checkFlux() } }
    }

    private func addStop() {
        let s = engine.schedule.sorted
        let minute = selectedMinute ?? s.last.map { ($0.minute + 60) % 1440 } ?? 21 * 60
        let current = engine.schedule.tint(atMinute: Double(minute))
        var k = (current.kelvin / 100).rounded() * 100
        if s.isEmpty || k >= 6500 { k = 2700 }
        let stop = Stop(minute: minute, kelvin: k, dim: current.dim, mode: .fade, fadeMinutes: 30)
        engine.settings.stops.append(stop)
        selected = stop.id
        selectedMinute = nil
    }

    private func delete(_ id: UUID) {
        undo = engine.settings.stops
        engine.settings.stops.removeAll { $0.id == id }
        if selected == id { selected = nil }
    }

    private func replace(_ stops: [Stop]) {
        undo = engine.settings.stops
        engine.settings.stops = stops
        selected = nil
    }
}

// MARK: - Location

struct LocationPopover: View {
    @EnvironmentObject var engine: Engine
    @State private var query = ""
    @State private var searching = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your location").font(.headline)
            Text("Used only to work out sunrise and sunset.").font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("City or ZIP code", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onSubmit(find)
                Button("Find", action: find).disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
                if searching { ProgressView().controlSize(.small) }
            }
            if failed {
                Text("Couldn't find that place. Try a city name or ZIP code.").font(.caption).foregroundStyle(.red)
            }
            if let p = engine.settings.location {
                let sun = engine.sunToday
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.system(size: 13, weight: .medium))
                    Text("Today: sunrise \(Fmt.time(sun.sunrise)), sunset \(Fmt.time(sun.sunset))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Until you set one, sunrise counts as 7:00 AM and sunset as 6:00 PM.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 330)
        .onAppear { if query.isEmpty { query = engine.settings.location?.name ?? Engine.fluxLocationText } }
    }

    private func find() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true; failed = false
        Task { @MainActor in
            let place = await Sun.lookUp(q)
            searching = false
            if let place { engine.settings.location = place; query = place.name } else { failed = true }
        }
    }
}

// MARK: - One line per stop: "Starts at 9:00 PM, then fade over 30 min, to [color], reached 9:30 PM"

struct StopLine: View {
    static let timeW: CGFloat = 124, takesW: CGFloat = 124, moreW: CGFloat = 22
    static let arrowW: CGFloat = 12, gap: CGFloat = 8
    @EnvironmentObject var engine: Engine
    let stopID: UUID
    let isSelected: Bool
    var onDelete: () -> Void
    var needLocation: () -> Void
    @State private var editing = false
    @State private var hovering = false

    private var index: Int? { engine.settings.stops.firstIndex { $0.id == stopID } }

    private var stop: Binding<Stop> {
        Binding(
            get: { index.map { engine.settings.stops[$0] } ?? Stop(minute: 0, kelvin: 6500) },
            set: { new in
                if let i = index { engine.settings.stops[i] = new }
                if editing && engine.settings.previewWhileEditing { engine.preview = new.tint }
            })
    }

    private var kelvinPosition: Binding<Double> {
        Binding(get: { WarmthScale.position(stop.wrappedValue.kelvin) },
                set: {
                    var k = (WarmthScale.kelvin($0) / 50).rounded() * 50
                    if $0 > 0.995 { k = 6500 }
                    stop.wrappedValue.kelvin = k
                })
    }

    private var timeBinding: Binding<Date> {
        Binding(get: { dateFromMinute(stop.wrappedValue.minute) },
                set: { stop.wrappedValue.minute = minuteFromDate($0) })
    }

    private var anchorBinding: Binding<Anchor> {
        Binding(get: { stop.wrappedValue.anchor }, set: { a in
            var s = stop.wrappedValue
            if a == .clock { s.minute = s.resolvedMinute(engine.sunToday) }  // keep today's time
            s.anchor = a
            s.offset = 0
            stop.wrappedValue = s
            if a != .clock && engine.settings.location == nil { needLocation() }
        })
    }

    /// Today's start time, end time ("fully there by") and the gap to the next stop.
    private var times: (start: Int, end: Int, gap: Int) {
        let all = engine.schedule.sorted
        guard let i = all.firstIndex(where: { $0.id == stopID }) else { return (0, 0, 1440) }
        return (all[i].minute, all[i].minute + Int(Schedule.duration(all, i).rounded()), Int(Schedule.gap(all, i)))
    }

    var body: some View {
        let s = stop.wrappedValue
        let t = times
        HStack(spacing: StopLine.gap) {
            startCell(s, start: t.start).frame(width: StopLine.timeW, alignment: .leading)
            DatePicker("", selection: endBinding, displayedComponents: .hourAndMinute)
                .labelsHidden().datePickerStyle(.field).frame(width: 92)
                .frame(width: StopLine.takesW, alignment: .leading)
                .help(finishHelp(s, t))
            arrow

            GradientSlider(position: kelvinPosition, gradient: WarmthScale.gradient,
                           thumb: Tint(kelvin: s.kelvin, dim: 0).color, onEditing: setEditing)
            VStack(alignment: .trailing, spacing: 0) {
                Text(s.kelvin >= 6500 ? "Normal" : Fmt.kelvin(s.kelvin))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                if s.dim > 0.001 {
                    Text("\(Int((s.dim * 100).rounded()))% dim").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 50, alignment: .trailing)

            Menu {
                Picker("Dim", selection: stop.dim) {
                    Text("No dimming").tag(0.0)
                    ForEach([0.1, 0.2, 0.3, 0.4, 0.5, 0.6], id: \.self) { d in
                        Text("Dim \(Int(d * 100))%").tag(d)
                    }
                }
                Divider()
                Button("Delete Stop", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: StopLine.moreW)
            .opacity(isSelected || hovering ? 1 : 0.35)
            .help("Dim or delete")
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear))
        .onHover { hovering = $0 }
    }

    static let offsetChoices = [-120, -90, -60, -30, 0, 30, 60, 90, 120, 180, 240]

    /// Finish time. Same as start = instant; at or past the next stop = slow fade that
    /// always ends exactly when the next stop starts.
    private var endBinding: Binding<Date> {
        Binding(get: { dateFromMinute(times.end % 1440) },
                set: { d in
                    let t = times
                    let m = ((minuteFromDate(d) - t.start) % 1440 + 1440) % 1440
                    var s = stop.wrappedValue
                    if m == 0 { s.mode = .instant }
                    else if m >= t.gap { s.mode = .gradient }
                    else { s.mode = .fade; s.fadeMinutes = m }
                    stop.wrappedValue = s
                })
    }

    private func finishHelp(_ s: Stop, _ t: (start: Int, end: Int, gap: Int)) -> String {
        switch s.mode {
        case .instant: return "Same as the start time, so it switches instantly"
        case .gradient: return "Finishes when the next stop starts"
        case .fade: return "Fully this color at \(Fmt.time(t.end))"
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary).frame(width: StopLine.arrowW)
    }

    /// Clock time picker, or "Sunset +1 hr (5:56 PM)", plus a menu to switch between them.
    @ViewBuilder private func startCell(_ s: Stop, start: Int) -> some View {
        HStack(spacing: 4) {
            if s.anchor == .clock {
                DatePicker("", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field).frame(width: 92)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(sunShort(s)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(Fmt.time(start)).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            Menu {
                Picker("Starts at", selection: anchorBinding) {
                    Text("A clock time").tag(Anchor.clock)
                    Text("Sunrise").tag(Anchor.sunrise)
                    Text("Sunset").tag(Anchor.sunset)
                }
                .pickerStyle(.inline)
                if s.anchor != .clock {
                    Picker("Offset", selection: stop.offset) {
                        ForEach(StopLine.offsetChoices, id: \.self) { o in
                            Text(offsetLabel(o, s.anchor)).tag(o)
                        }
                    }
                }
            } label: {
                Image(systemName: s.anchor == .clock ? "clock" : (s.anchor == .sunrise ? "sunrise" : "sunset"))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Use a clock time, or follow sunrise or sunset")
        }
    }

    private func offsetLabel(_ o: Int, _ a: Anchor) -> String {
        if o == 0 { return "Exactly at " + a.rawValue }
        return Fmt.duration(abs(o)) + (o < 0 ? " before" : " after")
    }

    private func sunShort(_ s: Stop) -> String {
        let name = s.anchor == .sunrise ? "Sunrise" : "Sunset"
        guard s.offset != 0 else { return name }
        let h = abs(s.offset) / 60, m = abs(s.offset) % 60
        let amt = h > 0 ? (m > 0 ? "\(h)h\(m)m" : "\(h) hr") : "\(m) min"
        return "\(name) \(s.offset < 0 ? "−" : "+")\(amt)"
    }

    private func setEditing(_ e: Bool) {
        editing = e
        if e, engine.settings.previewWhileEditing { engine.preview = stop.wrappedValue.tint }
        if !e { engine.preview = nil }
    }
}
