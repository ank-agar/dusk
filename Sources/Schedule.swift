import Foundation

/// What the screen looks like at one instant.
struct Tint: Equatable {
    var kelvin: Double
    var dim: Double   // 0 = full brightness, 0.5 = half as bright

    static let neutral = Tint(kelvin: 6500, dim: 0)
    var isNeutral: Bool { kelvin >= 6499 && dim <= 0.001 }

    /// Interpolate in mired (1e6 / K) space, which is closer to how warmth is perceived.
    static func mix(_ a: Tint, _ b: Tint, _ t: Double) -> Tint {
        let t = min(max(t, 0), 1)
        let ma = 1e6 / a.kelvin, mb = 1e6 / b.kelvin
        return Tint(kelvin: 1e6 / (ma + (mb - ma) * t), dim: a.dim + (b.dim - a.dim) * t)
    }

    /// Rough "how different do these look" measure, used to decide when to animate.
    func distance(to o: Tint) -> Double {
        abs(1e6 / kelvin - 1e6 / o.kelvin) / 100 + abs(dim - o.dim) * 5
    }
}

enum FadeMode: String, Codable, CaseIterable, Identifiable {
    case instant    // jump at the stop time
    case fade       // start at the stop time, take fadeMinutes to arrive
    case gradient   // spread the change evenly all the way until the next stop
    var id: String { rawValue }
    var label: String {
        switch self {
        case .instant: return "Instantly"
        case .fade: return "Fade"
        case .gradient: return "Gradient to next stop"
        }
    }
}

/// What a stop's start time is tied to.
enum Anchor: String, Codable, CaseIterable {
    case clock, sunrise, sunset
}

struct Stop: Codable, Identifiable, Equatable {
    var id = UUID()
    var minute: Int            // clock stops: minutes after midnight, 0..<1440
    var kelvin: Double         // 1000...6500 (6500 = no tint)
    var dim: Double = 0        // 0...0.8
    var mode: FadeMode = .fade
    var fadeMinutes: Int = 30
    var anchor: Anchor = .clock
    var offset: Int = 0        // sun stops: minutes before (-) / after (+) sunrise or sunset

    var tint: Tint { Tint(kelvin: kelvin, dim: dim) }

    init(id: UUID = UUID(), minute: Int, kelvin: Double, dim: Double = 0, mode: FadeMode = .fade,
         fadeMinutes: Int = 30, anchor: Anchor = .clock, offset: Int = 0) {
        self.id = id; self.minute = minute; self.kelvin = kelvin; self.dim = dim; self.mode = mode
        self.fadeMinutes = fadeMinutes; self.anchor = anchor; self.offset = offset
    }

    // Older settings files have no anchor/offset; default them.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        minute = try c.decode(Int.self, forKey: .minute)
        kelvin = try c.decode(Double.self, forKey: .kelvin)
        dim = try c.decodeIfPresent(Double.self, forKey: .dim) ?? 0
        mode = try c.decodeIfPresent(FadeMode.self, forKey: .mode) ?? .fade
        fadeMinutes = try c.decodeIfPresent(Int.self, forKey: .fadeMinutes) ?? 30
        anchor = try c.decodeIfPresent(Anchor.self, forKey: .anchor) ?? .clock
        offset = try c.decodeIfPresent(Int.self, forKey: .offset) ?? 0
    }

    /// Start time today, given today's sun times.
    func resolvedMinute(_ sun: SunTimes) -> Int {
        switch anchor {
        case .clock: return minute
        case .sunrise: return ((sun.sunrise + offset) % 1440 + 1440) % 1440
        case .sunset: return ((sun.sunset + offset) % 1440 + 1440) % 1440
        }
    }

    /// "Sunset", "1 hr after sunset", "30 min before sunrise"
    var anchorLabel: String {
        guard anchor != .clock else { return Fmt.time(minute) }
        let name = anchor == .sunrise ? "sunrise" : "sunset"
        if offset == 0 { return name.capitalized }
        return "\(Fmt.duration(abs(offset))) \(offset < 0 ? "before" : "after") \(name)"
    }
}

struct Schedule {
    /// Stops with sun-anchored times already turned into today's clock times.
    var stops: [Stop]
    var sun: SunTimes

    init(stops: [Stop], sun: SunTimes = .fallback) {
        self.sun = sun
        self.stops = stops.map { var r = $0; r.minute = $0.resolvedMinute(sun); return r }
    }

    var sorted: [Stop] { stops.sorted { $0.minute < $1.minute } }

    /// Length (minutes) of the window that starts at stop i and ends at the next stop.
    static func gap(_ s: [Stop], _ i: Int) -> Double {
        guard s.count > 1 else { return 1440 }
        let next = s[(i + 1) % s.count].minute
        var g = Double((next - s[i].minute + 1440) % 1440)
        if g == 0 && i == s.count - 1 { g = 1440 }   // only one distinct time
        return g
    }

    /// How long stop i's change takes (never longer than the gap to the next stop,
    /// so every change is finished before the next one starts).
    static func duration(_ s: [Stop], _ i: Int) -> Double {
        let g = gap(s, i)
        switch s[i].mode {
        case .instant: return 0
        case .fade: return min(Double(max(s[i].fadeMinutes, 0)), g)
        case .gradient: return g
        }
    }

    /// Tint at a time of day, in minutes after midnight (fractional OK).
    func tint(atMinute t0: Double) -> Tint {
        let s = sorted
        guard !s.isEmpty else { return .neutral }
        if s.count == 1 { return s[0].tint }
        let t = (t0.truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)
        var i = s.lastIndex(where: { Double($0.minute) <= t }) ?? (s.count - 1)
        // Several stops at the same minute: the last one wins.
        while i + 1 < s.count && s[i + 1].minute == s[i].minute { i += 1 }
        let prev = s[(i - 1 + s.count) % s.count]
        let elapsed = (t - Double(s[i].minute) + 1440).truncatingRemainder(dividingBy: 1440)
        let d = Schedule.duration(s, i)
        guard d > 0 else { return s[i].tint }
        var p = min(elapsed / d, 1)
        if s[i].mode == .fade { p = p * p * (3 - 2 * p) }   // ease in and out
        return Tint.mix(prev.tint, s[i].tint, p)
    }

    func tint(at date: Date) -> Tint { tint(atMinute: Schedule.minuteOfDay(date)) }

    static func minuteOfDay(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        return Double(c.hour! * 60 + c.minute!) + (Double(c.second!) + Double(c.nanosecond!) / 1e9) / 60
    }

    /// The stop whose change is currently in effect (or in progress).
    func currentStop(at date: Date) -> Stop? {
        let s = sorted
        guard !s.isEmpty else { return nil }
        let t = Schedule.minuteOfDay(date)
        var i = s.lastIndex(where: { Double($0.minute) <= t }) ?? (s.count - 1)
        while i + 1 < s.count && s[i + 1].minute == s[i].minute { i += 1 }
        return s[i]
    }

    /// One friendly sentence, f.lux style.
    func sentence(at date: Date) -> String {
        let s = sorted
        guard s.count > 1 else { return s.isEmpty ? "No schedule yet." : "Same color all day." }
        let t = Schedule.minuteOfDay(date)
        var i = s.lastIndex(where: { Double($0.minute) <= t }) ?? (s.count - 1)
        while i + 1 < s.count && s[i + 1].minute == s[i].minute { i += 1 }
        let elapsed = (t - Double(s[i].minute) + 1440).truncatingRemainder(dividingBy: 1440)
        let d = Schedule.duration(s, i)
        let target = s[i].tint.isNeutral ? "normal" : Fmt.kelvin(s[i].kelvin)
        if d > 0 && elapsed < d {
            let done = Fmt.time(s[i].minute + Int(d.rounded()))
            return "Shifting to \(target), done by \(done)."
        }
        let n = s[(i + 1) % s.count]
        return s[i].tint.isNeutral ? "Normal screen until \(Fmt.time(n.minute))."
                                   : "Warm light (\(target)) until \(Fmt.time(n.minute))."
    }

    /// Human description of what is happening now / next.
    func status(at date: Date) -> String {
        let s = sorted
        guard s.count > 1 else { return s.isEmpty ? "No stops" : "Constant all day" }
        let t = Schedule.minuteOfDay(date)
        var i = s.lastIndex(where: { Double($0.minute) <= t }) ?? (s.count - 1)
        while i + 1 < s.count && s[i + 1].minute == s[i].minute { i += 1 }
        let elapsed = (t - Double(s[i].minute) + 1440).truncatingRemainder(dividingBy: 1440)
        let d = Schedule.duration(s, i)
        if d > 0 && elapsed < d {
            let endMin = (s[i].minute + Int(d.rounded())) % 1440
            return "Changing to \(Fmt.tint(s[i].tint)) until \(Fmt.time(endMin))"
        }
        let n = s[(i + 1) % s.count]
        return "Next: \(Fmt.tint(n.tint)) at \(Fmt.time(n.minute))"
    }
}

enum Fmt {
    static func time(_ minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        let h = m / 60, mm = m % 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return String(format: "%d:%02d %@", h12, mm, h < 12 ? "AM" : "PM")
    }
    static func kelvin(_ k: Double) -> String {
        let n = NumberFormatter(); n.numberStyle = .decimal; n.maximumFractionDigits = 0
        return (n.string(from: NSNumber(value: (k / 10).rounded() * 10)) ?? "\(Int(k))") + "K"
    }
    /// "Off" for the no-tint setting, otherwise "2,700K" (plus dimming if any).
    static func tint(_ t: Tint, long: Bool = false) -> String {
        if t.isNeutral { return long ? "Normal screen" : "Normal" }
        let d = t.dim > 0.005 ? " · \(Int((t.dim * 100).rounded()))% dimmer" : ""
        return (t.kelvin >= 6499 ? "Normal color" : kelvin(t.kelvin)) + d
    }
    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }
}

enum Presets {
    static func make(_ items: [(Int, Double, Double, FadeMode, Int)]) -> [Stop] {
        items.map { Stop(minute: $0.0, kelvin: $0.1, dim: $0.2, mode: $0.3, fadeMinutes: $0.4) }
    }
    /// Default schedule: normal at 6 AM, 5600K at 5 PM, a slow fade to 2700K, then 1800K at 10:30 PM.
    static var fromFlux: [Stop] { make([
        (6 * 60, 6500, 0, .fade, 30),
        (17 * 60, 5600, 0, .fade, 60),
        (20 * 60, 2700, 0, .gradient, 0),
        (22 * 60 + 30, 1800, 0, .fade, 30),
    ]) }
    /// Like f.lux: normal at sunrise, warm at sunset, warmest at bedtime.
    static var followSun: [Stop] { [
        Stop(minute: 7 * 60, kelvin: 6500, mode: .fade, fadeMinutes: 60, anchor: .sunrise),
        Stop(minute: 18 * 60, kelvin: 3400, mode: .fade, fadeMinutes: 60, anchor: .sunset),
        Stop(minute: 22 * 60, kelvin: 1900, mode: .fade, fadeMinutes: 60),
    ] }
    static var nightOnly: [Stop] { make([
        (21 * 60, 2700, 0, .fade, 20),
        (7 * 60, 6500, 0, .fade, 20),
    ]) }
    static var longGradient: [Stop] { make([
        (7 * 60, 6500, 0, .fade, 30),
        (18 * 60, 1900, 0.1, .gradient, 0),
        (0, 1900, 0.1, .instant, 0),
    ]) }
    static var stepped: [Stop] { make([
        (7 * 60, 6500, 0, .fade, 30),
        (19 * 60, 4200, 0, .fade, 30),
        (21 * 60, 3000, 0, .fade, 30),
        (23 * 60, 1900, 0.15, .fade, 30),
    ]) }
}
