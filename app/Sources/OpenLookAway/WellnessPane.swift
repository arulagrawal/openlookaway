import SwiftUI

/// Posture and blink nudges, then the user's own reminders. Each is a card with a live preview over its settings.
/// The cards sit in section headers, where the grouped form draws no box, so each stands on its own.
struct WellnessPane: View {
    @AppStorage(Key.customReminders) private var json = "[]"

    private var reminders: Binding<[CustomReminder]> {
        Binding(get: { CustomReminder.decode(json) }, set: { json = CustomReminder.encode($0) })
    }

    var body: some View {
        Section {
        } header: {
            HStack(alignment: .top, spacing: 16) {
                NudgeCard(kind: .posture)
                NudgeCard(kind: .blink)
            }
            .font(.body)
        } footer: {
            Footnote("A small animated nudge appears for a few seconds, then gets out of your way. Click a preview to see it on your screen.")
        }
        Section {
        } header: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Custom Reminders").font(.headline)
                        Text("Remind yourself of anything, in your own words.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !reminders.wrappedValue.isEmpty { addButton }
                }
                if reminders.wrappedValue.isEmpty {
                    EmptyReminders(add: add)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 2),
                              alignment: .leading, spacing: 24) {
                        ForEach(reminders) { $r in
                            ReminderCard(reminder: $r) { reminders.wrappedValue.removeAll { $0.id == r.id } }
                        }
                    }
                }
            }
            .font(.body)
        } footer: {
            Footnote("Up to \(CustomReminder.limit). A sticky reminder stays until you press Done, and shrinks to a small orb if another reminder appears.")
        }
    }

    private var addButton: some View {
        Button(action: add) { Label("New Reminder", systemImage: "plus") }
            .buttonStyle(.bordered)
            .disabled(reminders.wrappedValue.count >= CustomReminder.limit)
    }

    private func add() { reminders.wrappedValue.append(CustomReminder()) }
}

/// Shown before the first reminder exists: a miniature screen waiting for one.
private struct EmptyReminders: View {
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.background, in: Circle())
                    .overlay(Circle().strokeBorder(.primary.opacity(0.12)))
                Text("Create a reminder").font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                ControlRow("Enabled") {
                    Toggle("Enabled", isOn: enabled).toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.brandPink)
                }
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
                    .onChange(of: reminder.sound) { _, name in if let name { Scheduler.shared.playSound(name) } }
                }
                Divider()
                ControlRow("Stay until Done") {
                    Toggle("Stay until Done", isOn: $reminder.sticky).toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.brandPink)
                }
                Divider()
                ControlRow("Position") { SpotGrid(selection: $reminder.spot) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Card parts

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

private struct PlayButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "play.circle").font(.system(size: 15)) }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show it on your screen")
    }
}

/// The miniature screen, outlined in pink on hover. A click shows the real thing on screen.
private struct PreviewWindow: View {
    let item: StagePreview.Item
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        StagePreview(item: item)
            .aspectRatio(StagePreviewView.aspect, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(hovering ? Color.brandPink : .primary.opacity(0.12), lineWidth: hovering ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .help("Click to show it on your screen")
    }
}

/// A grouped box of control rows, like a form section, for use inside a card.
private struct ControlBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08), lineWidth: 1))
    }
}

private struct ControlRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center) {
            Text(title).lineLimit(1)
            Spacer(minLength: 8)
            control
        }
        .padding(.vertical, 7)
    }
}

/// Nine dots on a little brand-coloured screen. The ringed one is where the nudge or reminder appears.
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
