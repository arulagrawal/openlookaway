import SwiftUI

// Shared card primitives for Settings panes: borderless section-header cards, a title with an inline play button and
// short blurb, hover-outlined live miniatures, grouped ControlBox rows, and brand-gradient spot pickers.

/// A section whose header holds a free-standing card. The grouped form draws no box around it, so the card stands on its
/// own, and the header font is reset so the card's text keeps body size.
struct CardSection<Card: View, Footer: View>: View {
    @ViewBuilder var card: Card
    @ViewBuilder var footer: Footer

    var body: some View {
        Section {
        } header: {
            card.font(.body)
        } footer: {
            footer
        }
    }
}

extension CardSection where Footer == EmptyView {
    init(@ViewBuilder card: () -> Card) {
        self.init(card: card, footer: { EmptyView() })
    }
}

extension CardSection where Footer == Footnote {
    init(footnote: String, @ViewBuilder card: () -> Card) {
        self.init(card: card, footer: { Footnote(footnote) })
    }
}

/// The card's title, a play button that shows the real thing on screen, an optional blurb, and optional trailing control.
struct CardHeader<Trailing: View>: View {
    let title: String
    var blurb: String?
    var play: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.headline).foregroundStyle(.primary)
                if let play { PlayButton(action: play) }
                Spacer(minLength: 8)
                trailing
            }
            if let blurb {
                Text(blurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(_ title: String, blurb: String? = nil, play: (() -> Void)? = nil) {
        self.init(title: title, blurb: blurb, play: play, trailing: { EmptyView() })
    }
}

struct PlayButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "play.circle").font(.system(size: 15)) }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show it on your screen")
    }
}

/// Any miniature, outlined in pink on hover. A click shows the real thing on screen. `off` dims the miniature and says
/// why nothing is playing in it.
struct PreviewFrame<Content: View>: View {
    var off: String?
    let action: () -> Void
    @ViewBuilder var content: Content
    @ViewState private var hovering = false

    var body: some View {
        content
            .overlay {
                if let off {
                    ZStack {
                        Color.black.opacity(0.55)
                        Text(off).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(hovering ? Color.brandPink : .primary.opacity(0.12), lineWidth: hovering ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .help("Click to show it on your screen")
    }
}

/// The miniature screen that loops a real nudge, reminder or alert, in a `PreviewFrame`. The pointer over it is passed on,
/// so a heads-up reacts to the real pointer the way it does on screen.
struct PreviewWindow: View {
    let item: StagePreview.Item
    var off: String?
    let action: () -> Void
    @ViewState private var pointer: CGPoint?

    var body: some View {
        PreviewFrame(off: off, action: action) {
            StagePreview(item: item, pointer: pointer)
                .aspectRatio(StagePreviewView.aspect, contentMode: .fit)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): pointer = p
            case .ended: pointer = nil
            }
        }
    }
}

/// A grouped box of control rows, like a form section, for use inside a card.
struct ControlBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08), lineWidth: 1))
    }
}

struct ControlRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center) {
            Text(title).lineLimit(1).foregroundStyle(.primary)
            Spacer(minLength: 8)
            control
        }
        .padding(.vertical, 7)
    }
}

/// A row with a small brand-pink switch.
struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        ControlRow(title) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.brandPink)
        }
    }
}

/// A row with a tick-free pink slider and its value read out beside it.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var readout: String
    var width: CGFloat = 170

    private var snapped: Binding<Double> {
        Binding(get: { value }, set: { v in
            guard let step, step > 0 else { return value = v }
            value = (v / step).rounded() * step
        })
    }

    var body: some View {
        ControlRow(title) {
            HStack(spacing: 8) {
                // Rounding in the binding keeps macOS from drawing tick marks for every step.
                Slider(value: snapped, in: range)
                    .tint(.brandPink)
                    .accessibilityLabel(title)
                    .accessibilityValue(readout)
                    .frame(width: width)
                Text(readout).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            }
        }
    }
}

/// Shown before a card's first item exists: a dashed outline with a plus, waiting for one.
struct EmptyCard: View {
    let title: String
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: compact ? 4 : 8) {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                    .frame(width: compact ? 34 : 44, height: compact ? 34 : 44)
                    .background(.background, in: Circle())
                    .overlay(Circle().strokeBorder(.primary.opacity(0.12)))
                Text(title).font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 14 : 28)
            .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Spots

/// A little brand-coloured screen to hold dots, one per place something can appear.
struct SpotScreen<Content: View>: View {
    let size: CGSize
    var menuBar = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            if menuBar {
                Rectangle().fill(.white.opacity(0.22)).frame(height: 6)
            }
            content.padding(3)
        }
        .frame(width: size.width, height: size.height)
        .background(LinearGradient(colors: [.brandPink, .brandOrange], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
    }
}

/// One dot on a `SpotScreen`. The ringed one is where the nudge, reminder or alert appears.
struct SpotButton: View {
    let name: String
    let selected: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.white.opacity(selected ? 1 : hovering ? 0.8 : 0.45))
                    .frame(width: selected ? 14 : hovering ? 11 : 9)
                    .shadow(color: .black.opacity(selected ? 0.25 : 0), radius: 2, y: 1)
                Circle().fill(Color.brandPink).frame(width: selected ? 6 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A volume slider between the SF Symbols speakers, like the volume sliders in System Settings › Sound.
/// `release` runs when the knob is let go, to play the sound at its new level.
struct VolumeSlider: View {
    @Binding var value: Double
    var width: CGFloat = 96
    var release: () -> Void = {}

    var body: some View {
        Slider(value: $value, in: 0...1) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill")
        } onEditingChanged: { editing in
            if !editing { release() }
        }
        .labelsHidden()
        .imageScale(.small)
        .foregroundStyle(.secondary)
        .tint(.brandPink)
        .frame(width: width + 44)
    }
}
