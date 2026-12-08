import AppKit
import SwiftUI

/// A miniature of the main screen that loops a real nudge or reminder, drawn by the real glass renderer, at its spot.
struct StagePreview: NSViewRepresentable {
    enum Item: Equatable {
        case nudge(HUD.Nudge, ScreenSpot)
        case reminder(CustomReminder)

        var spot: ScreenSpot {
            switch self {
            case .nudge(_, let spot): spot
            case .reminder(let r): r.spot
            }
        }
    }

    let item: Item

    func makeNSView(context: Context) -> StagePreviewView { StagePreviewView(item: item) }
    func updateNSView(_ view: StagePreviewView, context: Context) { view.item = item }
}

/// Plays a `NudgeActor` or `ReminderActor` on a stage that stands for the main screen shrunk to `width` points, so the
/// glass keeps its tuned bevels and ink and only the render scale changes. Spots come from `ScreenSpot.home` on the real
/// screen, scaled down, so the miniature places the body where the real one goes. The display link runs only while an
/// actor is alive and the preview is on screen.
@MainActor
final class StagePreviewView: NSView {
    /// The miniature screen's width in stage points. The orb takes about a seventh of it, large enough to read.
    static let width = 560.0
    /// Pause between plays, so each loop reads as a fresh arrival.
    private static let rest = 1.2

    static var aspect: CGFloat { Stage.shared.screenFrame.width / Stage.shared.screenFrame.height }

    /// How long something stays clickable, such as a sticky reminder's check, before the preview clicks it, so the loop
    /// moves on. It counts from when the actor offers the target, so it follows the actor's own timing.
    private static let press = 2.6

    var item: StagePreview.Item {
        didSet { if item != oldValue { replay() } }
    }
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    /// How long the actor has offered something to click.
    private var clickable = 0.0
    private var actor: StageActor?
    private var nextPlay: Timer?
    private var backdrop: (image: CGImage, texture: MTLTexture)?
    private var observers: [NSObjectProtocol] = []

    init(item: StagePreview.Item) {
        self.item = item
        super.init(frame: .zero)
        let root = CALayer()
        root.cornerRadius = 8
        root.masksToBounds = true
        root.contentsGravity = .resize
        GlassRenderer.shared?.configure(metal)
        root.addSublayer(metal)
        layer = root
        wantsLayer = true
        refreshBackdrop()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks go to the SwiftUI view around it, which plays the item on screen.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func refreshBackdrop() {
        backdrop = Self.makeBackdrop()
        layer?.contents = backdrop?.image
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
        render()
        // A pane switch adds the view to a visible window before it has a size, so the first play starts here.
        visibilityChanged()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBackdrop()
        replay()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        link?.invalidate()
        link = nil
        guard let window else { stop(); return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.isPaused = true
        l.add(to: .main, forMode: .common)
        link = l
        // Resumes when the window comes back into view or the pane scrolls the preview back on screen.
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.visibilityChanged() } }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: changed))
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: changed))
        }
        replay()
    }

    private var shown: Bool {
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return false }
        return !visibleRect.isEmpty
    }

    private func visibilityChanged() {
        if !shown { stop() } else if actor == nil, nextPlay == nil { replay() }
    }

    /// Starts the item over from its arrival, if anyone can see it.
    private func replay() {
        stop()
        guard shown, let link else { return }
        switch item {
        case .nudge(let kind, _):
            actor = NudgeActor(kind, home: place(.orb))
        case .reminder(let r):
            let top = Stage.shared.usable.minY * Self.width / Stage.shared.screenFrame.width + 8
            actor = ReminderActor(r, place: place, orbTop: top, restore: { _ in })
        }
        lastTime = nil
        link.isPaused = false
    }

    private func stop() {
        nextPlay?.invalidate()
        nextPlay = nil
        actor = nil
        clickable = 0
        link?.isPaused = true
        lastTime = nil
        render()
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard shown, let actor else { stop(); return }
        let now = link.timestamp
        let dt = min(lastTime.map { now - $0 } ?? 1.0 / 120, 1.0 / 30)
        lastTime = now
        _ = actor.step(dt)
        if let target = actor.targets.first {
            clickable += dt
            if clickable >= Self.press { clickable = 0; target.1() }
        } else {
            clickable = 0
        }
        guard actor.finished else { render(); return }
        stop()
        nextPlay = Timer.scheduledTimer(withTimeInterval: Self.rest, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.replay() }
        }
    }

    // MARK: Miniature screen

    private static var stage: CGSize {
        let s = Stage.shared.screenFrame.size
        return CGSize(width: width, height: width * s.height / s.width)
    }

    /// The real spot scaled down, then nudged inward just enough that the resting body is never cut by the frame. The body
    /// keeps its true size, so it is larger than the miniature's scale and needs the room.
    private func place(_ reach: ScreenSpot.Reach) -> CGPoint {
        let s = Stage.shared, f = Self.width / s.screenFrame.width
        let p = item.spot.home(stage: s.screenFrame.size, usable: s.usable, reach: reach)
        let size = Self.stage, x = reach.body.width / 2 + 8, y = reach.body.height / 2 + 8
        return CGPoint(x: min(max(p.x * f, x), size.width - x), y: min(max(p.y * f, y), size.height - y))
    }

    private func render() {
        guard let renderer = GlassRenderer.shared, bounds.width > 0, metal.drawableSize.width > 0 else { return }
        var scene = GlassScene()
        scene.light = Stage.light
        actor?.paint(into: &scene)
        let scale = metal.drawableSize.width / Self.width
        // Labels are rendered at the stage's scale and drawn smaller here. The shader samples an explicit mip level,
        // so step down to the one that matches instead of aliasing.
        let minified = log2(Stage.shared.scale / scale)
        scene.labels = scene.labels.map { var l = $0; l.blur += minified; return l }
        let back = backdrop.map { ($0.texture, CGRect(origin: .zero, size: Self.stage)) }
        renderer.draw(scene, in: metal, backdrop: back, scale: scale)
    }

    /// The bundled wallpaper with the main screen's menu bar and Dock sketched on, dimmed in dark mode so the dark glass
    /// sits on a dusk version of it. The layer shows it and the glass refracts the same pixels, so the two always line up.
    private static func makeBackdrop() -> (image: CGImage, texture: MTLTexture)? {
        guard let url = Bundle.main.url(forResource: "wall-blue", withExtension: "jpg"),
              let wall = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let px = 2.0, size = stage, w = Int(size.width * px), h = Int(size.height * px)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        let fill = max(full.width / CGFloat(wall.width), full.height / CGFloat(wall.height))
        let drawn = CGSize(width: CGFloat(wall.width) * fill, height: CGFloat(wall.height) * fill)
        ctx.interpolationQuality = .high
        ctx.draw(wall, in: CGRect(x: (full.width - drawn.width) / 2, y: (full.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
        let light = Stage.light
        if !light {
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
            ctx.fill(full)
        }
        // CoreGraphics counts up from the bottom; the stage counts down from the top.
        let s = Stage.shared, f = Self.width / s.screenFrame.width * px, usable = s.usable
        let bar = usable.minY * f, dock = (s.screenFrame.height - usable.maxY) * f
        ctx.setFillColor(CGColor(gray: light ? 1 : 0, alpha: light ? 0.45 : 0.35))
        ctx.fill(CGRect(x: 0, y: full.height - bar, width: full.width, height: bar))
        if dock > 1 {
            ctx.setFillColor(CGColor(gray: 1, alpha: light ? 0.4 : 0.18))
            let shelf = CGRect(x: full.width * 0.3, y: dock * 0.12, width: full.width * 0.4, height: dock * 0.76)
            ctx.addPath(CGPath(roundedRect: shelf, cornerWidth: shelf.height * 0.3, cornerHeight: shelf.height * 0.3, transform: nil))
            ctx.fillPath()
        }
        guard let image = ctx.makeImage(), let texture = GlassRenderer.shared?.texture(image) else { return nil }
        return (image, texture)
    }
}
