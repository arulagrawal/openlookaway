import AppKit
import QuartzCore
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

/// One full-screen, click-through panel that hosts every reminder and nudge. On macOS 26+, glass bodies and ripples
/// render through WindowServer's CoreAnimation SDF and displacement layers (`SDFGlassCanvas`) with zero Screen Recording
/// permission, while Metal draws SDF-clipped labels above them (and falls back to solid Metal glass on macOS 14-15).
@MainActor
final class Stage: NSObject {
    static let shared = Stage()

    private var panel: AlwaysActivePanel?
    /// Made on open and dropped on close: its drawables are screen-sized, about 90 MB on a Retina display.
    private var layer: CAMetalLayer?
    private var sdfCanvas: SDFGlassCanvas?
    private var link: CADisplayLink?
    private var monitors: [Any] = []
    private var lastTime: CFTimeInterval?
    private var clickThrough = true
    private(set) var actors: [StageActor] = []

    var screenFrame: CGRect { panel?.frame ?? (NSScreen.main ?? NSScreen.screens[0]).frame }
    var scale: CGFloat { panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    /// Height of the menu bar strip, for placing orbs just below it.
    var menuBarHeight: CGFloat {
        let s = NSScreen.main ?? NSScreen.screens[0]
        return s.frame.maxY - s.visibleFrame.maxY
    }

    /// The stage clear of the menu bar and Dock, in stage points.
    var usable: CGRect {
        let v = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return CGRect(x: v.minX - screenFrame.minX, y: screenFrame.maxY - v.maxY, width: v.width, height: v.height)
    }

    func add(_ actor: StageActor) {
        guard let renderer = GlassRenderer.shared else { return }
        if panel == nil { open(renderer) }
        actors.append(actor)
        // The newcomer's clock starts now, not at the last resting frame.
        lastTime = nil
        wake()
    }

    private func open(_ renderer: GlassRenderer) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let p = AlwaysActivePanel(contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = true
        p.acceptsMouseMovedEvents = true
        p.appearance = NSAppearance(named: Self.light ? .aqua : .darkAqua)
        let view = StageView(stage: self)
        let stageBounds = CGRect(origin: .zero, size: screen.frame.size)
        let rootLayer = CALayer()
        rootLayer.frame = stageBounds
        rootLayer.contentsScale = screen.backingScaleFactor
        view.wantsLayer = true
        view.layer = rootLayer

        if let sdf = SDFGlassCanvas(scale: screen.backingScaleFactor, rippleHost: rootLayer) {
            sdf.layer.frame = stageBounds
            rootLayer.addSublayer(sdf.layer)
            sdfCanvas = sdf
        }

        let layer = CAMetalLayer()
        self.layer = layer
        renderer.configure(layer)
        layer.frame = stageBounds
        layer.contentsScale = screen.backingScaleFactor
        layer.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                                    height: screen.frame.height * screen.backingScaleFactor)
        rootLayer.addSublayer(layer)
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
    }

    private func close() {
        link?.invalidate()
        link = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        sdfCanvas?.reset()
        sdfCanvas = nil
        layer?.removeFromSuperlayer()
        layer = nil
        panel?.orderOut(nil)
        panel = nil
        lastTime = nil
        clickThrough = true
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let elapsed = lastTime.map { now - $0 } ?? 1.0 / 120
        lastTime = now
        let moving = Self.advance(actors, by: elapsed)
        actors.removeAll { $0.finished }
        if moving || actors.isEmpty { render() }
        updateHitTesting()
        if actors.isEmpty { close(); return }
        if !moving, !actors.contains(where: \.busy) {
            link.isPaused = true
            lastTime = nil
        }
        link.preferredFrameRateRange = moving ? .default : Self.restingRate
    }

    /// While actors only wait on their clocks, such as a heads-up counting down, frames come this often.
    static let restingRate = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)

    /// Steps the actors through `elapsed` seconds of real time in slices short enough for their springs, so a resting
    /// frame rate slows nothing down. Returns whether anything moved.
    static func advance(_ actors: [StageActor], by elapsed: Double) -> Bool {
        var left = min(elapsed, 0.5), moving = false
        repeat {
            let dt = min(left, 1.0 / 30)
            left -= dt
            for a in actors { moving = a.step(dt) || moving }
        } while left > 1e-6
        return moving
    }

    private func render() {
        guard let renderer = GlassRenderer.shared, let layer else { return }
        var scene = GlassScene()
        scene.light = Self.light
        for a in actors { a.paint(into: &scene) }
        let desiredAppearance: NSAppearance.Name = scene.light ? .aqua : .darkAqua
        if panel?.appearance?.name != desiredAppearance {
            panel?.appearance = NSAppearance(named: desiredAppearance)
        }
        sdfCanvas?.update(scene: scene, stageSize: screenFrame.size)
        let drawBodies = sdfCanvas == nil
        let drawRipples = !(sdfCanvas?.handlesRipples ?? false)
        renderer.draw(scene, in: layer, scale: scale, drawBodies: drawBodies, drawRipples: drawRipples)
    }

    /// Takes clicks only over an actor's targets, so the rest of the screen stays usable.
    private func updateHitTesting() {
        guard let panel else { return }
        let point = stagePoint(NSEvent.mouseLocation)
        var changed = false
        for a in actors { changed = a.pointer(at: point) || changed }
        if changed { wake() }
        // Setting it every frame costs a WindowServer round trip, so only on a change.
        let through = !actors.contains { $0.targets.contains { $0.0.contains(point) } }
        if through != clickThrough {
            clickThrough = through
            panel.ignoresMouseEvents = through
        }
    }

    fileprivate func click(at point: CGPoint) {
        for a in actors.reversed() {
            if let t = a.targets.first(where: { $0.0.contains(point) }) {
                t.1()
                wake()
                return
            }
        }
    }

    /// Restarts the clock after an actor changes its targets.
    func wake() {
        if link?.isPaused ?? true { lastTime = nil }
        link?.preferredFrameRateRange = .default
        link?.isPaused = false
    }

    func stagePoint(_ screenPoint: NSPoint) -> CGPoint {
        CGPoint(x: screenPoint.x - screenFrame.minX, y: screenFrame.maxY - screenPoint.y)
    }

    func screenPoint(_ stagePoint: CGPoint) -> NSPoint {
        NSPoint(x: stagePoint.x + screenFrame.minX, y: screenFrame.maxY - stagePoint.y)
    }

    /// Glass and labels follow the app's appearance, which tracks the system unless `-appearance` overrides it.
    static var light: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua }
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
