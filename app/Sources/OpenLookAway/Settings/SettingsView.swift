import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case general = "General"
    case breaks = "Breaks", preBreakAlerts = "Pre-Break Alerts", smartPause = "Smart Pause"
    case reminders = "Reminders"
    case about = "About"

    var id: Self { self }

    var tile: Tile {
        switch self {
        case .general: Tile(symbol: "gearshape.fill", colors: [Color(red: 0.55, green: 0.36, blue: 0.96), .brandPink])
        case .breaks: Tile(symbol: "eye.fill")
        case .preBreakAlerts: Tile(symbol: "timer", colors: [Color(red: 0.95, green: 0.33, blue: 0.55), Color(red: 0.98, green: 0.45, blue: 0.45)])
        case .smartPause: Tile(symbol: "pause.fill")
        case .reminders: Tile(symbol: "heart.fill")
        case .about: Tile(symbol: "info", colors: [Color(red: 0.98, green: 0.78, blue: 0.25), Color(red: 0.95, green: 0.60, blue: 0.15)])
        }
    }

    /// The pane, and the Breaks tab, for a stored or `-settingsPane` name. Names from before the reorganisation still
    /// work, so a saved pane and old scripts land in the right place.
    static func resolve(_ name: String) -> (Pane, BreakTab?) {
        switch name {
        case "Screen Breaks": (.breaks, .schedule)
        case "Break Screen": (.breaks, .look)
        case "Sounds": (.breaks, .sound)
        case "Alerts / Nudges": (.preBreakAlerts, nil)
        case "Wellness Reminders": (.reminders, nil)
        default: (Pane(rawValue: name) ?? .breaks, nil)
        }
    }
}

/// System Settings layout: a sidebar list and a grouped form, both drawn with
/// the system's own materials, so light and dark mode come from macOS.
struct SettingsView: View {
    /// Remembers the last pane. `-settingsPane "Smart Pause"` on the command line opens a given one.
    @AppStorage("settingsPane") private var stored = Pane.breaks.rawValue
    @AppStorage("breaksTab") private var breaksTab = BreakTab.schedule

    private var pane: Pane { Pane.resolve(stored).0 }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { stored = p.rawValue } })) {
                Section { rows([.general]) }
                Section { rows([.breaks, .preBreakAlerts, .smartPause]) }
                Section { rows([.reminders]) }
                Section { rows([.about]) }
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(215)
        } detail: {
            Form { content(pane) }
                .formStyle(.grouped)
                .navigationTitle(pane.rawValue)
        }
        .frame(minWidth: 720, minHeight: 480)
        .onAppear {
            // An old name opens its new home once, then is saved as the new name so the tab isn't forced again.
            let (resolved, tab) = Pane.resolve(stored)
            if let tab { breaksTab = tab }
            if stored != resolved.rawValue { stored = resolved.rawValue }
        }
    }

    private func rows(_ panes: [Pane]) -> some View {
        ForEach(panes) { p in
            Label { Text(p.rawValue) } icon: { p.tile }
                .tag(p)
        }
    }

    /// `-settingsHeight 1200` opens a taller window, to check long panes without scrolling.
    static var defaultHeight: CGFloat {
        let h = UserDefaults.standard.double(forKey: "settingsHeight")
        return h > 0 ? h : 620
    }

    @ViewBuilder private func content(_ p: Pane) -> some View {
        switch p {
        case .general: GeneralPane()
        case .breaks: BreaksPane()
        case .preBreakAlerts: PreBreakAlertsPane()
        case .smartPause: SmartPausePane()
        case .reminders: WellnessPane()
        case .about: AboutPane()
        }
    }
}

// MARK: - Panes

private struct GeneralPane: View {
    @AppStorage(Key.showTimerInMenuBar) private var showTimer = true
    @AppStorage(Key.volume) private var volume = 0.7
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Section {
            Toggle("Open OpenLookAway at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                }
            Toggle("Show countdown in the menu bar", isOn: $showTimer)
        }
        .tint(.brandPink)
        Section {
            LabeledContent("Volume") { VolumeSlider(value: $volume, width: 160) { Scheduler.shared.playSound() } }
        } header: {
            Text("Sound")
        } footer: {
            Footnote("The loudest any OpenLookAway sound can play. Break sounds, the heads-up chime and each reminder have their own Volume, to play quieter than this.")
        }
        Section {
            LabeledContent("Updates") {
                Button("Check for Updates…") { Updater.shared.checkInteractively() }
            }
        }
    }
}

private struct SmartPausePane: View {
    @AppStorage(Key.pauseForCalls) private var calls = true
    @AppStorage(Key.pauseForVideo) private var video = false
    @AppStorage(Key.ignoreBrowserVideo) private var ignoreBrowser = false
    @AppStorage(Key.pauseForFullscreen) private var fullscreen = false
    @AppStorage(Key.idleResetMinutes) private var idleReset = 5

    var body: some View {
        Section {
            Toggle("Meetings and calls", isOn: $calls)
            Toggle("Video playback", isOn: $video)
            Toggle("Except video in web browsers", isOn: $ignoreBrowser)
                .disabled(!video)
            Toggle("Fullscreen apps and games", isOn: $fullscreen)
        } header: {
            Text("Pause breaks during")
        } footer: {
            Footnote("Calls are detected when any app is using your microphone. Video playback is detected when an app keeps your display awake; the timer keeps counting and an overdue break starts as soon as the video stops. Leave out web browsers to still get breaks while watching YouTube.")
        }
        .tint(.brandPink)
        AppListSection(key: Key.ignoredMicApps, title: "Microphone Exceptions",
                       footer: "Dictation apps keep the microphone open all the time. Add them here, or use \"Ignore\" in the menu bar panel while one is pausing breaks.")
        AppListSection(key: Key.ignoredVideoApps, title: "Video Exceptions",
                       footer: "Keep-awake apps hold the display on without playing anything. Add them here so they don't hold breaks back or hide that you've stepped away.")
        Section {
            Picker("Count it as a break after", selection: $idleReset) {
                ForEach([2, 3, 5, 10, 15], id: \.self) { Text("\($0) minutes away").tag($0) }
            }
        } header: {
            Text("Natural breaks")
        } footer: {
            Footnote("Step away from your Mac or put it to sleep and the timer starts fresh when you're back.")
        }
    }
}

/// A list of apps stored as bundle IDs under `key`, each shown with its icon,
/// plus an Add App button that opens a picker in /Applications.
/// Apps that aren't installed stay in the list but aren't shown.
private struct AppListSection: View {
    let key: String
    let title: String
    let footer: String
    @ViewState private var ids: [String] = []

    var body: some View {
        Section {
            ForEach(ids.compactMap(Self.app), id: \.id) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable().frame(width: 24, height: 24)
                    Text(app.name)
                    Spacer()
                    Button("Remove") { save(ids.filter { $0 != app.id }) }
                        .buttonStyle(.bordered)
                }
            }
            Button("Add App…", action: add)
                .buttonStyle(.bordered)
        } header: {
            Text(title)
        } footer: {
            Footnote(footer)
        }
        .onAppear(perform: load)
        // The menu bar panel's "Ignore" button adds apps while Settings is open.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in load() }
    }

    private static func app(_ id: String) -> (id: String, url: URL, name: String)? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return (id, url, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }

    private func load() {
        let stored = UserDefaults.standard.stringArray(forKey: key) ?? []
        if stored != ids { ids = stored }
    }

    private func save(_ new: [String]) {
        ids = new
        UserDefaults.standard.set(new, forKey: key)
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier, !ids.contains(id) else { return }
        save(ids + [id])
    }
}

/// Menu rows for every sound in `Sounds.groups`, a divider between groups.
struct SoundChoices<Tag: Hashable>: View {
    let tag: (String) -> Tag

    var body: some View {
        ForEach(Sounds.groups.indices, id: \.self) { i in
            if i > 0 { Divider() }
            ForEach(Sounds.groups[i], id: \.self) { Text($0).tag(tag($0)) }
        }
    }
}

private struct AboutPane: View {
    var body: some View {
        Section {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                Text("OpenLookAway").font(.title2.weight(.semibold))
                Text("Version \(Updater.shared.current)").foregroundStyle(.secondary)
                Text("A free, open-source break reminder for your Mac. MIT licensed.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Check for Updates…") { Updater.shared.checkInteractively() }
                        .buttonStyle(.bordered)
                    Link("GitHub", destination: URL(string: "https://github.com/\(Updater.repo)")!)
                        .foregroundStyle(Color.brandPink)
                    Link("Website", destination: URL(string: "https://lookaway.yoelgal.com")!)
                        .foregroundStyle(Color.brandPink)
                }
                .padding(.top, 6)
                Text("Inspired by LookAway (lookaway.com). Not affiliated.").font(.caption).foregroundStyle(.tertiary).padding(.top, 8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
    }
}

/// Section footer text: full width and left-aligned (macOS grouped forms otherwise wrap it narrow and right-aligned).
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
