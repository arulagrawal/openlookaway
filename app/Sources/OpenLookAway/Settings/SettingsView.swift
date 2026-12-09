import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case general = "General"
    case breaks = "Screen Breaks", smartPause = "Smart Pause", wellness = "Wellness Reminders"
    case alerts = "Alerts / Nudges", sounds = "Sounds", breakScreen = "Break Screen"
    case about = "About"

    var id: Self { self }

    var tile: Tile {
        switch self {
        case .general: Tile(symbol: "gearshape.fill", colors: [Color(red: 0.55, green: 0.36, blue: 0.96), .brandPink])
        case .breaks: Tile(symbol: "eye.fill")
        case .smartPause: Tile(symbol: "pause.fill")
        case .wellness: Tile(symbol: "heart.fill")
        case .alerts: Tile(symbol: "bell.fill", colors: [Color(red: 0.95, green: 0.33, blue: 0.55), Color(red: 0.98, green: 0.45, blue: 0.45)])
        case .sounds: Tile(symbol: "speaker.wave.2.fill", colors: [Color(red: 0.96, green: 0.30, blue: 0.35), .brandOrange])
        case .breakScreen: Tile(symbol: "paintbrush.pointed.fill", colors: [.brandOrange, Color(red: 0.96, green: 0.45, blue: 0.25)])
        case .about: Tile(symbol: "info", colors: [Color(red: 0.98, green: 0.78, blue: 0.25), Color(red: 0.95, green: 0.60, blue: 0.15)])
        }
    }
}

/// System Settings layout: a sidebar list and a grouped form, both drawn with
/// the system's own materials, so light and dark mode come from macOS.
struct SettingsView: View {
    /// Remembers the last pane. `-settingsPane "Smart Pause"` on the command line opens a given one.
    @AppStorage("settingsPane") private var pane: Pane = .breaks

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) {
                Section { rows([.general]) }
                Section("Focus & Wellbeing") { rows([.breaks, .smartPause, .wellness]) }
                Section("Behavior & Feedback") { rows([.alerts, .sounds, .breakScreen]) }
                Section("OpenLookAway") { rows([.about]) }
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(215)
        } detail: {
            Form { content(pane) }
                .formStyle(.grouped)
                .navigationTitle(pane.rawValue)
        }
        .frame(minWidth: 720, minHeight: 480)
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
        case .smartPause: SmartPausePane()
        case .wellness: WellnessPane()
        case .alerts: AlertsPane()
        case .sounds: SoundsPane()
        case .breakScreen: BreakScreenPane()
        case .about: AboutPane()
        }
    }
}

// MARK: - Panes

private struct GeneralPane: View {
    @AppStorage(Key.showTimerInMenuBar) private var showTimer = true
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
            LabeledContent("Updates") {
                Button("Check for Updates…") { Updater.shared.checkInteractively() }
            }
        }
    }
}

private struct BreaksPane: View {
    @AppStorage(Key.workMinutes) private var workMinutes = 20
    @AppStorage(Key.breakSeconds) private var breakSeconds = 20
    @AppStorage(Key.longBreakEvery) private var longBreakEvery = 3
    @AppStorage(Key.longBreakMinutes) private var longBreakMinutes = 5
    @AppStorage(Key.breakMode) private var mode = 0
    @AppStorage(Key.snoozesPerDay) private var snoozes = 3
    @AppStorage(Key.escAction) private var escAction = 0
    @AppStorage(Key.lockOnBreak) private var lockOnBreak = false
    @AppStorage(Key.exercise) private var exercise = false
    @AppStorage(Key.exerciseName) private var exerciseName = "pull-ups"

    var body: some View {
        Section("General") {
            Picker("Show breaks every", selection: $workMinutes) {
                ForEach([10, 15, 20, 25, 30, 40, 45, 50, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .onChange(of: workMinutes) { Scheduler.shared.restart() }
            Picker("Break duration", selection: $breakSeconds) {
                ForEach([10, 20, 30, 45, 60, 90, 120, 180, 300], id: \.self) { Text($0 < 60 ? "\($0) seconds" : "\($0 / 60) min\($0 % 60 > 0 ? " \($0 % 60) sec" : "")").tag($0) }
            }
            Picker("Long breaks", selection: $longBreakEvery) {
                Text("Off").tag(0)
                ForEach(2...6, id: \.self) { Text("Every \($0)\(["", "", "nd", "rd", "th", "th", "th"][$0]) break").tag($0) }
            }
            if longBreakEvery > 0 {
                Picker("Long break duration", selection: $longBreakMinutes) {
                    ForEach([2, 3, 5, 10, 15], id: \.self) { Text("\($0) minutes").tag($0) }
                }
            }
        }
        Section {
            Toggle("Exercise instead of resting", isOn: $exercise).tint(.brandPink)
            if exercise { TextField("Exercise", text: $exerciseName, prompt: Text("pull-ups")) }
        } footer: {
            Footnote("Breaks turn orange and wait for you to finish your reps. There's no timer; click Done when you're back.")
        }
        Section("Break enforcement") {
            ChoiceCards(selection: $mode, options: [
                .init(tag: 0, title: "Casual", subtitle: "Skip anytime", preview: AnyView(SkipPreview(symbol: "chevron.forward.2"))),
                .init(tag: 1, title: "Balanced", subtitle: "Skip after a pause", preview: AnyView(SkipPreview(symbol: "circle.dotted"))),
                .init(tag: 2, title: "Hardcore", subtitle: "No skips allowed", preview: AnyView(SkipPreview(symbol: "nosign", dimmed: true))),
            ])
            LabeledContent("Snoozes allowed per day") {
                Text("\(snoozes)").monospacedDigit()
                Stepper("Snoozes allowed per day", value: $snoozes, in: 0...20).labelsHidden()
            }
        }
        Section("More") {
            Picker("Double Esc on the break screen", selection: $escAction) {
                Text("Skips the break").tag(0)
                Text("Snoozes for 5 minutes").tag(1)
            }
            Toggle("Lock my Mac when a break starts", isOn: $lockOnBreak).tint(.brandPink)
        }
    }
}

private struct SkipPreview: View {
    let symbol: String
    var dimmed = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.45, green: 0.25, blue: 0.55), Color(red: 0.85, green: 0.30, blue: 0.35), Color(red: 0.95, green: 0.60, blue: 0.35)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Label("Skip Break", systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.white.opacity(0.22), in: Capsule())
                .foregroundStyle(.white.opacity(dimmed ? 0.45 : 1))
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
        AppListSection(key: Key.ignoredMicApps, title: "Apps that never pause breaks",
                       footer: "Dictation apps keep the microphone open all the time. Add them here, or use \"Ignore\" in the menu bar panel while one is pausing breaks.")
        AppListSection(key: Key.ignoredVideoApps, title: "Apps that aren't video",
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

private struct SoundsPane: View {
    @AppStorage(Key.soundStart) private var start = false
    @AppStorage(Key.soundEnd) private var end = true
    @AppStorage(Key.soundName) private var name = "Glass"
    @AppStorage(Key.volume) private var volume = 0.7

    var body: some View {
        Section {
            Toggle("Play a sound when the break begins", isOn: $start).tint(.brandPink)
            Toggle("Play a sound when the break ends", isOn: $end).tint(.brandPink)
            Picker("Sound", selection: $name) {
                SoundChoices { $0 }
            }
            .onChange(of: name) { Scheduler.shared.playSound() }
            LabeledContent("Volume") {
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $volume, in: 0...1) { editing in if !editing { Scheduler.shared.playSound() } }
                        .tint(.brandPink)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .frame(width: 220)
            }
        }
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

// MARK: - Picture choice cards

private struct ChoiceCards: View {
    struct Option {
        let tag: Int
        let title: String
        let subtitle: String?
        let preview: AnyView
    }

    @Binding var selection: Int
    let options: [Option]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(options, id: \.tag) { o in
                Button { selection = o.tag } label: {
                    Card(selected: selection == o.tag) {
                        o.preview
                            .frame(height: 70)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } caption: {
                        Text(o.title)
                            .font(.system(size: 12, weight: selection == o.tag ? .semibold : .regular))
                            .foregroundStyle(selection == o.tag ? .primary : .secondary)
                        if let s = o.subtitle { Text(s).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    /// Preview with a selection ring, and a faint ring on hover so it reads as clickable.
    private struct Card<Preview: View, Caption: View>: View {
        let selected: Bool
        @ViewBuilder var preview: Preview
        @ViewBuilder var caption: Caption
        @ViewState private var hovering = false

        var body: some View {
            VStack(spacing: 6) {
                preview
                    .padding(2.5)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Color.brandPink : .primary.opacity(hovering ? 0.25 : 0), lineWidth: 2.5))
                caption
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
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
