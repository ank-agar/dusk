import Foundation

/// Converts a color temperature into gamma-table multipliers.
/// The curve was sampled from f.lux itself on this Mac (2026-11-18), so a given
/// Kelvin value looks the same in Dusk as it did in f.lux.
enum ColorMath {
    static let minKelvin: Double = 1000
    static let maxKelvin: Double = 6500

    private static let table: [(k: Double, g: Double, b: Double)] = [
        (1000, 0.2556, 0.1000), (1200, 0.3606, 0.1000), (1500, 0.4707, 0.1219),
        (1800, 0.5533, 0.2017), (1900, 0.5768, 0.2279), (2100, 0.6193, 0.2797),
        (2300, 0.6566, 0.3301), (2500, 0.6898, 0.3789), (2700, 0.7194, 0.4259),
        (3000, 0.7584, 0.4929), (3400, 0.8023, 0.5753), (3800, 0.8388, 0.6501),
        (4200, 0.8696, 0.7179), (4600, 0.8958, 0.7792), (5000, 0.9182, 0.8347),
        (5600, 0.9677, 0.9449), (6000, 0.9873, 0.9838), (6500, 1.0000, 1.0000),
    ]

    /// RGB multipliers (0...1) for white at this temperature, red always 1.
    static func whitePoint(kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let k = min(max(kelvin, minKelvin), maxKelvin)
        for i in 1..<table.count where k <= table[i].k {
            let a = table[i - 1], c = table[i]
            let t = (k - a.k) / (c.k - a.k)
            return (1, a.g + (c.g - a.g) * t, a.b + (c.b - a.b) * t)
        }
        return (1, 1, 1)
    }

    /// Final per-channel multipliers including dimming.
    static func multipliers(_ tint: Tint) -> (r: Double, g: Double, b: Double) {
        let w = whitePoint(kelvin: tint.kelvin)
        let f = 1 - min(max(tint.dim, 0), 0.9)
        return (w.r * f, w.g * f, w.b * f)
    }

    static func name(forKelvin k: Double) -> String {
        switch k {
        case ..<1300: return "Ember"
        case ..<2000: return "Candle"
        case ..<2800: return "Incandescent"
        case ..<3500: return "Halogen"
        case ..<4400: return "Fluorescent"
        case ..<6000: return "Soft daylight"
        default: return "Off (daylight)"
        }
    }
}
