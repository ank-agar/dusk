import Foundation
var fails = 0
func check(_ c: Bool, _ msg: String) { if !c { fails += 1; print("FAIL:", msg) } }
func near(_ a: Double, _ b: Double, _ tol: Double = 1) -> Bool { abs(a - b) <= tol }
func S(_ items: [(Int, Double, Double, FadeMode, Int)]) -> Schedule { Schedule(stops: Presets.make(items)) }

// "Only from x to y": 9pm-7am at 2700, instant
var s = S([(21*60, 2700, 0, .instant, 0), (7*60, 6500, 0, .instant, 0)])
check(near(s.tint(atMinute: 20*60+59).kelvin, 6500), "before 9pm normal")
check(near(s.tint(atMinute: 21*60).kelvin, 2700), "9pm warm")
check(near(s.tint(atMinute: 3*60).kelvin, 2700), "3am warm (wraps midnight)")
check(near(s.tint(atMinute: 7*60).kelvin, 6500), "7am normal")
check(s.tint(atMinute: 12*60).isNeutral, "noon neutral")

// Fade: 9pm fade 60 min to 2700 from 6500
s = S([(21*60, 2700, 0, .fade, 60), (7*60, 6500, 0, .fade, 30)])
let mid = s.tint(atMinute: 21*60+30).kelvin
check(mid < 6500 && mid > 2700, "mid fade between: \(mid)")
check(near(s.tint(atMinute: 22*60).kelvin, 2700), "fade done at 10pm")
check(near(s.tint(atMinute: 7*60+15).kelvin, 1e6/((1e6/2700+1e6/6500)/2), 5), "morning fade midpoint in mired: \(s.tint(atMinute: 7*60+15).kelvin)")

// Gradient + steps: x..y one yellowness, then more yellow after z, gradient
s = S([(7*60, 6500, 0, .fade, 30), (20*60, 3400, 0, .fade, 30), (22*60, 1800, 0.2, .gradient, 0), (1*60, 1800, 0.2, .instant, 0)])
check(near(s.tint(atMinute: 21*60).kelvin, 3400), "holds 3400 at 9pm")
let g1 = s.tint(atMinute: 22*60+60).kelvin, g2 = s.tint(atMinute: 23*60+30).kelvin
check(g1 < 3400 && g2 < g1 && g2 > 1800, "gradient monotone \(g1) \(g2)")
check(near(s.tint(atMinute: 60).kelvin, 1800) && near(s.tint(atMinute: 60).dim, 0.2, 0.001), "arrives at 1am")
check(near(s.tint(atMinute: 4*60).kelvin, 1800), "holds through night")
// Gradient linear in mired: halfway point
let half = s.tint(atMinute: 23*60+30).kelvin
check(near(1e6/half, (1e6/3400+1e6/1800)/2, 1), "gradient midpoint mired")

// Fade longer than gap gets capped
s = S([(21*60, 2700, 0, .fade, 300), (22*60, 1900, 0, .instant, 0), (7*60, 6500, 0, .instant, 0)])
check(near(s.tint(atMinute: 21*60+59.99).kelvin, 2700, 5), "capped fade completes before next stop")
check(near(s.tint(atMinute: 22*60).kelvin, 1900), "next stop instant")

// Same-minute stops, single stop, empty
s = S([(600, 3000, 0, .instant, 0), (600, 2000, 0, .instant, 0), (1200, 6500, 0, .instant, 0)])
check(near(s.tint(atMinute: 700).kelvin, 2000), "same minute: later wins")
check(near(S([(5, 3000, 0, .fade, 30)]).tint(atMinute: 900).kelvin, 3000), "single stop constant")
check(Schedule(stops: []).tint(atMinute: 3).isNeutral, "empty neutral")
// Continuity: no jumps bigger than expected for fade schedules
for preset in [Presets.fromFlux, Presets.stepped, Presets.longGradient, Presets.nightOnly] {
    let sc = Schedule(stops: preset)
    var prev = sc.tint(atMinute: 0)
    var maxJump = 0.0
    for i in 1...2880 { let t = sc.tint(atMinute: Double(i)/2); maxJump = max(maxJump, prev.distance(to: t)); prev = t }
    check(maxJump < 0.5, "preset continuity jump \(maxJump)")
    print("preset ok, max per-30s step \(String(format: "%.3f", maxJump)); status 11pm:", sc.status(at: Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date())!))
}
// Color table sanity
let w = ColorMath.whitePoint(kelvin: 1800); check(near(w.g, 0.5533, 0.001) && near(w.b, 0.2017, 0.001), "f.lux match 1800")
check(ColorMath.whitePoint(kelvin: 6500) == (1,1,1), "6500 identity")
print(fails == 0 ? "ALL PASS" : "\(fails) FAILURES")
// Sun anchors
let sunT = SunTimes(sunrise: 400, sunset: 1000)
var anchored = Schedule(stops: [Stop(minute: 0, kelvin: 6500, anchor: .sunrise, offset: -30), Stop(minute: 0, kelvin: 2700, mode: .instant, anchor: .sunset, offset: 60)], sun: sunT)
check(anchored.sorted.map(\.minute) == [370, 1060], "sun anchors resolve: \(anchored.sorted.map(\.minute))")
check(near(anchored.tint(atMinute: 1100).kelvin, 2700), "after sunset+1h warm")
anchored = Schedule(stops: [Stop(minute: 0, kelvin: 2700, anchor: .sunset, offset: 600)], sun: sunT)
check(anchored.sorted[0].minute == 160, "offset wraps past midnight")
let old = try! JSONDecoder().decode(Stop.self, from: #"{"minute": 5, "kelvin": 3000}"#.data(using: .utf8)!)
check(old.anchor == .clock && old.mode == .fade, "old settings decode")
check(Stop(minute: 0, kelvin: 1, anchor: .sunset, offset: -90).anchorLabel == "1 hr 30 min before sunset", "label")
print(fails == 0 ? "SUN TESTS PASS" : "\(fails) FAILURES")
