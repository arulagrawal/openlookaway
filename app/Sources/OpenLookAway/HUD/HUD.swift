import AppKit
import SwiftUI

/// Shows the heads-up pill and the cursor countdown. Nudges and reminders play on the `Stage` too.
@MainActor
enum HUD {
    enum Nudge {
        case posture, blink

        /// Where this nudge appears, as chosen in Settings.
        var spot: ScreenSpot { ScreenSpot(rawValue: UserDefaults.standard.integer(forKey: spotKey)) ?? .center }
        var spotKey: String { self == .posture ? Key.postureSpot : Key.blinkSpot }
    }

    /// Weak, because the stage owns it until it has left, so this clears itself.
    private static weak var card: HeadsUpActor?
    private static var follower: BackingActor?
    /// The countdown Settings is previewing, if that is the one up.
    private static weak var previewFollower: BackingActor?

    // MARK: Heads-up

    /// The countdown to the next break in a glass pill at the top. Snooze buttons bud off its side while it's hovered.
    static func headsUp(_ s: Scheduler) {
        let visible = Double(UserDefaults.standard.integer(forKey: Key.headsUpVisible))
        let snoozes = s.snoozesLeft > 0 ? [1, 5, 15].map { m in ("+\(m)", { s.snooze(minutes: m) }) } : []
        show(HeadsUpActor(text: { clock(s.remaining) }, buttons: snoozes, lifetime: max(visible, 3)))
        let d = UserDefaults.standard
        if let name = d.string(forKey: Key.headsUpSound), !name.isEmpty { s.playSound(name, level: d.double(forKey: Key.headsUpLevel)) }
    }

    /// Short message in the heads-up spot (used for the first-launch hello).
    static func toast(_ text: String) {
        show(HeadsUpActor(icon: AnyView(Mascot().frame(width: 20)), text: { text }, lifetime: 6))
    }

    private static func show(_ actor: HeadsUpActor?) {
        card?.leave()
        guard let actor else { return }
        card = actor
        Stage.shared.add(actor)
    }

    // MARK: Floating countdown

    /// `preview` makes the pill count 05 to 01 from that moment instead of following the scheduler.
    static func floatingCountdown(_ s: Scheduler, preview: Date? = nil) {
        guard follower == nil else { return }
        card?.leave()
        card = nil
        let p = makePanel(FollowerPill(s: s, preview: preview))
        let stage = Stage.shared
        // Below and to the right of the pointer, measured to the pill's centre.
        let offset = CGSize(width: 18 + p.frame.width / 2 - FollowerPill.margin, height: 14 + p.frame.height / 2 - FollowerPill.margin)
        follower = BackingActor(panel: p, margin: FollowerPill.margin, corner: nil) {
            let m = stage.stagePoint(NSEvent.mouseLocation)
            return CGPoint(x: m.x + offset.width, y: m.y + offset.height)
        }
    }

    /// Settings' preview of the cursor countdown: the real pill follows the pointer for its five seconds, then leaves on
    /// its own. Previewing again while it is up puts it away. It never replaces a countdown that is really running.
    static func previewCountdown(_ s: Scheduler) {
        if let mine = previewFollower, follower === mine { return hideFollower() }
        guard follower == nil else { return }
        floatingCountdown(s, preview: .now)
        guard let mine = follower else { return }
        previewFollower = mine
        Task {
            try? await Task.sleep(for: .seconds(5.4))
            if follower === mine { hideFollower() }
        }
    }

    private static func hideFollower() {
        follower?.leave()
        follower = nil
    }

    // MARK: Nudges and reminders

    /// Returns false when the heads-up or countdown is showing and the nudge was held back.
    @discardableResult
    static func nudge(_ kind: Nudge) -> Bool {
        guard card == nil, follower == nil else { return false }
        return Stage.shared.nudge(kind)
    }

    /// Shows a custom reminder. Returns false when it has to wait: the heads-up or countdown is up,
    /// or another sticky reminder is still waiting to be dismissed.
    @discardableResult
    static func remind(_ r: CustomReminder) -> Bool {
        guard card == nil, follower == nil, Stage.shared.remind(r) else { return false }
        if let name = r.sound { Scheduler.shared.playSound(name, level: r.soundLevel) }
        return true
    }

    static func hideAlerts() {
        card?.leave()
        hideFollower()
    }

    // MARK: Plumbing

    private static func makePanel<V: View>(_ view: V) -> NSPanel {
        // The content matches the glass under it, which follows the app's appearance.
        let host = NSHostingView(rootView: view.environment(\.colorScheme, Stage.light ? .light : .dark))
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        // One level above the stage, so its glass can never cover their content.
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.contentView = host
        return p
    }
}

/// The glass behind one of HUD's SwiftUI panels. It arrives and leaves like a reminder and carries the panel with it,
/// so the buttons and text always sit on their glass.
@MainActor
final class BackingActor: StageActor {
    private let panel: NSPanel
    private let margin: CGFloat
    private let corner: CGFloat?
    private let follow: (() -> CGPoint)?
    private let group: Int
    private var body: Droplet
    private var clock = Timeline()
    private var leaving = false
    private var lastPointer: CGPoint?

    /// `follow` gives the centre to chase every frame, in stage points; without it the body stays where the panel is.
    init(panel: NSPanel, margin: CGFloat, corner: CGFloat?, follow: (() -> CGPoint)? = nil) {
        self.panel = panel
        self.margin = margin
        self.corner = corner
        self.follow = follow
        nextGlassGroup += 1
        group = nextGlassGroup
        let stage = Stage.shared
        let center = follow?() ?? stage.stagePoint(NSPoint(x: panel.frame.midX, y: panel.frame.midY))
        body = Droplet(at: center, size: CGSize(width: panel.frame.width - 2 * margin, height: panel.frame.height - 2 * margin), rise: 0.5)
        stage.add(self)
        place()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        clock.after(0.1) { [panel] in NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 1 } }
    }

    func leave() {
        guard !leaving else { return }
        leaving = true
        clock.cancel()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 0 }
        clock.after(0.04) { [self] in body.shrink() }
        clock.after(0.26) { [self] in body.vanish() }
        Stage.shared.wake()
    }

    var finished: Bool { leaving && body.gone && clock.idle }

    var targets: [(CGRect, () -> Void)] { [] }
    /// A follower keeps the clock running to track the pointer.
    var busy: Bool { !clock.idle || (follow != nil && !leaving) }

    /// A pointer move brings a follower back to full frame rate before it falls behind.
    func pointer(at point: CGPoint) -> Bool {
        guard follow != nil, !leaving, point != lastPointer else { return false }
        lastPointer = point
        return true
    }

    func step(_ dt: Double) -> Bool {
        for run in clock.advance(dt) { run() }
        if let follow, !leaving {
            let c = follow()
            body.x.to(c.x, 0.12, 1)
            body.y.to(c.y, 0.12, 1)
        }
        let moved = body.step(dt)
        if moved { place() }
        if finished { panel.orderOut(nil) }
        return moved
    }

    private func place() {
        let c = Stage.shared.screenPoint(body.center)
        panel.setFrameOrigin(NSPoint(x: c.x - panel.frame.width / 2, y: c.y - panel.frame.height / 2))
    }

    func paint(into scene: inout GlassScene) {
        let size = body.size
        guard size.width > 0.5 else { return }
        let r = corner.map { min($0, min(size.width, size.height) / 2) }
        scene.bodies.append(GlassBody(center: body.center, size: size, group: group, cornerRadius: r))
    }
}

struct FollowerPill: View {
    static let margin: CGFloat = 30
    let s: Scheduler
    /// Set by Settings' preview: counts 05 to 01 from this moment instead of showing the scheduler's time.
    var preview: Date?

    var body: some View {
        label.foregroundStyle(.primary).padding(Self.margin)
    }

    private var label: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6).fill(.brand).frame(width: 22, height: 22)
                .overlay(Image(nsImage: MenuBarIcon.image(text: nil)).foregroundStyle(.white))
            countdown
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    @ViewBuilder private var countdown: some View {
        if let start = preview {
            TimelineView(.periodic(from: start, by: 1)) { ctx in
                Text(Self.text(max(5 - Int(ctx.date.timeIntervalSince(start)), 1)))
            }
        } else {
            Text(Self.text(max(s.remaining, 0)))
        }
    }

    static func text(_ seconds: Int) -> String { "Starting break in \(String(format: "%02d", seconds))" }
}

/// The heads-up: a glass pill with the countdown. While the pointer is on it, round +1, +5 and +15 buttons bud off its
/// end one after another, the way a sticky reminder's check button does, and fold back in when the pointer leaves.
/// It stays while hovered and leaves `lifetime` seconds after it appeared otherwise.
/// The first-launch hello uses the same pill with the mascot and no buttons.
@MainActor
final class HeadsUpActor: StageActor {
    private let height: CGFloat = 52
    private let gap: CGFloat = 10
    private let icon: AnyView?
    private let text: () -> String
    private let buttons: [(label: (MTLTexture, CGSize), run: () -> Void)]
    /// Buttons grow away from the screen edge the pill is pinned to.
    private let direction: CGFloat
    private let group: Int
    private var shown = ""
    private var label: (MTLTexture, CGSize)
    private var body: Droplet
    /// Per button: 0 while it hides in the end of whatever it buds from, 1 once it has separated.
    private var buds: [Spring]
    private var marks: [Spring]
    private var reveal = Spring(0)
    private var clock = Timeline()
    private var hovered = false
    private var expired = false
    private var leaving = false

    /// Where the pill rests, from its width and height, and which way its buttons grow, in stage points.
    typealias Placement = (_ pill: CGFloat, _ height: CGFloat) -> (center: CGPoint, direction: CGFloat)

    /// The heads-up spot the Alerts setting picks on the real screen.
    private static func onScreen(_ pill: CGFloat, _ h: CGFloat) -> (center: CGPoint, direction: CGFloat) {
        let stage = Stage.shared
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let position = UserDefaults.standard.integer(forKey: Key.alertPosition)
        let x: CGFloat = switch position {
        case 0: vf.minX - stage.screenFrame.minX + 32 + pill / 2
        case 2: vf.maxX - stage.screenFrame.minX - 32 - pill / 2
        default: stage.screenFrame.width / 2
        }
        return (CGPoint(x: x, y: stage.menuBarHeight + 28 + h / 2), position == 2 ? -1 : 1)
    }

    /// `text` is read every frame and the label re-rendered when it changes, so a countdown stays live.
    init?(icon: AnyView? = nil, text: @escaping () -> String, buttons: [(String, () -> Void)] = [], lifetime: Double,
          placement: Placement? = nil) {
        let h = height
        self.icon = icon
        self.text = text
        shown = text()
        guard let label = Self.label(icon, shown, h) else { return nil }
        let rendered = buttons.compactMap { b in render(glowing(Text(b.0), size: h * 0.3)).map { ($0, b.1) } }
        guard rendered.count == buttons.count else { return nil }
        self.label = label
        self.buttons = rendered
        nextGlassGroup += 1
        group = nextGlassGroup
        buds = buttons.map { _ in Spring(0) }
        marks = buttons.map { _ in Spring(0) }
        let pill = Self.pillWidth(label, h)
        let spot = (placement ?? Self.onScreen)(pill, h)
        direction = spot.direction
        body = Droplet(at: spot.center, size: CGSize(width: pill, height: h), rise: 0.6)
        clock.after(0.03) { [self] in reveal.to(1, 0.26, 1) }
        clock.after(lifetime) { [self] in
            expired = true
            if !hovered { leave() }
        }
    }

    private static func label(_ icon: AnyView?, _ text: String, _ h: CGFloat) -> (MTLTexture, CGSize)? {
        render(glowing(HStack(spacing: h * 0.18) { icon; Text(text).monospacedDigit() }, size: h * 0.34))
    }

    /// The label image carries its glow padding, one font size on each side.
    private static func pillWidth(_ label: (MTLTexture, CGSize), _ h: CGFloat) -> CGFloat {
        label.1.width + h * (0.92 - 2 * 0.34)
    }

    func leave() {
        guard !leaving else { return }
        leaving = true
        clock.cancel()
        fold()
        reveal.to(0, 0.45, 1)
        clock.after(0.12) { [self] in body.shrink() }
        clock.after(0.34) { [self] in body.vanish() }
        Stage.shared.wake()
    }

    /// The outermost button goes first, each one draining back into the one before it, and none overshoots.
    private func fold() {
        let n = buds.count
        for i in buds.indices {
            marks[i].to(0, 0.15, 1)
            clock.after(0.05 * Double(n - 1 - i)) { [self] in if leaving || !hovered { buds[i].to(0, 0.4, 1) } }
        }
    }

    func pointer(at point: CGPoint) -> Bool {
        guard !leaving else { return false }
        let now = area.contains(point)
        guard now != hovered else { return false }
        hovered = now
        if now {
            // Each one follows the one before it out, so the row pours out of the pill.
            for i in buds.indices {
                clock.after(0.06 * Double(i)) { [self] in if hovered { buds[i].to(1, 0.62, 0.74) } }
                clock.after(0.14 + 0.06 * Double(i)) { [self] in if hovered { marks[i].to(1, 0.28, 1) } }
            }
        } else if expired {
            leave()
        } else {
            fold()
        }
        return true
    }

    /// Where the pointer counts as on the heads-up: the pill and whatever buttons are out, with a little slack so
    /// crossing the gaps between them doesn't fold them away.
    private var area: CGRect {
        var r = CGRect(center: body.center, size: body.size)
        for c in buttonCenters { r = r.union(CGRect(center: c, size: CGSize(width: height, height: height))) }
        return r.insetBy(dx: -12, dy: -12)
    }

    var finished: Bool { leaving && body.gone && clock.idle }
    /// Keeps the clock running while up, so the countdown can change.
    var busy: Bool { !leaving || !clock.idle }

    var targets: [(CGRect, () -> Void)] {
        guard !leaving else { return [] }
        let centers = buttonCenters
        return buttons.indices.filter { buds[$0].value > 0.9 }.map { i in
            (CGRect(center: centers[i], size: CGSize(width: height, height: height)), buttons[i].run)
        }
    }

    /// Each button buds out of the one before it, the first out of the pill's end.
    private var buttonCenters: [CGPoint] {
        let size = body.size
        var x = body.x.value + direction * (size.width / 2 - size.height / 2)
        return buds.map { bud in
            x += direction * bud.value * (gap + height)
            return CGPoint(x: x, y: body.y.value)
        }
    }

    func step(_ dt: Double) -> Bool {
        for run in clock.advance(dt) { run() }
        var moved = body.step(dt)
        moved = reveal.step(dt) || moved
        for i in buds.indices {
            moved = buds[i].step(dt) || moved
            moved = marks[i].step(dt) || moved
        }
        let now = text()
        if now != shown, !leaving, let l = Self.label(icon, now, height) {
            shown = now
            label = l
            // Keep the pill as wide as its label, e.g. when the countdown drops below ten minutes.
            body.w.to(Self.pillWidth(l, height), 0.4, 0.8)
            moved = true
        }
        return moved
    }

    func paint(into scene: inout GlassScene) {
        let size = body.size
        guard size.width > 0.5 else { return }
        scene.bodies.append(GlassBody(center: body.center, size: size, group: group))
        scene.labels.append(GlassLabel(texture: label.0, center: body.center, size: label.1, opacity: min(1, reveal.value * 1.6),
                                       blur: (1 - reveal.value) * 3))
        let d = min(size.height, height)
        for (i, c) in buttonCenters.enumerated() where buds[i].value > 0.005 || marks[i].value > 0.005 {
            // Melting adds a little to the outline wherever another body's edge comes near, so a button still its full
            // size, or several stacked, inside the pill's end would bulge the seam. Each one shrinks to nothing as it
            // folds and grows from nothing as it buds, so it stays clear of the end's edge until it has moved out.
            let bud = min(max(buds[i].value, 0), 1)
            let di = d * pow(bud, 0.75)
            scene.bodies.append(GlassBody(center: c, size: CGSize(width: di, height: di), group: group))
            let t = buttons[i].label
            scene.labels.append(GlassLabel(texture: t.0, center: c, size: t.1, opacity: marks[i].value, blur: (1 - marks[i].value) * 3))
        }
    }
}
