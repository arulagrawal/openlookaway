import SwiftUI
import UniformTypeIdentifiers

/// Breaks › Look: what sits behind the break, and its tint in light and dark mode. Every setting updates the miniature at
/// the top of the pane immediately.
struct LookTab: View {
    /// Which appearance profile the sliders edit and the miniature shows.
    @Binding var dark: Bool
    @AppStorage(Key.windowBlur) private var windowBlur = 0.65
    @AppStorage(Key.backgroundOpacity) private var backgroundOpacity = 0.20
    @AppStorage(Key.customRadius) private var customRadius = 0.0
    @AppStorage(Key.wallpaperAlgorithm) private var wallpaperAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.customAlgorithm) private var customAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.wallpaperSigma) private var wallpaperSigma = 60.0
    @AppStorage(Key.showWindowsBehindBreak) private var showWindows = true
    @AppStorage(Key.background) private var background = 0
    @AppStorage(Key.customImage) private var customImage = ""

    var body: some View {
        CardSection {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader("Background")
                backgroundRows
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            if background != 1 || showWindows {
                Footnote("Image blur softens the wallpaper or custom image. Window blur softens live windows behind the break.")
            }
        }

        CardSection(footnote: "Breaks use the light or dark profile to match the current macOS appearance.") {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Light & Dark", blurb: "Tint the break for light and dark mode. The preview above shows the profile you are editing.") {
                    Picker("Edit appearance", selection: $dark) {
                        Text("Light").tag(false)
                        Text("Dark").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                ProfileRows(dark: dark).id(dark)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var backgroundRows: some View {
        ControlBox {
            ControlRow("Background") {
                Picker("Background", selection: $background) {
                    Text("Wallpaper").tag(0)
                    Text("Gradient").tag(1)
                    Text("Custom").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .onChange(of: background) { _, new in if new == 2 && customImage.isEmpty { pickImage() } }

            if background == 2 {
                Divider()
                ControlRow("Image") {
                    Button(customImage.isEmpty ? "Choose…" : URL(fileURLWithPath: customImage).lastPathComponent, action: pickImage)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if background != 1 {
                Divider()
                ControlRow("Blur algorithm") {
                    Picker("Image blur algorithm", selection: background == 0 ? $wallpaperAlgorithm : $customAlgorithm) {
                        ForEach(ImageBlur.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                BlurRadiusRow(radius: background == 0 ? $wallpaperSigma : $customRadius).id(background)
            }

            Divider()
            ToggleRow("Show windows behind break", isOn: $showWindows)

            if showWindows {
                Divider()
                SliderRow(title: "Window blur strength", value: $windowBlur, range: 0...1, step: 0.05, readout: percent(windowBlur))
                Divider()
                SliderRow(title: "Background opacity", value: $backgroundOpacity, range: 0...1, step: 0.05, readout: percent(backgroundOpacity))
            }
        }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { customImage = url.path } else if customImage.isEmpty { background = 0 }
    }
}

/// Breaks › Text: the clock and countdown on the break, and the user's own messages.
struct TextTab: View {
    /// Index of the custom message shown in the miniature.
    @Binding var shown: Int
    @AppStorage(Key.showBreakClock) private var showClock = true
    @AppStorage(Key.rollingBreakDigits) private var rollingDigits = false
    @AppStorage(Key.customMessages) private var stored = ""
    @ViewState private var messages: [String]

    init(shown: Binding<Int>) {
        _shown = shown
        _messages = ViewState(initialValue: (UserDefaults.standard.string(forKey: Key.customMessages) ?? "")
            .split(separator: "\n").map(String.init))
    }

    var body: some View {
        CardSection {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader("On Screen")
                ControlBox {
                    ToggleRow("Show clock", isOn: $showClock)
                    Divider()
                    ToggleRow("Roll countdown digits", isOn: $rollingDigits)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            Footnote("Rolling digits animate the countdown, which uses more battery.")
        }

        CardSection(footnote: "A random message is shown on each break. The eye picks the one the preview shows.") {
            messagesCard
        }
    }

    private var messagesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Custom Messages", blurb: "Your own words for the break screen.") {
                if !messages.isEmpty {
                    Button(action: addMessage) { Label("Add Message", systemImage: "plus") }
                        .buttonStyle(.bordered)
                }
            }

            if messages.isEmpty {
                EmptyCard(title: "Add a message", compact: true, action: addMessage)
            } else {
                ControlBox {
                    ForEach(messages.indices, id: \.self) { i in
                        if i > 0 { Divider() }
                        MessageRow(
                            text: Binding(get: { messages[i] }, set: { messages[i] = $0; save() }),
                            selected: shown == i,
                            select: { shown = i },
                            remove: { removeMessage(i) }
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addMessage() {
        messages.append("Look out of the window for a moment")
        shown = messages.count - 1
        save()
    }

    private func removeMessage(_ i: Int) {
        messages.remove(at: i)
        shown = min(shown, max(messages.count - 1, 0))
        save()
    }

    private func save() { stored = messages.joined(separator: "\n") }
}

private func percent(_ v: Double) -> String { v.formatted(.percent.precision(.fractionLength(0))) }

// MARK: - Parts

private struct ProfileRows: View {
    private var profile: BreakAppearance

    init(dark: Bool) { profile = BreakAppearance(dark: dark) }

    var body: some View {
        ControlBox {
            SliderRow(title: "Saturation", value: profile.$saturation, range: 0...2, readout: percent(profile.saturation))
            Divider()
            SliderRow(title: "Brightness", value: profile.$brightness, range: -1...1, readout: percent(profile.brightness))
            Divider()
            SliderRow(title: "Black overlay", value: profile.$overlay, range: 0...1, readout: percent(profile.overlay))
        }
    }
}

/// Whole-pixel slider plus a numeric field formatted to at most one decimal place so long fractions never overflow.
private struct BlurRadiusRow: View {
    @Binding var radius: Double
    @ViewState private var draft = ""
    @FocusState private var editing: Bool
    private var formatted: String { radius.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }

    var body: some View {
        ControlRow("Blur radius") {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { radius }, set: { radius = $0.rounded() }), in: 0...120)
                    .tint(.brandPink)
                    .accessibilityLabel("Image blur radius")
                    .frame(width: 170)
                TextField("Image blur radius", text: $draft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onSubmit { commit() }
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 52)
                Text("px").foregroundStyle(.secondary).fixedSize()
            }
        }
        .onAppear { draft = formatted }
        .onChange(of: radius) { draft = formatted }
        .onChange(of: editing) { if !editing { commit() } }
    }

    private func commit() {
        let separator = Locale.current.decimalSeparator ?? "."
        let number = draft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: separator, with: ".")
        if let value = Double(number), value.isFinite {
            radius = (min(120, max(0, value)) * 10).rounded() / 10
        }
        draft = formatted
    }
}

private struct MessageRow: View {
    @Binding var text: String
    let selected: Bool
    let select: () -> Void
    let remove: () -> Void
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button(action: select) { Image(systemName: selected ? "eye.circle.fill" : "eye.circle").font(.system(size: 15)) }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? Color.brandPink : .secondary)
                .help("Show this message in the preview")
            TextField("Message", text: $text, prompt: Text("Message"))
                .labelsHidden()
                .textFieldStyle(.plain)
                .focused($editing)
                .onChange(of: editing) { _, now in if now { select() } }
            Button(role: .destructive, action: remove) { Image(systemName: "trash").font(.system(size: 13)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Delete this message")
        }
        .padding(.vertical, 8)
    }
}
