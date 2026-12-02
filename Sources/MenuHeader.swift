import AppKit

/// Slider track drawn as the warm-to-normal color gradient.
final class GradientSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = NSRect(x: rect.minX, y: rect.midY - 3.5, width: rect.width, height: 7)
        let path = NSBezierPath(roundedRect: bar, xRadius: 3.5, yRadius: 3.5)
        let colors = stride(from: 0.0, through: 1.0, by: 0.1).map { p -> NSColor in
            let m = ColorMath.whitePoint(kelvin: WarmthScale.kelvin(p))
            return NSColor(srgbRed: m.r, green: m.g, blue: m.b, alpha: 1)
        }
        NSGradient(colors: colors)?.draw(in: path, angle: 0)
        NSColor.black.withAlphaComponent(0.25).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// The top of the menu: what's happening + a slider for the color in effect right now.
@MainActor
final class MenuHeaderView: NSView {
    private let title = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")
    private let sentence = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let engine: Engine

    init(engine: Engine) {
        self.engine = engine
        super.init(frame: NSRect(x: 0, y: 0, width: 290, height: 104))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.stringValue = "Dusk"
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        value.textColor = .secondaryLabelColor
        value.alignment = .right
        sentence.font = .systemFont(ofSize: 12)
        sentence.textColor = .secondaryLabelColor
        caption.font = .systemFont(ofSize: 10.5)
        caption.textColor = .secondaryLabelColor
        slider.cell = GradientSliderCell()
        slider.minValue = 0; slider.maxValue = 1
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slid)
        for v in [title, value, sentence, caption, slider] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            value.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            value.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            sentence.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            sentence.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            sentence.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            slider.topAnchor.constraint(equalTo: sentence.bottomAnchor, constant: 10),
            caption.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            caption.topAnchor.constraint(equalTo: slider.bottomAnchor, constant: 4),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let now = Date()
        let sched = engine.schedule
        if let p = engine.pausedUntil, engine.isPaused {
            value.stringValue = "Now: Normal"
            sentence.stringValue = p == .distantFuture ? "Disabled." : "Disabled until \(Fmt.time(Int(Schedule.minuteOfDay(p))))."
        } else if engine.disabledForFrontApp, let name = engine.frontmostName {
            value.stringValue = "Now: Normal"
            sentence.stringValue = "Off while \(name) is in front."
        } else {
            let t = sched.tint(at: now)
            value.stringValue = "Now: " + (t.isNeutral ? "Normal" : Fmt.kelvin(t.kelvin))
            sentence.stringValue = sched.sentence(at: now)
        }
        if let cur = sched.currentStop(at: now) {
            slider.doubleValue = WarmthScale.position(cur.kelvin)
            slider.isEnabled = !engine.isPaused
            caption.stringValue = "Drag to change your \(Fmt.time(cur.minute)) color"
        } else {
            slider.isEnabled = false
            caption.stringValue = "Add stops in Preferences"
        }
    }

    @objc private func slid() {
        var k = (WarmthScale.kelvin(slider.doubleValue) / 50).rounded() * 50
        if slider.doubleValue > 0.995 { k = 6500 }
        engine.setCurrentStopKelvin(k)
        refresh()
    }
}
