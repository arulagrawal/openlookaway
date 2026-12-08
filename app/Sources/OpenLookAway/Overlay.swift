import AppKit
import CoreImage
import SwiftUI

private final class KeyWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { true }
}

/// Full-screen break overlay on every display.
@MainActor
enum Overlay {
    private static var windows: [NSWindow] = []
    private static var screenObserver: NSObjectProtocol?
    private static var previousPresentation: NSApplication.PresentationOptions?
    private static var escMonitor: Any?
    private static var lastEsc = Date.distantPast

    private static var transition = 0

    static func show(_ s: Scheduler) {
        transition += 1
        removeObservers()
        windows.forEach { $0.orderOut(nil) }
        windows = []
        if previousPresentation == nil { previousPresentation = NSApp.presentationOptions }
        var options: NSApplication.PresentationOptions = [.hideMenuBar, .hideDock]
        if UserDefaults.standard.integer(forKey: Key.breakMode) == 2 {
            options.insert(.disableProcessSwitching)
        }
        NSApp.presentationOptions = options
        NSApp.activate(ignoringOtherApps: true)
        presentWindows(s, fadeIn: true)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                let old = windows
                windows = []
                presentWindows(s, fadeIn: false)
                old.forEach { $0.orderOut(nil) }
            }
        }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.keyCode == 53 else { return e }
            if Date.now.timeIntervalSince(lastEsc) < 1 { doubleEscape(s) } else { lastEsc = .now }
            return nil
        }
    }

    private static func presentWindows(_ s: Scheduler, fadeIn: Bool) {
        var added: [NSWindow] = []
        for screen in NSScreen.screens {
            let w = KeyWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isOpaque = false
            w.backgroundColor = .clear
            w.isReleasedWhenClosed = false
            // The fade animates this container's layer, not the window's alpha.
            let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            container.wantsLayer = true
            container.layer?.opacity = fadeIn ? 0 : 1
            let host = NSHostingView(rootView: BreakView(s: s, backdrop: Backdrop.image(for: screen), topInset: screen.safeAreaInsets.top))
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            w.contentView = container
            w.setFrame(screen.frame, display: false)
            w.hasShadow = false
            w.orderFrontRegardless()
            // Lay out and draw the first frame now so the fade doesn't start on an empty window.
            w.displayIfNeeded()
            added.append(w)
        }
        windows.append(contentsOf: added)
        windows.first?.makeKey()
        if fadeIn { fade(added, to: 1) }
    }

    /// Core Animation runs the fade in the render server, so a busy main thread
    /// (a backdrop render, a sound loading) can't make it stutter or skip to the end.
    private static func fade(_ targets: [NSWindow], to opacity: Float, completion: (() -> Void)? = nil) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        for w in targets {
            guard let layer = w.contentView?.layer else { continue }
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = layer.presentation()?.opacity ?? layer.opacity
            animation.toValue = opacity
            animation.duration = 0.5
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.opacity = opacity
            layer.add(animation, forKey: "fade")
        }
        CATransaction.commit()
    }

    private static func removeObservers() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        lastEsc = .distantPast
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
    }

    static func hide(returningTo app: NSRunningApplication?) {
        removeObservers()
        let old = windows
        let currentTransition = transition
        old.forEach { $0.ignoresMouseEvents = true }
        fade(old, to: 0) {
            MainActor.assumeIsolated {
                old.forEach { $0.orderOut(nil) }
                guard transition == currentTransition else { return }
                windows = []
                if let previousPresentation { NSApp.presentationOptions = previousPresentation }
                previousPresentation = nil
                app?.activate()
            }
        }
    }

    private static func doubleEscape(_ s: Scheduler) {
        let d = UserDefaults.standard
        if d.integer(forKey: Key.escAction) == 1, s.snoozesLeft > 0 { return s.snooze(minutes: 5) }
        if BreakView.canSkip(s) { s.skipNext() }
    }
}

/// Break background: the user's wallpaper blurred, a gradient, or their own image.
enum ImageBlur: String, CaseIterable {
    case gaussian = "Gaussian"
    case dualKawase = "Dual Kawase"
}

struct ImageSettings: Hashable {
    let algorithm: ImageBlur
    let radius: Double
    let wallpaper: Bool

    static func saved(wallpaper: Bool) -> Self {
        let d = UserDefaults.standard
        let algorithm = d.string(forKey: wallpaper ? Key.wallpaperAlgorithm : Key.customAlgorithm) ?? ""
        return Self(algorithm: ImageBlur(rawValue: algorithm) ?? .gaussian,
                    radius: d.double(forKey: wallpaper ? Key.wallpaperSigma : Key.customRadius), wallpaper: wallpaper)
    }
}

enum Backdrop {
    private static let lock = NSLock()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let kawase = DualKawase()
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        // Room for full-size backdrops on two 5K displays (about 59 MB each).
        cache.totalCostLimit = 192 * 1024 * 1024
        return cache
    }()
    static var bundled: URL? { Bundle.main.url(forResource: "wall-blue", withExtension: "jpg") }

    /// The images to try for a screen, best first, and the pixel size to render them at.
    private struct Plan: Sendable {
        var sources: [(url: URL, settings: ImageSettings)]
        var limit: Int

        func render() -> NSImage? {
            for source in sources {
                if let img = Backdrop.render(source.url, source.settings, limit: limit) { return img }
            }
            return nil
        }
    }

    @MainActor private static func plan(for screen: NSScreen) -> Plan {
        let d = UserDefaults.standard
        let limit = Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
        var sources: [(url: URL, settings: ImageSettings)] = []
        let background = d.integer(forKey: Key.background)
        if background == 1 { return Plan(sources: [], limit: limit) }
        if background == 2, let path = d.string(forKey: Key.customImage), !path.isEmpty {
            sources.append((URL(fileURLWithPath: path), .saved(wallpaper: false)))
        }
        for url in [NSWorkspace.shared.desktopImageURL(for: screen), bundled].compactMap({ $0 }) {
            sources.append((url, .saved(wallpaper: true)))
        }
        return Plan(sources: sources, limit: limit)
    }

    @MainActor static func image(for screen: NSScreen) -> NSImage? { plan(for: screen).render() }

    /// Render every screen's backdrop in the background ahead of a break, so
    /// showing the break finds them in the cache.
    @MainActor static func prewarm() {
        let plans = NSScreen.screens.map(plan(for:))
        Task.detached(priority: .utility) { plans.forEach { _ = $0.render() } }
    }

    static func render(_ url: URL, _ settings: ImageSettings, limit: Int) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        let revision = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.path)|\(revision?.timeIntervalSince1970 ?? 0)|\(settings)|\(limit)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        let fit = min(1, CGFloat(limit) / max(source.extent.width, source.extent.height))
        let full = CGRect(x: 0, y: 0, width: max(1, (source.extent.width * fit).rounded()),
                          height: max(1, (source.extent.height * fit).rounded()))
        let radius = min(120, max(0, settings.radius)) * fit
        // A heavy blur leaves no detail a smaller image can't hold, so the result is kept at up to 1/8 size and the
        // display scales it up. Sigma stays at least 8 pixels at that size, so scaling up adds no steps.
        let shrink = min(8, max(1, (radius / 8).rounded(.down)))
        let extent = CGRect(x: 0, y: 0, width: max(1, (full.width / shrink).rounded()),
                            height: max(1, (full.height / shrink).rounded()))
        func resized(_ image: CIImage, from: CGRect, to: CGRect) -> CIImage {
            image.transformed(by: CGAffineTransform(scaleX: to.width / from.width, y: to.height / from.height)).cropped(to: to)
        }
        var image = resized(source, from: source.extent, to: full)
        var renderer = context
        // The result is cached as a CGImage, so nothing the render used is needed after it.
        defer {
            context.clearCaches()
            kawase?.purge()
        }
        if radius > 0 {
            if settings.algorithm == .dualKawase, let kawase, let filtered = kawase.filter(image, radius: radius) {
                // Dual Kawase blends discrete pyramid levels, so it blurs at full size to keep its look and shrinks after.
                image = resized(filtered, from: full, to: extent)
                renderer = kawase.context
            } else {
                // The same Gaussian on the shrunk image, for a fraction of the work.
                image = resized(image, from: full, to: extent).clampedToExtent().applyingGaussianBlur(sigma: radius / shrink).cropped(to: extent)
            }
        }
        guard let cg = renderer.createCGImage(image, from: extent, format: .RGBA8,
                                              colorSpace: source.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                              deferred: false) else { return nil }
        let result = NSImage(cgImage: cg, size: extent.size)
        cache.setObject(result, forKey: key, cost: cg.bytesPerRow * cg.height)
        return result
    }
}

struct BreakView: View {
    @Environment(\.colorScheme) private var systemScheme
    let s: Scheduler
    let backdrop: NSImage?
    var topInset: CGFloat = 0
    @AppStorage(Key.showBreakClock) private var showClock = true
    @AppStorage(Key.rollingBreakDigits) private var rollingDigits = false
    @AppStorage(Key.showWindowsBehindBreak) private var showWindows = true
    @AppStorage(Key.windowBlur) private var windowBlur = 0.65
    @AppStorage(Key.backgroundOpacity) private var backgroundOpacity = 0.20
    @AppStorage(Key.breakMode) private var mode = 0

    static let balancedDelay = 5

    static func canSkip(_ s: Scheduler) -> Bool {
        switch UserDefaults.standard.integer(forKey: Key.breakMode) {
        case 2: return false
        case 1: return s.breakElapsed >= balancedDelay
        default: return true
        }
    }

    var body: some View {
        ZStack {
            if showClock {
                TimelineView(.everyMinute) { ctx in
                    Label(ctx.date.formatted(date: .omitted, time: .shortened), systemImage: "clock")
                        .font(.system(size: 13, weight: .medium))
                        .opacity(0.7)
                        .legible()
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, max(36, topInset + 12))
            }

            VStack(spacing: 14) {
                Text(s.title)
                    .font(.system(size: 44, weight: .bold))
                    .legible()
                Text(s.message)
                    .font(.system(size: 17, weight: .medium))
                    .opacity(0.8)
                    .frame(maxWidth: 560)
                    .legible()
                Capsule().fill(.white.opacity(0.3)).frame(width: 60, height: 2).padding(.vertical, 14)
                if s.isExercise {
                    Button { s.endBreak(completed: true) } label: { Label("Done", systemImage: "checkmark") }
                        .buttonStyle(GlassPill(prominent: true, tint: .exerciseOrange))
                        .controlSize(.large)
                } else {
                    Text(clock(s.displayedBreakTime))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.breakBlue)
                        // The roll never settles with a tick every second, so the whole screen redraws at the display's
                        // rate for the entire break. Without it nothing animates.
                        .contentTransition(rollingDigits ? .numericText(countsDown: true) : .identity)
                        .animation(rollingDigits ? .default : nil, value: s.displayedBreakTime)
                        .legible()
                }
            }
            .multilineTextAlignment(.center)
            .offset(y: -40)

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    if mode != 2 {
                        Button { s.skipNext() } label: {
                            HStack(spacing: 6) {
                                if mode == 1 && s.breakElapsed < Self.balancedDelay {
                                    Circle().trim(from: 0, to: Double(s.breakElapsed) / Double(Self.balancedDelay))
                                        .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                        .frame(width: 12, height: 12)
                                        .animation(.linear(duration: 1), value: s.breakElapsed)
                                } else {
                                    Image(systemName: "chevron.forward.2")
                                }
                                Text(s.isExercise ? "Skip" : "Skip Break")
                            }
                        }
                        .disabled(!Self.canSkip(s))
                    }
                    Button { System.lockScreen() } label: { Label("Lock Screen", systemImage: "lock") }
                }
                .buttonStyle(GlassPill())
                .glassGroup(spacing: 10)

                VStack(spacing: 5) {
                    Text(s.snoozesLeft == 1 ? "1 snooze left today" : "\(s.snoozesLeft) snoozes left today")
                    if mode != 2 {
                        HStack(spacing: 5) {
                            Text("Press")
                            Text("Esc").font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.4)))
                            Text(UserDefaults.standard.integer(forKey: Key.escAction) == 1 ? "twice to snooze 5 minutes" : "twice to skip")
                        }
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .opacity(0.55)
                .legible()
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .background { background.modifier(BreakBackdropStyle(dark: systemScheme == .dark)) }
        .ignoresSafeArea()
        .foregroundStyle(.white)
    }

    @ViewBuilder private var background: some View {
        GeometryReader { geometry in
            ZStack {
                if showWindows {
                    if windowBlur > 0 { Blur().opacity(windowBlur) }
                } else {
                    Color.black
                }
                Group {
                    if let backdrop {
                        Image(nsImage: backdrop).resizable().scaledToFill()
                    } else {
                        LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.45), Color(red: 0.55, green: 0.18, blue: 0.55), Color(red: 0.95, green: 0.55, blue: 0.35)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .opacity(showWindows ? backgroundOpacity : 1)

                if s.isExercise { Color.exerciseOrange.opacity(0.55) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
    }
}

struct Blur: NSViewRepresentable {
    var material = NSVisualEffectView.Material.fullScreenUI
    /// Rounds the effect view itself; a SwiftUI clipShape leaves the AppKit view rectangular underneath.
    var cornerRadius: CGFloat = 0
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        if cornerRadius > 0 {
            let r = cornerRadius, side = r * 2 + 1
            let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
            mask.resizingMode = .stretch
            v.maskImage = mask
        }
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
