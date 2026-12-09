import SwiftUI

/// Posture and blink nudges, then the user's own reminders. Each is a card with a live preview over its settings.
/// The cards sit in section headers, where the grouped form draws no box, so each stands on its own.
struct WellnessPane: View {
    @AppStorage(Key.customReminders) private var json = "[]"

    private var reminders: Binding<[CustomReminder]> {
        Binding(get: { CustomReminder.decode(json) }, set: { json = CustomReminder.encode($0) })
    }

    var body: some View {
        CardSection(footnote: "A small animated nudge appears for a few seconds, then gets out of your way. Click a preview to see it on your screen.") {
            HStack(alignment: .top, spacing: 16) {
                NudgeCard(kind: .posture)
                NudgeCard(kind: .blink)
            }
        }
        CardSection(footnote: "Up to \(CustomReminder.limit). A sticky reminder stays until you press Done, and shrinks to a small orb if another reminder appears.") {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: "Custom Reminders", blurb: "Remind yourself of anything, in your own words.") {
                    if !reminders.wrappedValue.isEmpty { addButton }
                }
                if reminders.wrappedValue.isEmpty {
                    EmptyCard(title: "Create a reminder", action: add)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 2),
                              alignment: .leading, spacing: 24) {
                        ForEach(reminders) { $r in
                            ReminderCard(reminder: $r) { reminders.wrappedValue.removeAll { $0.id == r.id } }
                        }
                    }
                }
            }
        }
    }

    private var addButton: some View {
        Button(action: add) { Label("New Reminder", systemImage: "plus") }
            .buttonStyle(.bordered)
            .disabled(reminders.wrappedValue.count >= CustomReminder.limit)
    }

    private func add() { reminders.wrappedValue.append(CustomReminder()) }
}

/// One wellness nudge: a live preview at its chosen spot, which plays the nudge for real when clicked, over its settings.
private struct NudgeCard: View {
    let kind: HUD.Nudge
    /// 0 is off.
    @AppStorage private var minutes: Int
    /// The interval that turning the nudge back on restores.
    @AppStorage private var last: Int
    @AppStorage private var spot: ScreenSpot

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
                PlayButton { HUD.nudge(kind) }
            }
            Text(blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
            PreviewWindow(item: .nudge(kind, spot)) { HUD.nudge(kind) }
            ControlBox {
                ToggleRow("Enabled", isOn: enabled)
                Divider()
                ControlRow("Show every") {
                    Picker("Show every", selection: interval) {
                        ForEach(options, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(minutes == 0)
                }
                Divider()
                ControlRow("Position") { SpotGrid(selection: $spot) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One custom reminder: its icon and title, a live preview at its spot, then when, how big, how loud and where.
private struct ReminderCard: View {
    @Binding var reminder: CustomReminder
    let remove: () -> Void
    @ViewState private var choosingIcon = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { choosingIcon = true } label: { Tile(symbol: reminder.symbol, size: 26) }
                    .buttonStyle(.plain)
                    .help("Choose an icon")
                    .popover(isPresented: $choosingIcon, arrowEdge: .bottom) {
                        IconChoices(selection: $reminder.symbol) { choosingIcon = false }
                    }
                TextField("Title", text: $reminder.title, prompt: Text("Untitled"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.headline)
                PlayButton { HUD.remind(reminder) }
                Button(role: .destructive, action: remove) { Image(systemName: "trash").font(.system(size: 13)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Delete this reminder")
            }
            PreviewWindow(item: .reminder(reminder)) { HUD.remind(reminder) }
            ControlBox {
                ControlRow("Show every") {
                    Picker("Show every", selection: $reminder.minutes) {
                        ForEach(CustomReminder.intervals, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                ControlRow("Size") {
                    Picker("Size", selection: $reminder.size) {
                        ForEach(CustomReminder.Size.allCases, id: \.self) {
                            Text($0.rawValue.prefix(1).uppercased()).accessibilityLabel($0.rawValue.capitalized).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                ControlRow("Sound") {
                    Picker("Sound", selection: $reminder.sound) {
                        Text("None").tag(String?.none)
                        SoundChoices { Optional($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: reminder.sound) { play() }
                }
                Divider()
                ControlRow("Volume") { VolumeSlider(value: $reminder.soundLevel, release: play) }
                    .disabled(reminder.sound == nil)
                Divider()
                ToggleRow("Stay until Done", isOn: $reminder.sticky)
                Divider()
                ControlRow("Position") { SpotGrid(selection: $reminder.spot) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ReminderCard {
    private func play() {
        if let name = reminder.sound { Scheduler.shared.playSound(name, level: reminder.soundLevel) }
    }
}

/// The reminder icons as tiles, five to a row. Picking one closes the popover.
private struct IconChoices: View {
    @Binding var selection: String
    let done: () -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 8), count: 5), spacing: 10) {
            ForEach(CustomReminder.symbols, id: \.0) { s in
                Button { selection = s.0; done() } label: {
                    VStack(spacing: 4) {
                        Tile(symbol: s.0, colors: s.0 == selection ? [.brandPink, .brandOrange] : [.secondary.opacity(0.55), .secondary.opacity(0.4)], size: 30)
                        Text(s.1).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(s.1)
            }
        }
        .padding(12)
    }
}

/// Nine dots on a little brand-coloured screen. The ringed one is where the nudge or reminder appears.
private struct SpotGrid: View {
    @Binding var selection: ScreenSpot

    var body: some View {
        SpotScreen(size: CGSize(width: 96, height: 60)) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { col in
                            let s = ScreenSpot(rawValue: row * 3 + col) ?? .center
                            SpotButton(name: s.name, selected: s == selection) { selection = s }
                        }
                    }
                }
            }
        }
        .animation(.spring(duration: 0.25), value: selection)
    }
}

extension ScreenSpot {
    var name: String {
        ["Top left", "Top", "Top right", "Left", "Center", "Right", "Bottom left", "Bottom", "Bottom right"][rawValue]
    }
}
