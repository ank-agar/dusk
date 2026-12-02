import AppKit
import SwiftUI

@main
struct DuskMain {
    static func main() {
        // Only one copy at a time (login item + manual launch).
        let mine = Bundle.main.bundleIdentifier ?? "io.github.ank-agar.dusk"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: mine)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        let demo = ProcessInfo.processInfo.environment["DUSK_SETTINGS"] != nil
        if !demo, let other = others.first {
            DistributedNotificationCenter.default().postNotificationName(
                .init("io.github.ank-agar.dusk.open"), object: nil, userInfo: nil, deliverImmediately: true)
            _ = other
            exit(0)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private let engine = Engine.shared
    private var iconObserver: Any?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        engine.start()
        updateIcon()
        iconObserver = engine.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateIcon() } }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("io.github.ank-agar.dusk.open"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openSchedule() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("io.github.ank-agar.dusk.command" + (ProcessInfo.processInfo.environment["DUSK_CHANNEL"] ?? "")), object: nil, queue: .main) { [weak self] n in
            let cmd = n.object as? String ?? ""
            MainActor.assumeIsolated { self?.handle(command: cmd) }
        }
        if !UserDefaults.standard.bool(forKey: "didFirstRun") {
            UserDefaults.standard.set(true, forKey: "didFirstRun")
            openSchedule()
        }
    }

    func applicationWillTerminate(_ note: Notification) { engine.shutdown() }

    private func updateIcon() {
        let name: String
        if engine.isPaused || engine.disabledForFrontApp { name = "pause.circle" }
        else if engine.shown.isNeutral { name = "sun.max" }
        else if engine.shown.kelvin < 3000 { name = "moon.stars" }
        else { name = "sun.haze" }
        if statusItem.button?.image?.accessibilityDescription != name {
            let img = NSImage(systemSymbolName: name, accessibilityDescription: name)
            img?.isTemplate = true
            statusItem.button?.image = img
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem()
        header.view = MenuHeaderView(engine: engine)
        menu.addItem(header)
        menu.addItem(.separator())

        if engine.isPaused {
            menu.addItem(item("Turn Dusk Back On", #selector(resume)))
        } else {
            let disable = NSMenuItem(title: "Disable", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.addItem(item("For an Hour", #selector(pause1h)))
            if let until = engine.nextNormalTime(), !engine.schedule.tint(at: Date()).isNeutral {
                let i = item("Until \(Fmt.time(Int(Schedule.minuteOfDay(until))))", #selector(pauseUntilNormal))
                sub.addItem(i)
            }
            sub.addItem(item("Until I Turn It Back On", #selector(pauseForever)))
            if let name = engine.frontmostName, let id = engine.frontmostBundleID, id != Bundle.main.bundleIdentifier {
                sub.addItem(.separator())
                let i = item("For \(name)", #selector(toggleApp))
                i.state = engine.disabledForFrontApp ? .on : .off
                sub.addItem(i)
            }
            disable.submenu = sub
            menu.addItem(disable)
        }
        menu.addItem(engine.previewing24h ? item("Stop Preview", #selector(stopPreview))
                                          : item("Preview 24 Hours", #selector(preview24)))
        menu.addItem(.separator())
        menu.addItem(item("Preferences…", #selector(openSchedule), key: ","))
        if engine.fluxRunning {
            menu.addItem(item("Quit f.lux (it fights Dusk)", #selector(quitFlux)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit Dusk", #selector(quit), key: "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.isEnabled = false; return i
    }
    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key); i.target = self; return i
    }

    @objc private func resume() { engine.resume(); updateIcon() }
    @objc private func pause1h() { engine.pause(for: 3600); updateIcon() }
    @objc private func pauseForever() { engine.pause(for: nil); updateIcon() }
    @objc private func pauseUntilNormal() {
        if let d = engine.nextNormalTime() { engine.pause(for: d.timeIntervalSinceNow) }
        updateIcon()
    }
    @objc private func toggleApp() { engine.toggleDisabledForFrontApp(); updateIcon() }
    @objc private func preview24() { engine.preview24Hours() }
    @objc private func stopPreview() { engine.stopPreview24() }
    @objc private func quitFlux() { engine.quitFlux() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Commands from other apps / scripts, e.g.
    /// `dusk-cli toggle` or Hammerspoon: hs.distributednotifications.post("io.github.ank-agar.dusk.command", "toggle")
    func handle(command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        switch parts.first ?? "" {
        case "open": openSchedule()
        case "toggle": engine.isPaused ? engine.resume() : engine.pause(for: nil)
        case "pause": engine.pause(for: parts.count > 1 ? (Double(parts[1]) ?? 60) * 60 : nil)
        case "resume": engine.resume()
        case "preview24": engine.preview24Hours()
        case "previewMinute": engine.preview = parts.count > 1 ? Double(parts[1]).map { engine.schedule.tint(atMinute: $0) } : nil
        case "clearPreview": engine.preview = nil
        case "snapshot": if parts.count > 1 { snapshot(to: parts[1]) }
        case "close": window?.close()
        case "snapshotMenu":
            if parts.count > 1 {
                let v = MenuHeaderView(engine: engine)
                v.appearance = NSApp.effectiveAppearance
                let box = NSView(frame: v.frame); box.wantsLayer = true
                box.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                box.appearance = NSApp.effectiveAppearance
                box.addSubview(v); box.layoutSubtreeIfNeeded()
                if let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) {
                    box.cacheDisplay(in: box.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
                }
            }
        case "ui": openSchedule(); engine.uiCommand = parts.count > 1 ? parts[1] : nil
        default: break
        }
        updateIcon()
    }

    /// Render the schedule window to a PNG (no screen-recording permission needed).
    private func snapshot(to path: String) {
        openSchedule()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let view = self?.window?.contentView?.superview ?? self?.window?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    @objc func openSchedule() {
        if window == nil {
            let host = NSHostingController(rootView: ScheduleView().environmentObject(engine))
            let w = NSWindow(contentViewController: host)
            w.title = "Dusk Preferences"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 760, height: 440))
            w.minSize = NSSize(width: 720, height: 400)
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("DuskPrefsWindow")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
    }
}
