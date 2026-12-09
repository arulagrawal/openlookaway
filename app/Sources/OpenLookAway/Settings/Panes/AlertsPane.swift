import SwiftUI

/// The two alerts before a break, each a card with a live Metal miniature beside its settings: the heads-up pill under
/// the menu bar, and the countdown that follows the pointer for the last five seconds.
struct PreBreakAlertsPane: View {
    @AppStorage(Key.alertPosition) private var position = 1
    @AppStorage(Key.headsUpLead) private var lead = 60
    @AppStorage(Key.headsUpVisible) private var visible = 8
    @AppStorage(Key.headsUpSound) private var chime = ""
    @AppStorage(Key.headsUpLevel) private var chimeLevel = 1.0
    @AppStorage(Key.floatingCountdown) private var floating = true

    var body: some View {
        CardSection(footnote: "Hover the pill and +1, +5 and +15 appear to snooze the break by that many minutes. Click a preview to see it on your screen.") {
            headsUp
        }
        CardSection(footnote: "It follows your pointer for the last five seconds, so the break never starts without warning.") {
            countdown
        }
    }

    // MARK: Heads-up

    private var headsUp: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader("Menu Bar Pill", blurb: "A glass pill under the menu bar counts down to your next break.",
                       play: { HUD.headsUp(Scheduler.shared) })
            HStack(alignment: .top, spacing: 16) {
                PreviewWindow(item: .headsUp(position: position, lead: lead, visible: visible),
                              off: lead == 0 ? "Heads-up is off" : nil) { HUD.headsUp(Scheduler.shared) }
                ControlBox {
                    ControlRow("When") {
                        Picker("Show a heads-up", selection: $lead) {
                            Text("Never").tag(0)
                            Text("30 seconds before").tag(30)
                            Text("1 minute before").tag(60)
                            Text("2 minutes before").tag(120)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Divider()
                    ControlRow("Stays for") {
                        Picker("Keep it visible for", selection: $visible) {
                            ForEach([5, 8, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(lead == 0)
                    }
                    Divider()
                    ControlRow("Sound") {
                        Picker("Play a sound", selection: $chime) {
                            Text("None").tag("")
                            SoundChoices { $0 }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(lead == 0)
                        .onChange(of: chime) { playChime() }
                    }
                    Divider()
                    ControlRow("Volume") { VolumeSlider(value: $chimeLevel, release: playChime) }
                        .disabled(lead == 0 || chime.isEmpty)
                    Divider()
                    ControlRow("Position") { TopSpotPicker(selection: $position, disabled: lead == 0) }
                }
                .frame(width: 232)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func playChime() {
        if !chime.isEmpty { Scheduler.shared.playSound(chime, level: chimeLevel) }
    }

    // MARK: Cursor countdown

    private var countdown: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader("Cursor Countdown", blurb: "A small pill counts the last seconds down next to your pointer.",
                       play: { HUD.previewCountdown(Scheduler.shared) })
            HStack(alignment: .top, spacing: 16) {
                PreviewWindow(item: .countdown(enabled: floating), off: floating ? nil : "Countdown is off") {
                    HUD.previewCountdown(Scheduler.shared)
                }
                ControlBox {
                    ToggleRow("Enabled", isOn: $floating)
                    Divider()
                    ControlRow("Appears") { Text("Last 5 seconds").foregroundStyle(.secondary) }
                }
                .frame(width: 232)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three dots under a miniature menu bar on a brand-coloured screen. The ringed one is where the heads-up pill sits.
private struct TopSpotPicker: View {
    @Binding var selection: Int
    var disabled = false
    private static let names = ["Top left", "Top center", "Top right"]

    var body: some View {
        SpotScreen(size: CGSize(width: 96, height: 36), menuBar: true) {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { i in
                    SpotButton(name: Self.names[i], selected: i == selection) { selection = i }
                }
            }
        }
        .opacity(disabled ? 0.45 : 1)
        .allowsHitTesting(!disabled)
        .animation(.spring(duration: 0.25), value: selection)
    }
}
