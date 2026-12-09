import AppKit
import Metal
import SwiftUI

/// A miniature of the main screen that loops a real nudge, reminder or alert, drawn by the real glass renderer, at its spot.
struct StagePreview: NSViewRepresentable {
    enum Item: Equatable {
        case nudge(HUD.Nudge, ScreenSpot)
        case reminder(CustomReminder)
        /// The heads-up pill pinned at `position` (0 left, 1 centre, 2 right), counting down from `lead` seconds and staying
        /// `visible` seconds. A lead of 0 means the heads-up is off, so nothing plays.
        case headsUp(position: Int, lead: Int, visible: Int)
        /// The pill that follows the pointer for the last five seconds before a break. Nothing plays when it is off.
        case countdown(enabled: Bool)

        var spot: ScreenSpot {
            switch self {
            case .nudge(_, let spot): spot
            case .reminder(let r): r.spot
            case .headsUp, .countdown: .top
            }
        }

        var plays: Bool {
            switch self {
            case .headsUp(_, let lead, _): lead > 0
            case .countdown(let enabled): enabled
            default: true
            }
        }

        /// Seconds into a play at which an offscreen capture is taken: settled, and for the alerts caught mid-demo.
        var settleTime: Double {
            switch self {
            case .headsUp: 3.4
            case .countdown: 2.6
            default: 1.8
            }
        }
    }

    let item: Item
    /// The real pointer over the miniature, in its own points from the top left. Alerts react to it like they do on screen.
    var pointer: CGPoint?

    func makeNSView(context: Context) -> StagePreviewView { StagePreviewView(item: item) }
    func updateNSView(_ view: StagePreviewView, context: Context) {
        view.item = item
        view.pointer = pointer
    }
}

/// Plays a `NudgeActor`, `ReminderActor`, `HeadsUpActor` or cursor countdown on a stage that stands for the main screen
/// shrunk to `width` points, so the glass keeps its tuned bevels and ink and only the render scale changes. Passes the
/// miniature desktop texture to `GlassRenderer` so live and offscreen previews refract the wallpaper with real Metal
/// dispersion.
///
/// The alerts are demonstrated by a scripted pointer that visits them, since hovering is what shows the heads-up's snooze
/// buttons; the real pointer over the miniature takes over from it. The display link runs only while an actor is alive and
/// the preview is on screen, and drops to `Stage.restingRate` while nothing moves.
///
/// When `Snapshots` is capturing, nothing runs live: the play is stepped to its settled moment and drawn once through
/// `GlassRenderer.renderOffscreen` into a plain layer, which a view capture can see where it can't see a `CAMetalLayer`.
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
    /// The real pointer over the miniature, from the top left in the view's points.
    var pointer: CGPoint? {
        didSet { if pointer != oldValue { link?.preferredFrameRateRange = .default } }
    }
    private let metal = CAMetalLayer()
    /// Holds the settled frame of an offscreen capture.
    private let still = CALayer()
    /// The scripted pointer, drawn over the glass.
    private let cursor = CALayer()
    private var backdropTexture: MTLTexture?
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    /// How long the actor has offered something to click.
    private var clickable = 0.0
    private var actor: StageActor?
    /// Seconds into the current play.
    private var time = 0.0
    /// Where the scripted pointer is `t` seconds into a play, in stage points.
    private var script: ((Double) -> CGPoint)?
    private var scriptedAt: CGPoint?
    private var cursorMoving = false
    private var nextPlay: Timer?
    private var observers: [NSObjectProtocol] = []
    private var captured: (StagePreview.Item, CGSize, Bool)?

    init(item: StagePreview.Item) {
        self.item = item
        super.init(frame: .zero)
        let root = CALayer()
        root.cornerRadius = 8
        root.masksToBounds = true
        root.contentsGravity = .resize
        GlassRenderer.shared?.configure(metal)
        root.addSublayer(metal)
        still.contentsGravity = .resize
        root.addSublayer(still)
        let arrow = NSCursor.arrow.image
        cursor.contents = arrow.cgImage(forProposedRect: nil, context: nil, hints: nil)
        cursor.contentsGravity = .resizeAspect
        cursor.bounds = CGRect(x: 0, y: 0, width: 12, height: 12 * arrow.size.height / max(arrow.size.width, 1))
        cursor.isHidden = true
        root.addSublayer(cursor)
        layer = root
        wantsLayer = true
        refreshBackdrop()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks go to the SwiftUI view around it, which plays the item on screen.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func refreshBackdrop() {
        let image = Self.makeBackdrop()
        layer?.contents = image
        backdropTexture = image.flatMap { GlassRenderer.shared?.texture($0) }
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        still.frame = bounds
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
        if Snapshots.active { return capture() }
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
        if Snapshots.active { captured = nil; needsLayout = true } else { replay() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        link?.invalidate()
        link = nil
        guard let window else { stop(); return }
        if Snapshots.active { return }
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
        guard shown, let link, begin() else { return }
        link.preferredFrameRateRange = .default
        link.isPaused = false
    }

    /// Makes the item's actor and the pointer's script, at the start of a play. False when the item is off.
    private func begin() -> Bool {
        time = 0
        clickable = 0
        lastTime = nil
        script = nil
        scriptedAt = nil
        guard item.plays else { return false }
        switch item {
        case .nudge(let kind, _):
            actor = NudgeActor(kind, home: place(.orb))
        case .reminder(let r):
            let top = Stage.shared.usable.minY * Self.width / Stage.shared.screenFrame.width + 8
            actor = ReminderActor(r, place: place, orbTop: top, restore: { _ in })
        case .headsUp(let position, let lead, let visible):
            beginHeadsUp(position: position, lead: lead, visible: visible)
        case .countdown:
            let size = Self.stage
            // From the left of the miniature across to its middle, drifting up and down, so the pill is seen to follow.
            script = { t in
                CGPoint(x: size.width * (0.10 + 0.40 * Self.ease(t / 5)), y: size.height * (0.55 + 0.14 * sin(t * 1.4)))
            }
            actor = script.flatMap { FollowerPreviewActor(pointer: $0(0)) }
        }
        return actor != nil
    }

    /// The pill arrives at its edge, then the pointer comes up to it so the snooze buttons bud out, rests there, and goes.
    private func beginHeadsUp(position: Int, lead: Int, visible: Int) {
        let w = Self.width, bar = Stage.shared.usable.minY * w / Stage.shared.screenFrame.width
        var home = CGPoint.zero
        actor = HeadsUpActor(
            text: { [weak self] in clock(lead - Int(self?.time ?? 0)) },
            buttons: [("+1", {}), ("+5", {}), ("+15", {})],
            lifetime: Double(max(visible, 3))
        ) { pill, h in
            let x: CGFloat = switch position {
            case 0: 24 + pill / 2
            case 2: w - 24 - pill / 2
            default: w / 2
            }
            home = CGPoint(x: x, y: bar + 12 + h / 2)
            return (home, position == 2 ? -1 : 1)
        }
        let away = CGPoint(x: min(max(home.x + 60, 70), w - 70), y: home.y + 150)
        // Rests on the pill's lower edge, so its countdown stays readable.
        let over = CGPoint(x: home.x + 22, y: home.y + 16)
        script = { t in
            let k = Self.ease((t - 1.7) / 0.8) - Self.ease((t - 4.6) / 0.8)
            return CGPoint(x: away.x + (over.x - away.x) * k, y: away.y + (over.y - away.y) * k)
        }
    }

    /// Smoothstep from 0 to 1 as `u` runs from 0 to 1.
    private static func ease(_ u: Double) -> Double {
        let u = min(max(u, 0), 1)
        return u * u * (3 - 2 * u)
    }

    private func stop() {
        nextPlay?.invalidate()
        nextPlay = nil
        actor = nil
        script = nil
        clickable = 0
        link?.isPaused = true
        lastTime = nil
        showCursor(at: nil)
        render()
    }

    /// Moves the play on by `elapsed` seconds, pointer included. Returns whether the actor moved and needs a redraw.
    private func advance(_ elapsed: Double) -> Bool {
        guard let actor else { return false }
        time += elapsed
        var moving = Stage.advance([actor], by: elapsed)
        let hover = hoverPoint, scripted = script?(time)
        if let point = hover ?? scripted, actor.pointer(at: point) { moving = true }
        cursorMoving = hover == nil && scripted != nil && scripted != scriptedAt
        scriptedAt = scripted
        showCursor(at: hover == nil ? scripted : nil)
        // Only a reminder offers something the miniature has to click for the loop to move on.
        if case .reminder = item, let target = actor.targets.first {
            clickable += elapsed
            if clickable >= Self.press { clickable = 0; target.1(); moving = true }
        } else {
            clickable = 0
        }
        return moving
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard shown, actor != nil else { stop(); return }
        let now = link.timestamp
        let elapsed = min(lastTime.map { now - $0 } ?? 1.0 / 120, 0.5)
        lastTime = now
        let moving = advance(elapsed)
        // A resting pill waits on its clock, so it needs few frames and no redraws. A moving pointer needs them all.
        link.preferredFrameRateRange = moving || cursorMoving ? .default : Stage.restingRate
        guard actor?.finished == true else {
            if moving { render() }
            return
        }
        stop()
        nextPlay = Timer.scheduledTimer(withTimeInterval: Self.rest, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.replay() }
        }
    }

    // MARK: Pointer

    /// The real pointer in stage points.
    private var hoverPoint: CGPoint? {
        guard let p = pointer, bounds.width > 0, bounds.height > 0 else { return nil }
        let size = Self.stage
        return CGPoint(x: p.x / bounds.width * size.width, y: p.y / bounds.height * size.height)
    }

    private func showCursor(at point: CGPoint?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let point, bounds.width > 0 {
            let f = bounds.width / Self.width, size = cursor.bounds.size
            cursor.frame = CGRect(x: point.x * f, y: bounds.height - point.y * f - size.height, width: size.width, height: size.height)
            cursor.isHidden = false
        } else {
            cursor.isHidden = true
        }
        CATransaction.commit()
    }

    // MARK: Offscreen capture

    /// Steps the play to its settled moment and draws it once, offscreen, so a view capture sees real refracting glass.
    private func capture() {
        let key = (item, bounds.size, Stage.light)
        guard bounds.width > 0, captured?.0 != key.0 || captured?.1 != key.1 || captured?.2 != key.2 else { return }
        captured = key
        stop()
        still.contents = nil
        guard let renderer = GlassRenderer.shared, begin() else { return }
        var t = 0.0
        while t < item.settleTime {
            _ = advance(1.0 / 60)
            t += 1.0 / 60
        }
        let scale = bounds.width * 2 / Self.width
        still.contents = renderer.renderOffscreen(scene(scale: scale), size: Self.stage, scale: scale, backdrop: backdropTexture)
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

    private func scene(scale: CGFloat) -> GlassScene {
        var scene = GlassScene()
        scene.light = Stage.light
        actor?.paint(into: &scene)
        // Labels are rendered at the stage's scale and drawn smaller here. The shader samples an explicit mip level,
        // so step down to the one that matches instead of aliasing.
        let minified = log2(Stage.shared.scale / scale)
        scene.labels = scene.labels.map { var l = $0; l.blur += minified; return l }
        return scene
    }

    private func render() {
        guard let renderer = GlassRenderer.shared, bounds.width > 0, metal.drawableSize.width > 0 else { return }
        let scale = metal.drawableSize.width / Self.width
        renderer.draw(scene(scale: scale), in: metal, scale: scale, backdrop: backdropTexture)
    }

    /// The bundled wallpaper with the main screen's menu bar and Dock sketched on, dimmed in dark mode so the dark glass
    /// sits on a dusk version of it.
    private static func makeBackdrop() -> CGImage? {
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
        return ctx.makeImage()
    }
}

/// The cursor countdown on the miniature's glass: the capsule and label `FollowerPill` shows on screen, chasing the
/// pointer it is handed, counting 05 to 01 on its own clock and leaving after the last second.
@MainActor
final class FollowerPreviewActor: StageActor {
    /// From the pointer's tip to the capsule's top left, in stage points. Larger than on screen, where the pointer is
    /// drawn at true size, because the miniature's pointer is drawn bigger than that to read.
    private static let offset = CGSize(width: 14, height: 24)
    private static let seconds = 5

    private let group: Int
    private let full: CGSize
    private var label: (MTLTexture, CGSize)
    private var shown = FollowerPreviewActor.seconds
    private var body: Droplet
    private var reveal = Spring(0)
    private var clock = Timeline()
    private var age = 0.0
    private var leaving = false
    private var chase: CGPoint
    private var lastPointer: CGPoint?

    init?(pointer: CGPoint) {
        guard let label = Self.label(Self.seconds) else { return nil }
        self.label = label
        // The label carries 13 points of glow padding on each side; the capsule hugs what it holds.
        full = CGSize(width: label.1.width - 26 + 20, height: label.1.height - 26 + 14)
        nextGlassGroup += 1
        group = nextGlassGroup
        chase = pointer
        body = Droplet(at: Self.center(pointer, full), size: full, rise: 0.5)
        clock.after(0.03) { [self] in reveal.to(1, 0.26, 1) }
    }

    private static func center(_ pointer: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: pointer.x + offset.width + size.width / 2, y: pointer.y + offset.height + size.height / 2)
    }

    private static func label(_ seconds: Int) -> (MTLTexture, CGSize)? {
        render(glowing(HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6).fill(.brand).frame(width: 22, height: 22)
                .overlay(Image(nsImage: MenuBarIcon.image(text: nil)).foregroundStyle(.white))
            Text(FollowerPill.text(seconds)).monospacedDigit()
        }, size: 13))
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        clock.cancel()
        reveal.to(0, 0.2, 1)
        clock.after(0.04) { [self] in body.shrink() }
        clock.after(0.26) { [self] in body.vanish() }
    }

    var finished: Bool { leaving && body.gone && clock.idle }
    var busy: Bool { true }
    var targets: [(CGRect, () -> Void)] { [] }

    func pointer(at point: CGPoint) -> Bool {
        guard !leaving, point != lastPointer else { return false }
        lastPointer = point
        chase = point
        return true
    }

    func step(_ dt: Double) -> Bool {
        for run in clock.advance(dt) { run() }
        age += dt
        var relabelled = false
        if !leaving {
            let c = Self.center(chase, full)
            body.x.to(c.x, 0.12, 1)
            body.y.to(c.y, 0.12, 1)
            let left = max(Self.seconds - Int(age), 1)
            if left != shown, let l = Self.label(left) {
                shown = left
                label = l
                relabelled = true
            }
            if age >= Double(Self.seconds) { leave() }
        }
        var moved = body.step(dt)
        moved = reveal.step(dt) || moved
        return moved || relabelled
    }

    func paint(into scene: inout GlassScene) {
        let size = body.size
        guard size.width > 0.5 else { return }
        scene.bodies.append(GlassBody(center: body.center, size: size, group: group))
        scene.labels.append(GlassLabel(texture: label.0, center: body.center, size: label.1, opacity: min(1, reveal.value * 1.6),
                                       blur: (1 - reveal.value) * 3))
    }
}
