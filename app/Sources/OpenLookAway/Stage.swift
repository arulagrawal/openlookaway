import AppKit
import QuartzCore
import ScreenCaptureKit
import SwiftUI

/// A damped spring that keeps its velocity when retargeted, so an animation can change course mid-flight.
struct Spring {
    var value: Double
    var target: Double
    var velocity = 0.0
    var response = 0.5
    var damping = 0.8

    init(_ value: Double) {
        self.value = value
        target = value
    }

    mutating func to(_ target: Double, _ response: Double, _ damping: Double) {
        self.target = target
        self.response = response
        self.damping = damping
    }

    /// Advances by `dt` seconds; returns whether it is still moving.
    mutating func step(_ dt: Double) -> Bool {
        let stiffness = pow(2 * .pi / response, 2), friction = 4 * .pi * damping / response
        let n = 4, h = dt / Double(n)
        for _ in 0..<n {
            velocity += (-stiffness * (value - target) - friction * velocity) * h
            value += velocity * h
        }
        if abs(value - target) < 0.002, abs(velocity) < 0.02 {
            value = target
            velocity = 0
            return false
        }
        return true
    }
}

/// An actor on the stage animates itself, paints into the scene, and may take clicks.
@MainActor
protocol StageActor: AnyObject {
    /// Advances the actor's clock; returns whether anything moved.
    func step(_ dt: Double) -> Bool
    /// Something is scheduled, so the clock has to keep running even while nothing moves.
    var busy: Bool { get }
    func paint(into scene: inout GlassScene)
    /// Clickable areas in stage points, with what a click does.
    var targets: [(CGRect, () -> Void)] { get }
    var finished: Bool { get }
    /// The pointer moved to `point`, in stage points. Returns whether the actor changed and needs frames.
    func pointer(at point: CGPoint) -> Bool
}

extension StageActor {
    func pointer(at point: CGPoint) -> Bool { false }
}

/// Things an actor schedules on its own clock, so a paused or slow frame can't reorder them.
struct Timeline {
    private var now = 0.0
    private var pending: [(at: Double, run: () -> Void)] = []

    mutating func after(_ seconds: Double, _ run: @escaping () -> Void) { pending.append((now + seconds, run)) }
    mutating func cancel() { pending = [] }
    var idle: Bool { pending.isEmpty }

    /// Moves the clock on and hands back what fell due. The caller runs them, since they reschedule on this timeline.
    mutating func advance(_ dt: Double) -> [() -> Void] {
        now += dt
        let due = pending.filter { $0.at <= now }.map(\.run)
        pending.removeAll { $0.at <= now }
        return due
    }
}

/// One full-screen, click-through panel that hosts every reminder and nudge. Glass is drawn with Metal so it can refract
/// a capture of the screen behind it, the way Liquid Glass can't in a panel that never becomes key.
@MainActor
final class Stage: NSObject {
    static let shared = Stage()

    private var panel: NSPanel?
    private let layer = CAMetalLayer()
    private var link: CADisplayLink?
    private var monitors: [Any] = []
    private var lastTime: CFTimeInterval?
    private(set) var actors: [StageActor] = []
    /// The captured screen and the part of the stage it covers, in points.
    private var backdrop: (texture: MTLTexture, rect: CGRect)?
    /// Bumped whenever something starts moving, so an older capture can't land over a newer one.
    private var generation = 0
    private var capturing = false
    /// New actors wait this long at most for a fresh capture, so they never start flat and then snap to refracted.
    private var holdUntil = Date.distantPast
    private var refreshTimer: Timer?

    var screenFrame: CGRect { panel?.frame ?? (NSScreen.main ?? NSScreen.screens[0]).frame }
    var scale: CGFloat { panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    /// Height of the menu bar strip, for placing orbs just below it.
    var menuBarHeight: CGFloat {
        let s = NSScreen.main ?? NSScreen.screens[0]
        return s.frame.maxY - s.visibleFrame.maxY
    }

    /// Where reminders appear: centred, a little above the middle.
    var home: CGPoint { CGPoint(x: screenFrame.width / 2, y: screenFrame.height * 0.32) }

    func add(_ actor: StageActor) {
        guard let renderer = GlassRenderer.shared else { return }
        if panel == nil { open(renderer) }
        actors.append(actor)
        recapture()
        link?.isPaused = false
    }

    private func open(_ renderer: GlassRenderer) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let p = NSPanel(contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = true
        p.acceptsMouseMovedEvents = true
        let view = StageView(stage: self)
        view.wantsLayer = true
        view.layer = layer
        renderer.configure(layer)
        layer.contentsScale = screen.backingScaleFactor
        layer.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                                    height: screen.frame.height * screen.backingScaleFactor)
        p.contentView = view
        p.setFrame(screen.frame, display: false)
        p.orderFrontRegardless()
        panel = p
        let l = view.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        let track: (NSEvent) -> Void = { [weak self] _ in self?.updateHitTesting() }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: track) as Any,
                    NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { track($0); return $0 } as Any]
        // The orb can sit for a long while; keep what it refracts roughly current.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIdle() }
        }
    }

    private func close() {
        link?.invalidate()
        link = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        backdrop = nil
        lastTime = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        if capturing, Date.now < holdUntil { return }
        let now = link.timestamp
        let dt = min(lastTime.map { now - $0 } ?? 1.0 / 120, 1.0 / 30)
        lastTime = now
        var moving = false
        for a in actors { moving = a.step(dt) || moving }
        actors.removeAll { $0.finished }
        if moving || actors.isEmpty { render() }
        updateHitTesting()
        if actors.isEmpty { close(); return }
        if !moving, !actors.contains(where: \.busy) {
            link.isPaused = true
            lastTime = nil
        }
    }

    private func render() {
        guard let renderer = GlassRenderer.shared else { return }
        var scene = GlassScene()
        scene.light = Self.light
        for a in actors { a.paint(into: &scene) }
        renderer.draw(scene, in: layer, backdrop: backdrop, scale: scale)
    }

    /// Takes clicks only over an actor's targets, so the rest of the screen stays usable.
    private func updateHitTesting() {
        guard let panel else { return }
        let point = stagePoint(NSEvent.mouseLocation)
        var changed = false
        for a in actors { changed = a.pointer(at: point) || changed }
        if changed { wake() }
        panel.ignoresMouseEvents = !actors.contains { $0.targets.contains { $0.0.contains(point) } }
    }

    fileprivate func click(at point: CGPoint) {
        for a in actors.reversed() {
            if let t = a.targets.first(where: { $0.0.contains(point) }) {
                t.1()
                recapture()
                wake()
                return
            }
        }
    }

    /// Restarts the clock after an actor changes its targets.
    func wake() {
        lastTime = nil
        link?.isPaused = false
    }

    func stagePoint(_ screenPoint: NSPoint) -> CGPoint {
        CGPoint(x: screenPoint.x - screenFrame.minX, y: screenFrame.maxY - screenPoint.y)
    }

    func screenPoint(_ stagePoint: CGPoint) -> NSPoint {
        NSPoint(x: stagePoint.x + screenFrame.minX, y: screenFrame.maxY - stagePoint.y)
    }

    // MARK: Backdrop

    /// The ripple and lens need the pixels behind the stage. They're only captured when the user allowed Screen
    /// Recording and left the ripple on; otherwise the glass is drawn without refraction.
    /// Glass and labels follow the app's appearance, which tracks the system unless `-appearance` overrides it.
    static var light: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua }

    static var refracts: Bool {
        UserDefaults.standard.bool(forKey: Key.rippleScreen) && CGPreflightScreenCaptureAccess()
    }

    /// Captures the whole screen before something new moves, since it may travel anywhere. The clock holds briefly
    /// for it, so nothing starts flat and then snaps to refracted.
    private func recapture() {
        guard panel != nil, Self.refracts else { backdrop = nil; return }
        generation += 1
        holdUntil = .now.addingTimeInterval(0.3)
        capture(CGRect(origin: .zero, size: screenFrame.size))
    }

    /// While everything rests, refreshes only the part of the screen behind the scene.
    private func refreshIdle() {
        guard Self.refracts else { backdrop = nil; return }
        guard panel != nil, link?.isPaused == true, !capturing else { return }
        var scene = GlassScene()
        for a in actors { a.paint(into: &scene) }
        let rect = scene.bounds.intersection(CGRect(origin: .zero, size: screenFrame.size)).integral
        guard !rect.isNull, !rect.isEmpty else { return }
        capture(rect)
    }

    private func capture(_ rect: CGRect) {
        capturing = true
        let frame = screenFrame, scale = scale, requested = generation
        Task { [weak self] in
            let image = await Self.capture(display: frame, rect: rect, scale: scale)
            guard let self else { return }
            capturing = false
            guard requested == generation, let image, let texture = GlassRenderer.shared?.texture(image) else { return }
            backdrop = (texture, rect)
            if link?.isPaused == true, panel != nil { render() }
        }
    }

    private static func capture(display frame: CGRect, rect: CGRect, scale: CGFloat) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { abs(CGFloat($0.frame.width) - frame.width) < 1 && abs($0.frame.minX - frame.minX) < 1 })
                ?? content.displays.first else { return nil }
        // Leave out only our floating windows, which are the stage and the HUD panels above it. The Settings window is part
        // of the screen the glass should bend.
        let floating = content.windows.filter {
            $0.owningApplication?.processID == getpid() && $0.windowLayer >= Int(CGWindowLevelForKey(.statusWindow))
        }
        let filter = SCContentFilter(display: display, excludingWindows: floating)
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.displayP3
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

private final class StageView: NSView {
    weak var stage: Stage?

    init(stage: Stage) {
        self.stage = stage
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated { stage?.click(at: CGPoint(x: p.x, y: bounds.height - p.y)) }
    }
}
