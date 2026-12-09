import AppKit
import SwiftUI

/// Live miniature of the break screen that reacts immediately to every Break Screen setting.
/// Layers match `BreakView`: simulated desktop/window behind the break blurred with a `.fullScreenUI`-like dark veil,
/// real `Backdrop.render` blur (Gaussian or Metal Dual Kawase) at `backgroundOpacity`, then `BreakBackdropStyle(dark:)`.
struct BreakPreview: View {
    let dark: Bool
    var message: String?

    @AppStorage(Key.showBreakClock) private var showClock = true
    @AppStorage(Key.rollingBreakDigits) private var rollingDigits = false
    @AppStorage(Key.showWindowsBehindBreak) private var showWindows = true
    @AppStorage(Key.windowBlur) private var windowBlur = 0.65
    @AppStorage(Key.backgroundOpacity) private var backgroundOpacity = 0.20
    @AppStorage(Key.background) private var background = 0
    @AppStorage(Key.customImage) private var customImage = ""
    @AppStorage(Key.wallpaperAlgorithm) private var wallpaperAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.customAlgorithm) private var customAlgorithm = ImageBlur.gaussian
    @AppStorage(Key.wallpaperSigma) private var wallpaperSigma = 60.0
    @AppStorage(Key.customRadius) private var customRadius = 0.0
    @AppStorage(Key.breakMode) private var breakMode = 0
    @AppStorage(Key.escAction) private var escAction = 0
    @AppStorage(Key.exercise) private var exercise = false
    @AppStorage(Key.exerciseName) private var exerciseName = "pull-ups"

    @ViewState private var renderedBackdrop: NSImage?
    @ViewState private var seconds = 19

    private nonisolated static let limit = 768

    private struct BackdropRequest: Hashable {
        let background: Int
        let customImage: String
        let algorithm: ImageBlur
        let radius: Double
    }

    private var request: BackdropRequest {
        BackdropRequest(
            background: background,
            customImage: customImage,
            algorithm: background == 0 ? wallpaperAlgorithm : customAlgorithm,
            radius: background == 0 ? wallpaperSigma : customRadius
        )
    }

    init(dark: Bool, message: String? = nil) {
        self.dark = dark
        self.message = message
        guard Snapshots.active else { return }
        let d = UserDefaults.standard
        let bg = d.integer(forKey: Key.background)
        let customPath = d.string(forKey: Key.customImage) ?? ""
        let settings = ImageSettings.saved(wallpaper: bg != 2)
        let req = BackdropRequest(background: bg, customImage: customPath, algorithm: settings.algorithm, radius: settings.radius)
        _renderedBackdrop = ViewState(initialValue: Self.renderBackdrop(for: req, systemWallpaper: nil))
    }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 820
            ZStack {
                backdropLayers(size: geo.size)
                    .modifier(BreakBackdropStyle(dark: dark))

                if showClock {
                    clockView(scale: s)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 16 * s)
                }

                VStack(spacing: 8 * s) {
                    Text(exercise ? "Time for \(exerciseName.isEmpty ? "reps" : exerciseName)" : Scheduler.copy[0].0)
                        .font(.system(size: 40 * s, weight: .bold))
                        .lineLimit(1)
                        .legible()

                    Text(message ?? Scheduler.copy[0].1)
                        .font(.system(size: max(9, 15.5 * s), weight: .medium))
                        .opacity(0.84)
                        .lineLimit(2)
                        .frame(maxWidth: geo.size.width * 0.72)
                        .legible()

                    Capsule()
                        .fill(.white.opacity(0.32))
                        .frame(width: 44 * s, height: max(1, 2 * s))
                        .padding(.vertical, 6 * s)

                    if exercise {
                        Label("Done", systemImage: "checkmark")
                            .font(.system(size: max(8, 12 * s), weight: .semibold))
                            .padding(.horizontal, 14 * s)
                            .padding(.vertical, 6 * s)
                            .background(Color.exerciseOrange, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                    } else {
                        Text(clock(seconds))
                            .font(.system(size: 32 * s, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.breakBlue)
                            .contentTransition(rollingDigits ? .numericText(countsDown: true) : .identity)
                            .animation(rollingDigits ? .default : nil, value: seconds)
                            .legible()
                    }
                }
                .multilineTextAlignment(.center)
                .offset(y: -14 * s)

                VStack(spacing: 7 * s) {
                    HStack(spacing: 8 * s) {
                        if breakMode != 2 {
                            miniPill(title: exercise ? "Skip" : "Skip Break", symbol: "chevron.forward.2", scale: s)
                        }
                        miniPill(title: "Lock Screen", symbol: "lock", scale: s)
                    }
                    VStack(spacing: 2 * s) {
                        Text("3 snoozes left today")
                        if breakMode != 2 {
                            Text(escAction == 1 ? "Press Esc twice to snooze 5 minutes" : "Press Esc twice to skip")
                        }
                    }
                    .font(.system(size: max(7, 10 * s), weight: .medium))
                    .opacity(0.58)
                    .legible()
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 16 * s)
            }
            .foregroundStyle(.white)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .aspectRatio(StagePreviewView.aspect, contentMode: .fit)
        .task(id: request) {
            guard !Snapshots.active else { return }
            if background == 1 {
                renderedBackdrop = nil
                return
            }
            if renderedBackdrop != nil {
                try? await Task.sleep(for: .milliseconds(45))
                guard !Task.isCancelled else { return }
            }
            let req = request
            let systemWall = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
            let img = await Task.detached(priority: .userInitiated) {
                Self.renderBackdrop(for: req, systemWallpaper: systemWall)
            }.value
            if !Task.isCancelled { renderedBackdrop = img }
        }
        .task {
            // Ticks live so toggling "Roll countdown digits" immediately shows rolling vs crisp stepping.
            guard !Snapshots.active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                seconds = seconds > 0 ? seconds - 1 : 19
            }
        }
    }

    @ViewBuilder
    private func clockView(scale s: CGFloat) -> some View {
        if Snapshots.active {
            Label("9:41 AM", systemImage: "clock")
                .font(.system(size: max(8, 13 * s), weight: .medium))
                .opacity(0.75)
                .legible()
        } else {
            TimelineView(.everyMinute) { ctx in
                Label(ctx.date.formatted(date: .omitted, time: .shortened), systemImage: "clock")
                    .font(.system(size: max(8, 13 * s), weight: .medium))
                    .opacity(0.75)
                    .legible()
            }
        }
    }

    private func miniPill(title: String, symbol: String, scale s: CGFloat) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: max(8, 11.5 * s), weight: .medium))
            .padding(.horizontal, 11 * s)
            .padding(.vertical, 5 * s)
            .background(.white.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.30), lineWidth: 0.75))
    }

    @ViewBuilder
    private func backdropLayers(size: CGSize) -> some View {
        ZStack {
            if showWindows {
                SimulatedDesktopBackdrop(dark: dark)
                    .blur(radius: windowBlur * 22)
                    // Matches BreakView's dark `.fullScreenUI` NSVisualEffectView frost so white copy stays legible.
                    .overlay(Color(red: 0.08, green: 0.08, blue: 0.11).opacity(windowBlur * 0.54))
            } else {
                Color.black
            }

            Group {
                if background == 1 {
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.10, blue: 0.45),
                                 Color(red: 0.55, green: 0.18, blue: 0.55),
                                 Color(red: 0.95, green: 0.55, blue: 0.35)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else if let img = renderedBackdrop {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.12, green: 0.16, blue: 0.32), Color(red: 0.08, green: 0.10, blue: 0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .opacity(showWindows ? backgroundOpacity : 1)

            if exercise {
                Color.exerciseOrange.opacity(0.55)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    nonisolated private static func renderBackdrop(for req: BackdropRequest, systemWallpaper: URL?) -> NSImage? {
        guard req.background != 1 else { return nil }
        if req.background == 2 {
            guard !req.customImage.isEmpty else { return nil }
            let settings = ImageSettings(algorithm: req.algorithm, radius: req.radius, wallpaper: false)
            return Backdrop.render(URL(fileURLWithPath: req.customImage), settings, limit: limit)
        }
        let settings = ImageSettings(algorithm: req.algorithm, radius: req.radius, wallpaper: true)
        if let systemWallpaper, let rendered = Backdrop.render(systemWallpaper, settings, limit: limit) {
            return rendered
        }
        return Backdrop.bundled.flatMap { Backdrop.render($0, settings, limit: limit) }
    }
}

/// Miniature desktop + app window rendered behind the break layer so window blur and background opacity give immediate
/// visual feedback in both Light and Dark profiles.
private struct SimulatedDesktopBackdrop: View {
    let dark: Bool
    private static let wall: NSImage? = Backdrop.bundled.flatMap(NSImage.init(contentsOf:))

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                if let wall = Self.wall {
                    Image(nsImage: wall).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                }

                if dark { Color.black.opacity(0.42) }

                Rectangle()
                    .fill(dark ? Color.black.opacity(0.45) : Color.white.opacity(0.5))
                    .frame(height: h * 0.055)
                    .frame(maxHeight: .infinity, alignment: .top)

                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: h * 0.03) {
                        HStack(spacing: w * 0.01) {
                            Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: h * 0.028)
                            Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: h * 0.028)
                            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: h * 0.028)
                        }
                        .padding(.bottom, h * 0.02)

                        ForEach(0..<4, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(idx == 1 ? Color.brandPink.opacity(0.65) : (dark ? .white.opacity(0.16) : .black.opacity(0.14)))
                                .frame(width: w * (idx == 1 ? 0.12 : 0.10), height: h * 0.032)
                        }
                        Spacer()
                    }
                    .padding(w * 0.025)
                    .frame(width: w * 0.19)
                    .background(dark ? Color(white: 0.14) : Color(white: 0.92))

                    VStack(alignment: .leading, spacing: h * 0.032) {
                        HStack {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(dark ? .white.opacity(0.24) : .black.opacity(0.22))
                                .frame(width: w * 0.22, height: h * 0.045)
                            Spacer()
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.brandOrange.opacity(0.85))
                                .frame(width: w * 0.08, height: h * 0.045)
                        }

                        VStack(alignment: .leading, spacing: h * 0.024) {
                            codeBar(width: w * 0.42, color: dark ? Color.cyan.opacity(0.65) : Color.blue.opacity(0.65), h: h)
                            codeBar(width: w * 0.34, color: dark ? .white.opacity(0.22) : .black.opacity(0.20), h: h)
                            codeBar(width: w * 0.46, color: Color.brandPink.opacity(0.60), h: h)
                            codeBar(width: w * 0.28, color: dark ? .white.opacity(0.20) : .black.opacity(0.18), h: h)
                            codeBar(width: w * 0.38, color: dark ? Color.green.opacity(0.55) : Color.teal.opacity(0.65), h: h)
                        }

                        Spacer()
                    }
                    .padding(w * 0.03)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(dark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color.white)
                }
                .frame(width: w * 0.78, height: h * 0.74)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dark ? .white.opacity(0.14) : .black.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }

    private func codeBar(width: CGFloat, color: Color, h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(color)
            .frame(width: width, height: h * 0.032)
    }
}
