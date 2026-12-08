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

private struct WellnessPane: View {
    @AppStorage(Key.customReminders) private var json = "[]"

    private var reminders: Binding<[CustomReminder]> {
        Binding(get: { CustomReminder.decode(json) }, set: { json = CustomReminder.encode($0) })
    }

    var body: some View {
        // In the header, the grouped form draws no box around the cards, so each stands on its own.
        Section {
        } header: {
            HStack(alignment: .top, spacing: 16) {
                NudgeCard(kind: .posture)
                NudgeCard(kind: .blink)
            }
        } footer: {
            Footnote("A small animated nudge appears for a few seconds, then gets out of your way. Click a preview to see it on your screen.")
        }
        Section {
            ForEach(reminders) { $r in ReminderEditor(reminder: $r) { reminders.wrappedValue.removeAll { $0.id == r.id } } }
            Button { reminders.wrappedValue.append(CustomReminder()) } label: { Label("Create New", systemImage: "plus") }
                .buttonStyle(.bordered)
                .disabled(reminders.wrappedValue.count >= CustomReminder.limit)
        } header: {
            Text("Custom Reminders")
        } footer: {
            Footnote("Up to \(CustomReminder.limit). A sticky reminder stays until you press Done, and shrinks to a small orb if another reminder appears.")
        }
    }
}

/// One wellness nudge: a live preview at its chosen spot, which plays the nudge for real when clicked, over its settings.
private struct NudgeCard: View {
    let kind: HUD.Nudge
    /// 0 is off.
    @AppStorage private var minutes: Int
    /// The interval that turning the nudge back on restores.
    @AppStorage private var last: Int
    @AppStorage private var spot: ScreenSpot
    @ViewState private var hovering = false

    init(kind: HUD.Nudge) {
        self.kind = kind
        let posture = kind == .posture
        _minutes = AppStorage(wrappedValue: posture ? 30 : 0, posture ? Key.postureMinutes : Key.blinkMinutes)
        _last = AppStorage(wrappedValue: posture ? 30 : 20, posture ? Key.postureLastMinutes : Key.blinkLastMinutes)
        _spot = AppStorage(wrappedValue: .center, kind.spotKey)
    }

    private var title: String { kind == .posture ? "Posture Reminder" : "Blink Reminder" }
    private var blurb: String {
        kind == .posture ? "Reminds you to sit up straight and ease the strain on your neck and back."
            : "Reminds you to blink, so your eyes don't dry out while you focus."
    }
    private var options: [Int] { kind == .posture ? [15, 20, 30, 45, 60] : [10, 15, 20, 30] }

    private var enabled: Binding<Bool> {
        Binding(get: { minutes > 0 }, set: { on in
            if on { minutes = last } else { last = minutes; minutes = 0 }
        })
    }

    private var interval: Binding<Int> {
        Binding(get: { minutes > 0 ? minutes : last }, set: { minutes = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                Button { HUD.nudge(kind) } label: { Image(systemName: "play.circle").font(.system(size: 15)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Show it on your screen")
            }
            Text(blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
            NudgePreview(kind: kind, spot: spot)
                .aspectRatio(NudgePreviewView.aspect, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(hovering ? Color.brandPink : .primary.opacity(0.12), lineWidth: hovering ? 2 : 1))
                .contentShape(Rectangle())
                .onTapGesture { HUD.nudge(kind) }
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .help("Click to show it on your screen")
            VStack(spacing: 0) {
                row("Enabled") {
                    Toggle("Enabled", isOn: enabled).toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.brandPink)
                }
                Divider()
                row("Show every") {
                    Picker("Show every", selection: interval) {
                        ForEach(options, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(minutes == 0)
                }
                Divider()
                row("Position") { SpotGrid(selection: $spot) }
            }
            .padding(.horizontal, 12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08), lineWidth: 1))
        }
        // The section header styles its content as a heading, so set the body text back.
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(alignment: .center) {
            Text(title)
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 7)
    }
}

/// Nine dots on a little brand-coloured screen. The ringed one is where the nudge appears.
private struct SpotGrid: View {
    @Binding var selection: ScreenSpot
    @ViewState private var hovered: ScreenSpot?

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { col in dot(ScreenSpot(rawValue: row * 3 + col) ?? .center) }
                }
            }
        }
        .padding(3)
        .frame(width: 96, height: 60)
        .background(LinearGradient(colors: [.brandPink, .brandOrange], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        .animation(.spring(duration: 0.25), value: selection)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private func dot(_ s: ScreenSpot) -> some View {
        let on = s == selection, hover = hovered == s
        return Button { selection = s } label: {
            ZStack {
                Circle()
                    .fill(.white.opacity(on ? 1 : hover ? 0.8 : 0.45))
                    .frame(width: on ? 14 : hover ? 11 : 9)
                    .shadow(color: .black.opacity(on ? 0.25 : 0), radius: 2, y: 1)
                Circle().fill(Color.brandPink).frame(width: on ? 6 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? s : (hovered == s ? nil : hovered) }
        .accessibilityLabel(s.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension ScreenSpot {
    var name: String {
        ["Top left", "Top", "Top right", "Left", "Center", "Right", "Bottom left", "Bottom", "Bottom right"][rawValue]
    }
}

private struct ReminderEditor: View {
    @Binding var reminder: CustomReminder
    let remove: () -> Void

    var body: some View {
        DisclosureGroup {
            TextField("Title", text: $reminder.title)
            Picker("Icon", selection: $reminder.symbol) {
                ForEach(CustomReminder.symbols, id: \.0) { Label($0.1, systemImage: $0.0).tag($0.0) }
            }
            Picker("Size", selection: $reminder.size) {
                ForEach(CustomReminder.Size.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Remind me", selection: $reminder.minutes) {
                ForEach(CustomReminder.intervals, id: \.self) { Text("Every \($0) minutes").tag($0) }
            }
            Picker("Sound", selection: $reminder.sound) {
                Text("None").tag(String?.none)
                SoundChoices { Optional($0) }
            }
            .onChange(of: reminder.sound) { _, name in if let name { Scheduler.shared.playSound(name) } }
            Toggle("Stay until I press Done", isOn: $reminder.sticky).tint(.brandPink)
            HStack {
                Button { HUD.remind(reminder) } label: { Label("Preview", systemImage: "play.fill") }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Delete", role: .destructive, action: remove)
                    .buttonStyle(.bordered)
            }
        } label: {
            Label(reminder.title.isEmpty ? "Untitled" : reminder.title, systemImage: reminder.symbol)
        }
    }
}

private struct AlertsPane: View {
    @AppStorage(Key.alertPosition) private var position = 1
    @AppStorage(Key.headsUpLead) private var lead = 60
    @AppStorage(Key.headsUpVisible) private var visible = 8
    @AppStorage(Key.headsUpSound) private var chime = ""
    @AppStorage(Key.floatingCountdown) private var floating = true

    var body: some View {
        Section("Positioning") {
            ChoiceCards(selection: $position, options: [0, 1, 2].map { i in
                .init(tag: i, title: ["Top left", "Top center", "Top right"][i], subtitle: nil, preview: AnyView(PositionPreview(index: i)))
            })
        }
        Section("Break reminder") {
            Picker("Show a heads-up", selection: $lead) {
                Text("Never").tag(0)
                Text("30 seconds before").tag(30)
                Text("1 minute before").tag(60)
                Text("2 minutes before").tag(120)
            }
            if lead > 0 {
                Picker("Keep it visible for", selection: $visible) {
                    ForEach([5, 8, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Picker("Play a sound", selection: $chime) {
                    Text("None").tag("")
                    SoundChoices { $0 }
                }
                .onChange(of: chime) { if !chime.isEmpty { Scheduler.shared.playSound(chime) } }
            }
            Toggle("Show a countdown next to the cursor for the last 5 seconds", isOn: $floating).tint(.brandPink)
        }
        Section {
            Button { HUD.headsUp(Scheduler.shared) } label: { Label("Preview heads-up", systemImage: "play.fill") }
                .buttonStyle(.bordered)
        }
    }
}

private struct PositionPreview: View {
    let index: Int
    var body: some View {
        ZStack(alignment: [.topLeading, .top, .topTrailing][index]) {
            if let url = Bundle.main.url(forResource: "wall-blue", withExtension: "jpg"), let img = NSImage(contentsOf: url) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [.blue, .cyan], startPoint: .top, endPoint: .bottom)
            }
            Capsule()
                .fill(.black.opacity(0.78))
                .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.75))
                .frame(width: 44, height: 15)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
                .padding(7)
        }
        .clipped()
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
private struct SoundChoices<Tag: Hashable>: View {
    let tag: (String) -> Tag

    var body: some View {
        ForEach(Sounds.groups.indices, id: \.self) { i in
            if i > 0 { Divider() }
            ForEach(Sounds.groups[i], id: \.self) { Text($0).tag(tag($0)) }
        }
    }
}

private struct BreakScreenPane: View {
    @AppStorage(Key.windowBlur) private var windowBlur = 0.65
    @AppStorage(Key.backgroundOpacity) private var backgroundOpacity = 0.20
    @AppStorage(Key.customRadius) private var customRadius = 0.0
    @AppStorage(Key.wallpaperAlgorithm) private var wallpaperAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.customAlgorithm) private var customAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.wallpaperSigma) private var wallpaperSigma = 60.0
    @AppStorage(Key.showBreakClock) private var showClock = true
    @AppStorage(Key.showWindowsBehindBreak) private var showWindows = true
    @AppStorage(Key.background) private var background = 0
    @AppStorage(Key.customImage) private var customImage = ""
    @AppStorage(Key.customMessages) private var stored = ""
    @ViewState private var messages: [String] = []

    var body: some View {
        Section {
            ChoiceCards(selection: $background, options: [
                .init(tag: 0, title: "Blurred wallpaper", subtitle: nil, preview: AnyView(ImageBlurPreview(url: NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) } ?? Backdrop.bundled,
                    settings: ImageSettings(algorithm: wallpaperAlgorithm, radius: wallpaperSigma, wallpaper: true)))),
                .init(tag: 1, title: "Gradient", subtitle: nil, preview: AnyView(
                    LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.45), Color(red: 0.55, green: 0.18, blue: 0.55), Color(red: 0.95, green: 0.55, blue: 0.35)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))),
                .init(tag: 2, title: "Custom image", subtitle: nil, preview: AnyView(ImageBlurPreview(url: customImage.isEmpty ? nil : URL(fileURLWithPath: customImage),
                    settings: ImageSettings(algorithm: customAlgorithm, radius: customRadius, wallpaper: false)))),
            ])
            .onChange(of: background) { _, new in if new == 2 && customImage.isEmpty { pickImage() } }
            if background == 2 {
                LabeledContent("Image") {
                    Button(customImage.isEmpty ? "Choose…" : URL(fileURLWithPath: customImage).lastPathComponent) { pickImage() }
                }
            }
            if background != 1 {
                Picker("Image blur algorithm", selection: background == 0 ? $wallpaperAlgorithm : $customAlgorithm) {
                    ForEach(ImageBlur.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                BlurRadiusControl(radius: background == 0 ? $wallpaperSigma : $customRadius)
                    .id(background)
            }
            Toggle("Show windows behind the break", isOn: $showWindows).tint(.brandPink)
            if showWindows {
                appearanceSlider("Window blur strength", value: $windowBlur, range: 0...1, step: 0.05,
                                 readout: windowBlur.formatted(.percent.precision(.fractionLength(0))))
                appearanceSlider("Background opacity", value: $backgroundOpacity, range: 0...1, step: 0.05,
                                 readout: backgroundOpacity.formatted(.percent.precision(.fractionLength(0))))
            }
            Toggle("Show clock on break screen", isOn: $showClock).tint(.brandPink)
        } header: {
            Text("Background")
        } footer: {
            if background != 1 || showWindows {
                Footnote("Image blur softens the wallpaper or custom image. Window blur strength softens the live windows behind the break.")
            }
        }
        AppearanceProfiles()
        Section {
            if messages.isEmpty {
                Text("No custom messages yet").foregroundStyle(.secondary)
            }
            ForEach(messages.indices, id: \.self) { i in
                HStack {
                    TextField("Message", text: Binding(get: { messages[i] }, set: { messages[i] = $0; save() }),
                              prompt: Text("Message"))
                        .labelsHidden()
                    Button {
                        messages.remove(at: i)
                        save()
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove message")
                }
            }
            Button("Add Message") { messages.append("Look out of the window for a moment"); save() }
                .buttonStyle(.bordered)
        } header: {
            Text("Custom messages")
        } footer: {
            Footnote("A random message is shown on each break.")
        }
        .onAppear { messages = stored.split(separator: "\n").map(String.init) }
        Section {
            Button { Scheduler.shared.startBreak() } label: { Label("Preview break screen", systemImage: "play.fill") }
                .buttonStyle(.bordered)
        }
    }

    private func appearanceSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                                  step: Double, readout: String) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range, step: step)
                .tint(.brandPink)
                .accessibilityLabel(title)
                .accessibilityValue(readout)
                .frame(width: 150)
            Text(readout).monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func save() {
        stored = messages.joined(separator: "\n")
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { customImage = url.path } else if customImage.isEmpty { background = 0 }
    }
}

private struct AppearanceProfiles: View {
    @Environment(\.colorScheme) private var systemScheme
    @ViewState private var editingDark: Bool?

    var body: some View {
        Section {
            let dark = editingDark ?? (systemScheme == .dark)
            Picker("Edit appearance", selection: Binding(get: { dark }, set: { editingDark = $0 })) {
                Text("Light").tag(false)
                Text("Dark").tag(true)
            }
            .pickerStyle(.segmented)
            ProfileSliders(dark: dark).id(dark)
        } header: {
            Text("Break appearance")
        } footer: {
            Footnote("Breaks use the light or dark profile to match the current macOS appearance.")
        }
    }
}

private struct ProfileSliders: View {
    private var profile: BreakAppearance

    init(dark: Bool) { profile = BreakAppearance(dark: dark) }

    var body: some View {
        row("Saturation", profile.$saturation, 0...2)
        row("Brightness", profile.$brightness, -1...1)
        row("Black overlay", profile.$overlay, 0...1)
    }

    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range).tint(.brandPink).accessibilityLabel(title)
                Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 50, alignment: .trailing)
            }.frame(width: 220)
        }
    }
}

private struct BlurRadiusControl: View {
    @Binding var radius: Double
    @ViewState private var draft = ""
    @FocusState private var editing: Bool
    private var formatted: String { radius.formatted(.number.precision(.fractionLength(0...6))) }

    var body: some View {
        LabeledContent("Blur radius") {
            HStack {
                Slider(value: $radius, in: 0...120)
                    .tint(.brandPink)
                    .accessibilityLabel("Image blur radius").frame(width: 135)
                TextField("Image blur radius", text: $draft)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .focused($editing).onSubmit { commit() }
                    .multilineTextAlignment(.trailing).frame(width: 60)
                Text("px").foregroundStyle(.secondary).fixedSize()
            }
        }
        .onAppear { draft = formatted }
        .onChange(of: radius) { draft = formatted }
        .onChange(of: editing) { if !editing { commit() } }
    }

    private func commit() {
        let separator = Locale.current.decimalSeparator ?? "."
        let number = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: separator, with: ".")
        if let value = Double(number), value.isFinite {
            radius = min(120, max(0, value))
        }
        draft = formatted
    }
}

private struct ImageBlurPreview: View {
    let url: URL?
    let settings: ImageSettings
    @ViewState private var image: NSImage?
    private struct Request: Hashable { let url: URL?; let settings: ImageSettings }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                    .overlay(Image(systemName: "photo").font(.title2).foregroundStyle(.secondary))
            }
        }
        .task(id: Request(url: url, settings: settings)) {
            guard let url else { image = nil; return }
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                if let preview = Backdrop.render(url, settings, limit: 384) { return preview }
                return settings.wallpaper ? Backdrop.bundled.flatMap { Backdrop.render($0, settings, limit: 384) } : nil
            }.value
            if !Task.isCancelled { image = result }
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
private struct Footnote: View {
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
