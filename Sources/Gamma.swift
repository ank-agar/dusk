import CoreGraphics
import Foundation

/// Writes tint into every display's gamma table (the same mechanism f.lux uses).
final class Gamma {
    /// DUSK_NO_GAMMA=1 runs the app without touching the screen (screenshots, demos).
    static let disabled = ProcessInfo.processInfo.environment["DUSK_NO_GAMMA"] != nil
    private var bases: [CGDirectDisplayID: (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])] = [:]
    private var neutralApplied = false
    private(set) var lastApplied: Tint?

    init() { recaptureBases() }

    static func displays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return [] }
        return Array(ids.prefix(Int(n)))
    }

    /// Reset to the system's ColorSync curves and remember them as the base we tint on top of.
    func recaptureBases() {
        guard !Gamma.disabled else { return }
        CGDisplayRestoreColorSyncSettings()
        bases.removeAll()
        for d in Gamma.displays() { capture(d) }
        neutralApplied = true
        lastApplied = nil
    }

    private func capture(_ d: CGDirectDisplayID) {
        let cap = CGDisplayGammaTableCapacity(d)
        guard cap > 1 else { return }
        var r = [CGGammaValue](repeating: 0, count: Int(cap)), g = r, b = r
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(d, cap, &r, &g, &b, &count) == .success, count > 1 else { return }
        let n = Int(count)
        bases[d] = (Array(r.prefix(n)), Array(g.prefix(n)), Array(b.prefix(n)))
    }

    func apply(_ tint: Tint) {
        guard !Gamma.disabled else { lastApplied = tint; return }
        if tint.isNeutral {
            if !neutralApplied { CGDisplayRestoreColorSyncSettings(); neutralApplied = true }
            lastApplied = tint
            return
        }
        let m = ColorMath.multipliers(tint)
        for d in Gamma.displays() {
            if bases[d] == nil { capture(d) }   // new display: its current table should still be the system one
            guard let base = bases[d] else { continue }
            let r = base.r.map { $0 * CGGammaValue(m.r) }
            let g = base.g.map { $0 * CGGammaValue(m.g) }
            let b = base.b.map { $0 * CGGammaValue(m.b) }
            CGSetDisplayTransferByTable(d, UInt32(r.count), r, g, b)
        }
        neutralApplied = false
        lastApplied = tint
    }

    func restore() {
        guard !Gamma.disabled else { return }
        CGDisplayRestoreColorSyncSettings()
        neutralApplied = true
        lastApplied = .neutral
    }
}
