import SwiftUI

/// The window that drops down from the menu bar item.
struct MenuPanel: View {
    let s: Scheduler
    let updater: Updater
    @ViewState var tab = 0
    var closePanel: () -> Void = {}
    var showSettings: () -> Void = {}

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                SegmentedTabs(selection: $tab, titles: ["Now", "Stats"])
                HStack {
                    Spacer()
                    PanelIconButton(symbol: "gearshape.fill") {
                        closePanel()
                        showSettings()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    .keyboardShortcut(",")
                    .help("Settings")
                }
            }

            if tab == 0 { now } else { StatsView(stats: s.stats) }

            VStack(spacing: 10) {
                Divider().opacity(0.5)
                HStack {
                    Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).keyboardShortcut("q")
                    Spacer()
                    if let v = updater.available {
                        Button(updater.installing ? "Updating…" : "Update to \(v)") { updater.install() }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.brandPink)
                            .disabled(updater.installing)
                    } else {
                        Text("v\(updater.current)")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var now: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().stroke(.primary.opacity(0.1), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(AngularGradient(colors: [.brandPink, .brandOrange, .brandPink], center: .center),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: .brandPink.opacity(0.22), radius: 8)
                    // No animation: it moves a fraction of a degree a second, and animating that redraws every frame.
                VStack(spacing: 2) {
                    if s.phase == .onBreak {
                        Text("On a break").font(.system(size: 18, weight: .semibold))
                    } else {
                        Text(clock(s.remaining))
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(s.isPaused || s.autoPauseReason != nil ? "paused" : "until your next break")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 142, height: 142)
            .opacity(s.isPaused || s.autoPauseReason != nil ? 0.5 : 1)

            if s.isPaused || s.autoPauseReason != nil || s.deferReason != nil {
                Text(s.status).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let reason = s.autoPauseReason, reason != "Away" {
                HStack(spacing: 8) {
                    if let app = s.micApp {
                        Button { s.ignoreMicApp() } label: { Text("Ignore \(app.localizedName ?? "this app")").frame(maxWidth: .infinity) }
                    }
                    Button { s.resumeAnyway() } label: { Text("Resume anyway").frame(maxWidth: .infinity) }
                }
                .buttonStyle(GlassPill())
                .glassGroup(spacing: 8)
                .lineLimit(1)
            }

            VStack(spacing: 8) {
                Button {
                    closePanel()
                    s.startBreak()
                } label: { Text("Take a break now").frame(maxWidth: .infinity) }
                .buttonStyle(GlassPill(prominent: true))

                HStack(spacing: 8) {
                    if s.isPaused {
                        Button { s.resume() } label: { Text("Resume").frame(maxWidth: .infinity) }
                    } else {
                        Menu {
                            Button("30 minutes") { s.pause(minutes: 30) }
                            Button("1 hour") { s.pause(minutes: 60) }
                            Button("2 hours") { s.pause(minutes: 120) }
                            Divider()
                            Button("Until I resume") { s.pause(minutes: nil) }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Pause")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .opacity(0.6)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                    }
                    Button { s.skipNext() } label: { Text("Skip next").frame(maxWidth: .infinity) }
                }
                .buttonStyle(GlassPill())
                .glassGroup(spacing: 8)
            }
        }
    }

    private var progress: Double {
        guard s.phase == .working, s.workSeconds > 0 else { return 1 }
        return Double(max(s.remaining, 0)) / Double(s.workSeconds)
    }
}

private struct SegmentedTabs: View {
    @Binding var selection: Int
    let titles: [String]
    @Namespace private var slot

    var body: some View {
        HStack(spacing: 2) {
            ForEach(titles.indices, id: \.self) { i in
                let selected = selection == i
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { selection = i }
                } label: {
                    Text(titles[i])
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 5)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(.background.opacity(0.001))
                                    .glassCapsule()
                                    .matchedGeometryEffect(id: "slot", in: slot)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(.primary.opacity(0.07)))
    }
}

private struct PanelIconButton: View {
    let symbol: String
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct StatsView: View {
    let stats: DayStats

    var body: some View {
        VStack(spacing: 14) {
            Text("Today's Screen Score").font(.system(size: 13, weight: .semibold))
            ZStack(alignment: .bottom) {
                Gauge(fraction: 1).stroke(.primary.opacity(0.1), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                Gauge(fraction: Double(stats.score) / 100)
                    .stroke(LinearGradient(colors: [.brandPink, .brandOrange], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .shadow(color: .brandPink.opacity(0.22), radius: 6)
                Text("\(stats.score)").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 150, height: 80)
            Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)

            Section(title: "Breaks", symbol: "eye.fill") {
                Row(color: .brandPink, label: "Breaks taken", value: "\(stats.taken)", detail: duration(stats.takenSeconds))
                Row(color: .brandPink, label: "Natural breaks", value: "\(stats.natural)", detail: duration(stats.naturalSeconds))
                Row(color: .brandPink, label: "Skipped / snoozed", value: "\(stats.skipped + stats.snoozed)", detail: nil)
            }
            Section(title: "Screen time", symbol: "bolt.fill") {
                Row(color: .brandOrange, label: "Total screen time", value: duration(stats.screenSeconds), detail: nil)
                Row(color: .brandOrange, label: "Longest stretch", value: duration(stats.longestStretch), detail: nil)
            }
        }
    }

    private var caption: String {
        switch stats.score {
        case 90...: "Great pacing today. Keep it up."
        case 70..<90: "Pretty good. Take the next one."
        case 50..<70: "A few too many skips today."
        default: "Your eyes could really use a break."
        }
    }

    private struct Gauge: Shape {
        var fraction: Double
        func path(in r: CGRect) -> Path {
            Path { p in
                p.addArc(center: CGPoint(x: r.midX, y: r.maxY), radius: r.width / 2 - 5,
                         startAngle: .degrees(180), endAngle: .degrees(180 + 180 * fraction), clockwise: false)
            }
        }
    }

    private struct Section<Content: View>: View {
        let title: String
        let symbol: String
        @ViewBuilder var content: Content
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Tile(symbol: symbol, size: 20)
                    Text(title).font(.system(size: 12, weight: .semibold))
                }
                content
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
        }
    }

    private struct Row: View {
        let color: Color
        let label: String
        let value: String
        let detail: String?
        var body: some View {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
                Spacer()
                Text(value).monospacedDigit()
                if let detail { Text(detail).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing) }
            }
            .font(.system(size: 12))
        }
    }
}
