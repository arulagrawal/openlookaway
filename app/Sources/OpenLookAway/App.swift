import ServiceManagement
import SwiftUI

@main
struct OpenLookAwayApp: App {
    @NSApplicationDelegateAdaptor(StatusItemController.self) private var status
    @Environment(\.openSettings) private var openSettings

    init() {
        // Offscreen snapshots must never register Login Items, set first-launch flags, or show onboarding.
        if Snapshots.runIfRequested() { return }
        // First launch: start at login and open the welcome window so the user sees where the
        // menu bar app lives. `-showOnboarding YES` opens it again.
        let first = !UserDefaults.standard.bool(forKey: "launched")
        if first {
            UserDefaults.standard.set(true, forKey: "launched")
            try? SMAppService.mainApp.register()
        }
        if first || UserDefaults.standard.bool(forKey: "showOnboarding") {
            // Later than `-openSettings`, so a test launch that opens both shows this one on top.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Onboarding.show() }
        }
    }

    var body: some Scene {
        let _ = status.showSettings = { openSettings() }
        Settings { SettingsView() }
            .defaultSize(width: 780, height: SettingsView.defaultHeight)
            .windowResizability(.contentMinSize)
    }
}

@MainActor
final class StatusItemController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var showSettings: () -> Void = {}
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private let s = Scheduler.shared
    private var lastLabel: String?
    private var debugAnchor: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        let identifier = "com.yoelgal.openlookaway.breakTimer"
        item.autosaveName = identifier
        guard let button = item.button else { return }
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel("OpenLookAway")
        button.title = ""
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePanel)
        button.image = MenuBarIcon.image(text: nil)
        refresh()
        // For checking the window: `-openSettings YES` opens Settings at launch,
        // and `-appearance dark` or `-appearance light` overrides the system appearance.
        if let name = UserDefaults.standard.string(forKey: "appearance") {
            NSApp.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
        }
        if UserDefaults.standard.bool(forKey: "openSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.showSettings()
            }
        }
        // `-openPanel YES` opens the panel from a stand-in anchor at the top right, for when a menu bar
        // manager hides the real item.
        if UserDefaults.standard.bool(forKey: "openPanel"), let f = NSScreen.main?.frame {
            let anchor = NSWindow(contentRect: NSRect(x: f.maxX - 200, y: f.maxY - 60, width: 30, height: 20),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            anchor.backgroundColor = .clear
            anchor.isReleasedWhenClosed = false
            anchor.orderFrontRegardless()
            debugAnchor = anchor
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, let view = anchor.contentView else { return }
                popover.contentViewController = NSHostingController(rootView: MenuPanel(s: s, updater: .shared))
                NSApp.activate(ignoringOtherApps: true)
                popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKey()
            }
        }
        // `-showHeadsUp YES`, `-showFollower YES`, `-showBreak YES`, `-showNudge posture|blink` and `-showReminders YES`
        // bring up those surfaces for a screenshot. The last shows each custom reminder in turn, four seconds apart.
        let defaults = UserDefaults.standard
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [s] in
            if defaults.bool(forKey: "showHeadsUp") { HUD.headsUp(s) }
            if defaults.bool(forKey: "showFollower") { HUD.floatingCountdown(s) }
            if defaults.bool(forKey: "showBreak") { s.startBreak() }
            switch defaults.string(forKey: "showNudge") {
            case "posture": HUD.nudge(.posture)
            case "blink": HUD.nudge(.blink)
            default: break
            }
            guard defaults.bool(forKey: "showReminders") else { return }
            for (i, r) in CustomReminder.decode(defaults.string(forKey: Key.customReminders) ?? "").enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 * Double(i)) { HUD.remind(r) }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updateImage),
            name: UserDefaults.didChangeNotification, object: nil)
        popover.behavior = .transient
        popover.delegate = self
    }

    private func refresh() {
        withObservationTracking {
            updateImage()
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    @objc private func updateImage() {
        let text = label
        guard text != lastLabel else { return }
        lastLabel = text
        item?.button?.image = MenuBarIcon.image(text: text)
        item?.button?.setAccessibilityValue(text)
    }

    @objc private func togglePanel() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            // Built on open and dropped on close: a closed popover keeps its view alive,
            // and the ring's per-second animation would keep redrawing offscreen.
            popover.contentViewController = NSHostingController(rootView: MenuPanel(s: s, updater: .shared,
                closePanel: { [weak self] in self?.popover.performClose(nil) },
                showSettings: { [weak self] in self?.showSettings() }))
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // Glass draws its washed-out inactive look until its window is key, which otherwise waits for a click.
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    /// "20m" normally, "0:45" in the last minute, nil when hidden.
    private var label: String? {
        let showTimer = UserDefaults.standard.bool(forKey: Key.showTimerInMenuBar)
        if s.isPaused || s.autoPauseReason != nil { return showTimer ? "Paused" : nil }
        guard showTimer, s.phase == .working else { return nil }
        return s.remaining >= 60 ? "\(Int((Double(s.remaining) / 60).rounded(.up)))m" : "0:\(String(format: "%02d", max(s.remaining, 0)))"
    }
}
