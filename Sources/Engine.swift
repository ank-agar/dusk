import AppKit
import Combine

struct Settings: Codable, Equatable {
    var stops: [Stop] = Presets.fromFlux
    var disabledApps: [String: String] = [:]      // bundle id -> app name
    var quitFluxOnLaunch: Bool = true
    var previewWhileEditing: Bool = true
    var location: Place?
}

@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published var settings: Settings { didSet { if settings != oldValue { save(); refresh() } } }
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var frontmostBundleID: String?
    @Published private(set) var frontmostName: String?
    private(set) var shown: Tint = .neutral          // what is on screen right now (not @Published: changes at 60fps)
    @Published private(set) var previewing24h = false
    @Published var fluxRunning = false
    @Published var now = Date()

    /// Set by the UI while scrubbing the timeline or dragging a slider.
    var preview: Tint? { didSet { if preview != oldValue { refresh(animated: preview == nil) } } }

    let gamma = Gamma()
    private var tickTimer: Timer?
    private var animTimer: Timer?
    private var preview24Timer: Timer?
    private var lastForcedApply = Date.distantPast

    var schedule: Schedule { Schedule(stops: settings.stops, sun: sunToday) }

    /// Today's sunrise/sunset for the saved location (fallback 7 AM / 6 PM if none).
    var sunToday: SunTimes {
        guard let p = settings.location,
              let t = Sun.times(on: Date(), latitude: p.latitude, longitude: p.longitude) else { return .fallback }
        return t
    }
    var usesSun: Bool { settings.stops.contains { $0.anchor != .clock } }

    /// f.lux's saved ZIP/city, used only to pre-fill the location box.
    static var fluxLocationText: String {
        let d = UserDefaults(suiteName: "org.herf.Flux")
        if let s = d?.string(forKey: "locationTextField") { return s }
        if let n = d?.object(forKey: "locationTextField") as? NSNumber { return n.stringValue }
        return ""
    }

    var isPaused: Bool { if let p = pausedUntil { return p > Date() } else { return false } }
    var disabledForFrontApp: Bool {
        guard let id = frontmostBundleID else { return false }
        return settings.disabledApps[id] != nil
    }

    private static var fileURL: URL {
        // DUSK_SETTINGS lets a second copy run against a demo file (used for screenshots).
        if let p = ProcessInfo.processInfo.environment["DUSK_SETTINGS"] { return URL(fileURLWithPath: p) }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dusk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("settings.json")
    }
    static var settingsPath: String { fileURL.path }

    private init() {
        if let data = try? Data(contentsOf: Engine.fileURL),
           let s = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = s
        } else {
            settings = Settings()
        }
        if let p = UserDefaults.standard.object(forKey: "pausedUntil") as? Date, p > Date() { pausedUntil = p }
    }

    func start() {
        save()
        let ws = NSWorkspace.shared
        let nc = ws.notificationCenter
        if let app = ws.frontmostApplication { frontmostBundleID = app.bundleIdentifier; frontmostName = app.localizedName }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                self.frontmostBundleID = app.bundleIdentifier
                self.frontmostName = app.localizedName
                self.refresh()
            }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkFlux() }
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysChanged() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
        checkFlux()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
        // Fade in from neutral on launch instead of snapping.
        shown = .neutral
        refresh(animated: true)
    }

    // MARK: - Core loop

    /// The tint the schedule wants right now (ignoring previews).
    var scheduledTarget: Tint {
        if isPaused || disabledForFrontApp { return .neutral }
        return schedule.tint(at: Date())
    }

    private var target: Tint { preview ?? scheduledTarget }

    private func tick() {
        now = Date()
        if let p = pausedUntil, p <= now { resume() ; return }
        if animTimer != nil || previewing24h { return }
        let t = target
        // Re-apply periodically even if nothing changed, in case macOS reset the tables.
        if t != shown || now.timeIntervalSince(lastForcedApply) > 10 {
            refresh()
        }
    }

    func refresh(animated: Bool = true) {
        if previewing24h && preview == nil { return }
        let t = target
        if animated && preview == nil && shown.distance(to: t) > 0.15 {
            animate(to: t)
        } else {
            animTimer?.invalidate(); animTimer = nil
            set(t)
        }
    }

    private func set(_ t: Tint) {
        shown = t
        gamma.apply(t)
        lastForcedApply = Date()
    }

    private func animate(to end: Tint) {
        animTimer?.invalidate()
        let start = shown
        let began = Date()
        let duration = min(2.0, 0.6 + start.distance(to: end) * 0.25)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tm in
            MainActor.assumeIsolated {
                guard let self else { tm.invalidate(); return }
                let p = min(Date().timeIntervalSince(began) / duration, 1)
                let e = p * p * (3 - 2 * p)
                // Aim at the live target so a long animation still lands in the right place.
                self.set(Tint.mix(start, self.preview ?? self.scheduledTarget, e))
                if p >= 1 { tm.invalidate(); self.animTimer = nil }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func displaysChanged() {
        // macOS often resets gamma tables after wake / display changes. Re-capture
        // the clean system curves and re-apply, a couple of times to be safe.
        for delay in [0.5, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.gamma.recaptureBases()
                    self.set(self.shown)
                    self.refresh()
                }
            }
        }
    }

    // MARK: - Commands

    func pause(for seconds: TimeInterval?) {
        pausedUntil = seconds.map { Date().addingTimeInterval($0) } ?? .distantFuture
        UserDefaults.standard.set(pausedUntil, forKey: "pausedUntil")
        refresh()
    }

    func resume() {
        pausedUntil = nil
        UserDefaults.standard.removeObject(forKey: "pausedUntil")
        refresh()
    }

    /// The menu's slider: change the color of the stop that's in effect right now.
    func setCurrentStopKelvin(_ k: Double) {
        guard let cur = schedule.currentStop(at: Date()),
              let i = settings.stops.firstIndex(where: { $0.id == cur.id }) else { return }
        settings.stops[i].kelvin = k
        refresh(animated: false)
    }

    /// Next time the schedule returns to a normal screen (for "Disable until morning").
    func nextNormalTime() -> Date? {
        let now = Date()
        for step in stride(from: 5.0, through: 1440, by: 5) {
            let d = now.addingTimeInterval(step * 60)
            if schedule.tint(at: d).isNeutral { return d }
        }
        return nil
    }

    func toggleDisabledForFrontApp() {
        guard let id = frontmostBundleID else { return }
        if settings.disabledApps[id] != nil { settings.disabledApps[id] = nil }
        else { settings.disabledApps[id] = frontmostName ?? id }
    }

    /// Fast-forward through the whole day on screen, like f.lux's preview.
    func preview24Hours(seconds: Double = 12) {
        stopPreview24()
        previewing24h = true
        let startMin = Schedule.minuteOfDay(Date())
        let began = Date()
        let sched = schedule
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] tm in
            MainActor.assumeIsolated {
                guard let self else { tm.invalidate(); return }
                let p = Date().timeIntervalSince(began) / seconds
                if p >= 1 { self.stopPreview24(); return }
                let m = startMin + p * 1440
                self.previewClockMinute = m
                self.set(sched.tint(atMinute: m))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        preview24Timer = timer
    }

    @Published var previewClockMinute: Double?
    /// Lets scripts drive the editor window ("expandAll", "collapseAll").
    @Published var uiCommand: String?

    func stopPreview24() {
        preview24Timer?.invalidate(); preview24Timer = nil
        if previewing24h {
            previewing24h = false
            previewClockMinute = nil
            refresh()
        }
    }

    func checkFlux() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "org.herf.Flux")
        if settings.quitFluxOnLaunch && !running.isEmpty {
            running.forEach { $0.terminate() }
            // f.lux leaves its tint behind for a moment; put ours back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.gamma.recaptureBases(); self.set(self.shown)
                    self.fluxRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "org.herf.Flux").isEmpty
                }
            }
        }
        fluxRunning = !running.isEmpty && !settings.quitFluxOnLaunch
    }

    func quitFlux() {
        NSRunningApplication.runningApplications(withBundleIdentifier: "org.herf.Flux").forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated { self?.gamma.recaptureBases(); self?.checkFlux(); self?.refresh() }
        }
    }

    func shutdown() {
        animTimer?.invalidate(); preview24Timer?.invalidate(); tickTimer?.invalidate()
        gamma.restore()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(settings) { try? data.write(to: Engine.fileURL, options: .atomic) }
    }
}
