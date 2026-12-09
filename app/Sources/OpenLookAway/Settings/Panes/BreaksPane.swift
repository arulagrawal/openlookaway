import SwiftUI

/// The tabs of the Breaks pane. `-breaksTab Look` on the command line opens a given one.
enum BreakTab: String, CaseIterable {
    case schedule = "Schedule", rules = "Rules", look = "Look", text = "Text", sound = "Sound"
}

struct BreaksPane: View {
    @AppStorage("breaksTab") private var tab = BreakTab.schedule
    @AppStorage(Key.workMinutes) private var workMinutes = 20
    @AppStorage(Key.breakSeconds) private var breakSeconds = 20
    @AppStorage(Key.longBreakEvery) private var longBreakEvery = 3
    @AppStorage(Key.longBreakMinutes) private var longBreakMinutes = 5
    @AppStorage(Key.breakMode) private var mode = 0
    @AppStorage(Key.snoozesPerDay) private var snoozes = 3
    @AppStorage(Key.exercise) private var exercise = false
    @AppStorage(Key.exerciseName) private var exerciseName = "pull-ups"
    @AppStorage(Key.customMessages) private var messages = ""
    @Environment(\.colorScheme) private var systemScheme
    /// Which appearance profile the Look tab edits and the miniature shows; nil follows macOS until picked.
    @ViewState private var editingDark: Bool?
    /// Index of the custom message shown in the miniature.
    @ViewState private var shown = 0

    private var dark: Bool { editingDark ?? (systemScheme == .dark) }

    var body: some View {
        Form {
            CardSection { header }
            switch tab {
            case .schedule: ScheduleTab()
            case .rules: RulesTab()
            case .look: LookTab(dark: Binding(get: { dark }, set: { editingDark = $0 }))
            case .text: TextTab(shown: $shown)
            case .sound: BreakSoundTab()
            }
        }
        .formStyle(.grouped)
        .background(BreakCategoryAccessory(tab: $tab))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            PreviewFrame(action: preview) { BreakPreview(dark: dark, message: sampleMessage) }
                .frame(minWidth: 240, idealWidth: 288, maxWidth: 288)
                .overlay(alignment: .bottomTrailing) {
                    if tab == .look {
                        Text(dark ? "Dark" : "Light")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(cadence).font(.headline)
                Text(longBreaks).font(.subheadline).foregroundStyle(.secondary)
                Text(rules).font(.subheadline).foregroundStyle(.secondary)
                Button(action: preview) { Label("Preview Break", systemImage: "play.fill") }
                    .buttonStyle(.bordered)
                    .padding(.top, 6)
            }
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func preview() { Scheduler.shared.startBreak(preview: true) }

    private var sampleMessage: String? {
        let trimmed = messages.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if trimmed.indices.contains(shown), !trimmed[shown].isEmpty { return trimmed[shown] }
        return trimmed.first { !$0.isEmpty }
    }

    private var cadence: String {
        exercise ? "\(exerciseName.isEmpty ? "Exercise" : exerciseName.capitalized) every \(workMinutes) min"
            : "Every \(workMinutes) min for \(breakLength(breakSeconds))"
    }

    private var longBreaks: String {
        longBreakEvery == 0 ? "No long breaks" : "Long break every \(ordinal(longBreakEvery)) · \(longBreakMinutes) min"
    }

    private var rules: String {
        "\(["Casual", "Balanced", "Hardcore"][min(max(mode, 0), 2)]) · \(snoozes) snooze\(snoozes == 1 ? "" : "s") a day"
    }
}

/// A Settings-scene toolbar gets its own row. A trailing title-bar accessory shares the existing title row.
private struct BreakCategoryAccessory: NSViewRepresentable {
    @Binding var tab: BreakTab

    final class Anchor: NSView {
        let accessory = NSTitlebarAccessoryViewController()
        let categories = NSSegmentedControl(labels: BreakTab.allCases.map(\.rawValue), trackingMode: .selectOne, target: nil, action: nil)
        var selection: Binding<BreakTab>?

        @objc func selectCategory() {
            let index = categories.selectedSegment
            guard BreakTab.allCases.indices.contains(index) else { return }
            selection?.wrappedValue = BreakTab.allCases[index]
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { accessory.removeFromParent() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.addTitlebarAccessoryViewController(accessory)
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        let control = anchor.categories
        control.target = anchor
        control.action = #selector(Anchor.selectCategory)
        control.segmentDistribution = .fit
        control.segmentStyle = .texturedRounded
        #if compiler(>=6.4)
        if #available(macOS 27, *) { control.role = .tabs }
        #endif
        control.selectedSegmentBezelColor = .systemGray
        control.setAccessibilityLabel("Break category")
        control.sizeToFit()
        let inset = NSView(frame: NSRect(x: 0, y: 0, width: control.frame.width + 12, height: control.frame.height))
        inset.addSubview(control)
        anchor.accessory.layoutAttribute = .right
        anchor.accessory.view = inset
        return anchor
    }

    func updateNSView(_ anchor: Anchor, context: Context) {
        anchor.selection = $tab
        if let index = BreakTab.allCases.firstIndex(of: tab) {
            anchor.categories.selectedSegment = index
        }
    }
}

/// "20 sec", "1 min", "1 min 30 sec".
private func breakLength(_ seconds: Int) -> String {
    seconds < 60 ? "\(seconds) sec" : "\(seconds / 60) min\(seconds % 60 > 0 ? " \(seconds % 60) sec" : "")"
}

/// "2nd", "3rd", "4th" for the small counts the long-break picker offers.
private func ordinal(_ n: Int) -> String {
    "\(n)\(n == 2 ? "nd" : n == 3 ? "rd" : "th")"
}

/// Keeps the first section title after a `CardSection` bold and primary like the rest.
private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.headline).foregroundStyle(.primary) }
}

// MARK: - Schedule

private struct ScheduleTab: View {
    @AppStorage(Key.workMinutes) private var workMinutes = 20
    @AppStorage(Key.breakSeconds) private var breakSeconds = 20
    @AppStorage(Key.longBreakEvery) private var longBreakEvery = 3
    @AppStorage(Key.longBreakMinutes) private var longBreakMinutes = 5
    @AppStorage(Key.exercise) private var exercise = false
    @AppStorage(Key.exerciseName) private var exerciseName = "pull-ups"

    var body: some View {
        Section {
            Picker("Show breaks every", selection: $workMinutes) {
                ForEach([10, 15, 20, 25, 30, 40, 45, 50, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .onChange(of: workMinutes) { Scheduler.shared.restart() }
            Picker("Break duration", selection: $breakSeconds) {
                ForEach([10, 20, 30, 45, 60, 90, 120, 180, 300], id: \.self) { Text($0 < 60 ? "\($0) seconds" : breakLength($0)).tag($0) }
            }
            Picker("Long breaks", selection: $longBreakEvery) {
                Text("Off").tag(0)
                ForEach(2...6, id: \.self) { Text("Every \(ordinal($0)) break").tag($0) }
            }
            if longBreakEvery > 0 {
                Picker("Long break duration", selection: $longBreakMinutes) {
                    ForEach([2, 3, 5, 10, 15], id: \.self) { Text("\($0) minutes").tag($0) }
                }
            }
        } header: {
            SectionTitle("Timing")
        }
        Section {
            Toggle("Exercise instead of resting", isOn: $exercise).tint(.brandPink)
            if exercise { TextField("Exercise", text: $exerciseName, prompt: Text("pull-ups")) }
        } header: {
            SectionTitle("Exercise")
        } footer: {
            Footnote("Breaks turn orange and wait for you to finish your reps. There's no timer; click Done when you're back.")
        }
    }
}

// MARK: - Rules

private struct RulesTab: View {
    @AppStorage(Key.breakMode) private var mode = 0
    @AppStorage(Key.snoozesPerDay) private var snoozes = 3
    @AppStorage(Key.escAction) private var escAction = 0
    @AppStorage(Key.lockOnBreak) private var lockOnBreak = false

    var body: some View {
        Section {
            ChoiceCards(selection: $mode, options: [
                .init(tag: 0, title: "Casual", subtitle: "Skip anytime", preview: AnyView(SkipPreview(symbol: "chevron.forward.2"))),
                .init(tag: 1, title: "Balanced", subtitle: "Skip after a pause", preview: AnyView(SkipPreview(symbol: "circle.dotted"))),
                .init(tag: 2, title: "Hardcore", subtitle: "No skips allowed", preview: AnyView(SkipPreview(symbol: "nosign", dimmed: true))),
            ])
            LabeledContent("Snoozes allowed per day") {
                Text("\(snoozes)").monospacedDigit()
                Stepper("Snoozes allowed per day", value: $snoozes, in: 0...20).labelsHidden()
            }
        } header: {
            SectionTitle("Skipping")
        }
        Section {
            Picker("Double Esc on the break screen", selection: $escAction) {
                Text("Skips the break").tag(0)
                Text("Snoozes for 5 minutes").tag(1)
            }
            Toggle("Lock my Mac when a break starts", isOn: $lockOnBreak).tint(.brandPink)
        } header: {
            SectionTitle("During a Break")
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

/// Picture cards to pick one option, each a small preview with a title and subtitle under it.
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

// MARK: - Sound

private struct BreakSoundTab: View {
    @AppStorage(Key.soundStart) private var start = false
    @AppStorage(Key.soundEnd) private var end = true
    @AppStorage(Key.soundName) private var name = "Glass"
    @AppStorage(Key.soundLevel) private var level = 1.0

    var body: some View {
        Section {
            Toggle("Play a sound when the break begins", isOn: $start).tint(.brandPink)
            Toggle("Play a sound when the break ends", isOn: $end).tint(.brandPink)
            Group {
                Picker("Sound", selection: $name) { SoundChoices { $0 } }
                    .onChange(of: name) { play() }
                LabeledContent("Volume") { VolumeSlider(value: $level, width: 160, release: play) }
            }
            .disabled(!start && !end)
        } header: {
            SectionTitle("Break Sounds")
        } footer: {
            Footnote("Break sounds never play louder than the Volume in General.")
        }
    }

    private func play() { Scheduler.shared.playSound(level: level) }
}
