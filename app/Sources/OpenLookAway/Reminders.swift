import AppKit
import SwiftUI

/// A glass body that arrives as a droplet floating up into place, can morph to any capsule, and leaves by shrinking
/// back into a droplet that drifts up and vanishes.
struct Droplet {
    var x, y, w, h: Spring
    /// How far below its place a droplet appears, in body heights.
    static let rise = 1.15

    init(at center: CGPoint, size: CGSize, rise: Double = Self.rise) {
        let seed = size.height * 0.45, drop = size.height * rise
        x = Spring(center.x)
        y = Spring(center.y + drop)
        w = Spring(seed)
        h = Spring(seed)
        // Launched at its own decay rate, a critically damped spring eases out exponentially. The droplet floats up
        // fast, then slows for about a second and a half, with no bounce.
        y.to(center.y, 5.2, 1)
        y.velocity = -2 * .pi / 5.2 * drop
        w.to(size.width, 0.42, 0.66)
        h.to(size.height, 0.32, 0.58)
    }

    var center: CGPoint { CGPoint(x: x.value, y: y.value) }
    var size: CGSize { CGSize(width: max(w.value, 0), height: max(h.value, 0)) }
    var gone: Bool { w.target == 0 && w.value < 0.5 }

    mutating func morph(to center: CGPoint, size: CGSize, _ response: Double = 0.6, _ damping: Double = 0.8) {
        x.to(center.x, response, damping)
        y.to(center.y, response, damping)
        w.to(size.width, response * 0.85, damping * 0.9)
        h.to(size.height, response * 0.8, damping * 0.9)
    }

    /// The first half of leaving pulls in to a small droplet that drifts up.
    mutating func shrink() {
        let seed = min(w.value, h.value) * 0.36
        y.to(y.value - h.value * 0.45, 0.5, 0.9)
        w.to(seed, 0.36, 0.85)
        h.to(seed, 0.36, 0.85)
    }

    /// The second half closes the droplet to nothing.
    mutating func vanish() {
        w.to(0, 0.4, 1)
        h.to(0, 0.4, 1)
    }

    mutating func step(_ dt: Double) -> Bool {
        let a = x.step(dt), b = y.step(dt), c = w.step(dt), d = h.step(dt)
        return a || b || c || d
    }
}

/// Styles every label on the glass. It is semibold, inked by `GlassInk` for the glass under it, and padded so the glow
/// isn't cut off.
@MainActor
func glowing<V: View>(_ content: V, size: CGFloat) -> some View {
    content
        .font(.system(size: size, weight: .semibold))
        .modifier(GlassInk(size: size, light: Stage.light))
        .padding(size)
        .fixedSize()
}

@MainActor
func render<V: View>(_ view: V) -> (MTLTexture, CGSize)? {
    GlassRenderer.shared?.texture(view, scale: Stage.shared.scale)
}

@MainActor
var nextGlassGroup = 0

/// A custom reminder is a glass pill with its icon and title. A sticky one buds a check button out of its side,
/// and folds into an orb under the menu bar while another reminder takes the stage.
@MainActor
final class ReminderActor: StageActor {
    enum Phase { case open, orb, gone }

    let reminder: CustomReminder
    private(set) var phase = Phase.open
    private let home, orbCenter: CGPoint
    private let height, pillWidth, orbSize, gap: CGFloat
    private let group: Int
    private let title, glyph, check: (MTLTexture, CGSize)
    private var body: Droplet
    /// 0 while the check button hides in the pill's end, 1 once it has budded off.
    private var bud = Spring(0)
    private var text = Spring(0), icon = Spring(0), mark = Spring(0)
    private var rippleAge: Double? = 0
    private var clock = Timeline()
    private let restore: (ReminderActor) -> Void
    /// Title size as a share of the pill's height.
    private static let font = 0.3

    /// `place` picks the resting centre once the title's width is known. `restore` runs when the orb is clicked, so the
    /// stage can clear the way before it opens again.
    init?(_ r: CustomReminder, place: (ScreenSpot.Reach) -> CGPoint, orbTop: CGFloat, restore: @escaping (ReminderActor) -> Void) {
        let h = r.size.height
        guard let title = render(glowing(HStack(spacing: h * 0.18) { Image(systemName: r.symbol); Text(r.title).lineLimit(1) }, size: h * Self.font)),
              let glyph = render(glowing(Image(systemName: r.symbol), size: h * 0.3)),
              let check = render(glowing(Image(systemName: "checkmark"), size: h * 0.34)) else { return nil }
        reminder = r
        self.restore = restore
        height = h
        orbSize = max(30, h * 0.58)
        gap = h * 0.2
        // The label image carries its glow padding, one font size on each side.
        pillWidth = title.1.width + h * (0.92 - 2 * Self.font)
        // A sticky pill shifts aside as its check buds out, so the pair stays centred on home.
        let home = place(.pill(CGSize(width: pillWidth + (r.sticky ? gap + h : 0), height: h)))
        self.home = home
        orbCenter = CGPoint(x: home.x, y: orbTop + orbSize / 2)
        nextGlassGroup += 1
        group = nextGlassGroup
        self.title = title
        self.glyph = glyph
        self.check = check
        body = Droplet(at: home, size: CGSize(width: pillWidth, height: h))
        clock.after(0.03) { [self] in text.to(1, 0.26, 1) }
        if r.sticky {
            clock.after(1.6) { [self] in budOut() }
        } else {
            clock.after(5) { [self] in dismiss() }
        }
    }

    var finished: Bool { phase == .gone && body.gone && clock.idle }

    var targets: [(CGRect, () -> Void)] {
        switch phase {
        case .open where reminder.sticky && bud.value > 0.9:
            return [(CGRect(center: checkCenter, size: CGSize(width: height, height: height)), { [self] in dismiss() })]
        case .orb:
            return [(CGRect(center: body.center, size: body.size).insetBy(dx: -6, dy: -6), { [self] in restore(self) })]
        default:
            return []
        }
    }

    /// Makes way for another reminder. A sticky one folds to its orb, and any other leaves.
    func makeRoom() {
        if reminder.sticky, phase == .open { fold() } else if phase != .orb { dismiss() }
    }

    func dismiss() {
        guard phase != .gone else { return }
        phase = .gone
        clock.cancel()
        bud.to(0, 0.26, 0.9)
        mark.to(0, 0.2, 1)
        // The title stays, blurring, while the body closes over it.
        text.to(0, 0.45, 1)
        icon.to(0, 0.3, 1)
        clock.after(0.08) { [self] in body.shrink() }
        clock.after(0.3) { [self] in body.vanish() }
    }

    private func fold() {
        phase = .orb
        clock.cancel()
        bud.to(0, 0.28, 0.9)
        mark.to(0, 0.12, 1)
        text.to(0, 0.2, 1)
        clock.after(0.08) { [self] in body.morph(to: orbCenter, size: CGSize(width: orbSize, height: orbSize), 0.62, 0.8) }
        clock.after(0.3) { [self] in icon.to(1, 0.35, 1) }
    }

    func expand() {
        guard phase == .orb else { return }
        phase = .open
        icon.to(0, 0.18, 1)
        body.morph(to: home, size: CGSize(width: pillWidth, height: height), 0.62, 0.74)
        rippleAge = 0
        clock.after(0.15) { [self] in text.to(1, 0.4, 1) }
        clock.after(0.7) { [self] in budOut() }
    }

    private func budOut() {
        bud.to(1, 0.8, 0.78)
        clock.after(0.22) { [self] in mark.to(1, 0.35, 1) }
    }

    private var pillCenter: CGPoint {
        CGPoint(x: body.x.value - bud.value * (gap + height) / 2, y: body.y.value)
    }

    private var checkCenter: CGPoint {
        let p = pillCenter, s = body.size
        return CGPoint(x: p.x + s.width / 2 - s.height / 2 + bud.value * (gap + height), y: p.y)
    }

    func step(_ dt: Double) -> Bool {
        for run in clock.advance(dt) { run() }
        var moved = body.step(dt)
        moved = bud.step(dt) || moved
        moved = text.step(dt) || moved
        moved = icon.step(dt) || moved
        moved = mark.step(dt) || moved
        if let age = rippleAge {
            rippleAge = age + dt > 1.3 ? nil : age + dt
            moved = true
        }
        return moved
    }

    var busy: Bool { !clock.idle }

    func paint(into scene: inout GlassScene) {
        let pill = pillCenter, size = body.size
        guard size.width > 0.5 else { return }
        scene.bodies.append(GlassBody(center: pill, size: size, group: group))
        if reminder.sticky, bud.value > 0.005 || mark.value > 0.005 {
            let d = min(size.height, height)
            scene.bodies.append(GlassBody(center: checkCenter, size: CGSize(width: d, height: d), group: group))
            scene.labels.append(GlassLabel(texture: check.0, center: checkCenter, size: check.1, opacity: mark.value, blur: (1 - mark.value) * 3))
        }
        // Opacity leads the blur, so the title is readable while it is still soft, coming and going.
        scene.labels.append(GlassLabel(texture: title.0, center: pill, size: title.1, opacity: min(1, text.value * 1.6), blur: (1 - text.value) * 3))
        scene.labels.append(GlassLabel(texture: glyph.0, center: pill, size: glyph.1, opacity: icon.value, blur: (1 - icon.value) * 3))
        if let age = rippleAge {
            scene.ripples.append(GlassRipple(center: rippleCenter, size: CGSize(width: pillWidth, height: height), progress: age / 1.3))
        }
    }

    /// The ripple spreads from where the body was as it opened, not where it settles.
    private var rippleCenter: CGPoint { CGPoint(x: home.x, y: home.y + height * Droplet.rise * 0.75) }
}

/// A blink or posture nudge is a glass orb that ripples in. Posture arrives stretched, its top leading the rise while
/// the bottom catches up, and its arrow streaks as it climbs. Blink squeezes its eyes shut, then relaxes them.
@MainActor
final class NudgeActor: StageActor {
    private let kind: HUD.Nudge
    private let home: CGPoint
    private let diameter: CGFloat = 80
    private let group: Int
    private let first, second: (MTLTexture, CGSize)
    private var body: Droplet
    /// The capsule's top edge, for posture only. It drives the position until the orb has settled.
    private var top: Spring?
    private var a = Spring(0), b = Spring(0)
    private var rippleAge: Double? = 0
    private var clock = Timeline()
    private var leaving = false

    init?(_ kind: HUD.Nudge, home: CGPoint) {
        let face = { (f: Mascot.Face) in render(Mascot(face: f, ball: false, ink: Stage.light ? Color(red: 0.16, green: 0.16, blue: 0.19).opacity(0.88) : .white).frame(width: 54, height: 54).padding(10)) }
        let pair = kind == .posture
            ? (render(glowing(Image(systemName: "arrow.up").fontWeight(.heavy), size: 34)), nil)
            : (face(.squeeze), face(.happy))
        guard let first = pair.0 else { return nil }
        self.kind = kind
        self.home = home
        self.first = first
        second = pair.1 ?? first
        nextGlassGroup += 1
        group = nextGlassGroup
        let d = diameter
        body = Droplet(at: home, size: CGSize(width: d, height: d))
        clock.after(0.04) { [self] in a.to(1, 0.3, 1) }
        switch kind {
        case .posture:
            let rest = home.y - d / 2, drop = d * 1.6
            var t = Spring(rest + drop)
            t.to(rest, 1.65, 1)
            t.velocity = -2 * .pi / 1.65 * drop
            top = t
            body.w = Spring(d * 0.8)
            body.w.to(d, 0.4, 0.7)
            body.h = Spring(d)
            body.h.to(d * 2.1, 0.3, 0.9)
            clock.after(0.32) { [self] in body.h.to(d, 0.6, 0.62) }
            clock.after(1.6) { [self] in
                body.y = Spring(body.y.value)
                body.y.to(home.y, 0.5, 1)
                top = nil
            }
            clock.after(3.0) { [self] in leave() }
        case .blink:
            clock.after(1.3) { [self] in a.to(0, 0.25, 1); b.to(1, 0.25, 1) }
            clock.after(2.7) { [self] in leave() }
        }
    }

    func leave() {
        guard !leaving else { return }
        leaving = true
        clock.cancel()
        if top != nil {
            body.y = Spring(body.y.value)
            top = nil
        }
        a.to(0, 0.45, 1)
        b.to(0, 0.45, 1)
        clock.after(0.06) { [self] in body.shrink() }
        clock.after(0.3) { [self] in body.vanish() }
    }

    var finished: Bool { leaving && body.gone && clock.idle }
    var targets: [(CGRect, () -> Void)] { [] }
    var busy: Bool { !clock.idle }

    func step(_ dt: Double) -> Bool {
        for run in clock.advance(dt) { run() }
        var moved = body.step(dt)
        if var t = top {
            moved = t.step(dt) || moved
            top = t
            body.y.value = t.value + body.h.value / 2
        }
        moved = a.step(dt) || moved
        moved = b.step(dt) || moved
        if let age = rippleAge {
            rippleAge = age + dt > 1.3 ? nil : age + dt
            moved = true
        }
        return moved
    }

    func paint(into scene: inout GlassScene) {
        let size = body.size
        guard size.width > 0.5 else { return }
        scene.bodies.append(GlassBody(center: body.center, size: size, group: group))
        // The glyph rides at the top of the capsule, shrinks with the body as it leaves, and streaks while climbing fast.
        let scale = min(1, size.width / diameter)
        let streak = 1 + min(0.5, abs(top?.velocity ?? 0) / 500)
        let center = CGPoint(x: body.x.value, y: body.y.value - size.height / 2 + size.width / 2)
        func glyph(_ t: (MTLTexture, CGSize), _ s: Spring) -> GlassLabel {
            GlassLabel(texture: t.0, center: center, size: CGSize(width: t.1.width * scale, height: t.1.height * scale * streak),
                       opacity: min(1, s.value * 1.6), blur: (1 - s.value) * 3)
        }
        scene.labels.append(glyph(first, a))
        if kind == .blink { scene.labels.append(glyph(second, b)) }
        if let age = rippleAge {
            scene.ripples.append(GlassRipple(center: CGPoint(x: home.x, y: home.y + diameter), size: CGSize(width: diameter, height: diameter),
                                             progress: age / 1.3))
        }
    }
}

extension Stage {
    private var sticky: ReminderActor? {
        actors.lazy.compactMap { $0 as? ReminderActor }.first { $0.reminder.sticky && $0.phase != .gone }
    }

    private var orbTop: CGFloat { menuBarHeight + 8 }

    /// Shows a custom reminder. Returns false when a sticky one is still waiting and this one is sticky too.
    func remind(_ r: CustomReminder) -> Bool {
        if r.sticky, sticky != nil { return false }
        makeRoom(except: nil)
        let size = screenFrame.size, usable = usable
        guard let actor = ReminderActor(r, place: { r.spot.home(stage: size, usable: usable, reach: $0) }, orbTop: orbTop, restore: { [weak self] a in
            self?.makeRoom(except: a)
            a.expand()
        }) else { return false }
        add(actor)
        return true
    }

    func nudge(_ kind: HUD.Nudge) -> Bool {
        makeRoom(except: nil)
        guard let actor = NudgeActor(kind, home: kind.spot.home(stage: screenFrame.size, usable: usable, reach: .orb)) else { return false }
        add(actor)
        return true
    }

    private func makeRoom(except keep: StageActor?) {
        for a in actors where a !== keep {
            (a as? ReminderActor)?.makeRoom()
            (a as? NudgeActor)?.leave()
        }
    }
}

/// One of nine places a nudge or reminder can rest, row by row from the top left.
enum ScreenSpot: Int, CaseIterable, Codable {
    case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing

    /// How far an arrival paints around its resting centre, in points: the body, and its droplet, ripple and stretch
    /// above, beside and below it.
    struct Reach {
        var body: CGSize
        var top, side, bottom: CGFloat

        /// The 80pt nudge orb. Posture's stretched arrival hangs 189pt below its centre with its shadow, and the ripple
        /// reaches 116pt to each side.
        static let orb = Reach(body: CGSize(width: 80, height: 80), top: 48, side: 120, bottom: 210)

        /// A reminder pill of `size`. Its droplet rises from 1.15 heights below, and its ripple, centred 0.86 heights
        /// below, runs about 76pt past the outline.
        static func pill(_ size: CGSize) -> Reach {
            let h = size.height
            return Reach(body: size, top: max(h / 2 + 8, 76 - 0.36 * h), side: size.width / 2 + 76, bottom: 1.36 * h + 76)
        }
    }

    /// Space between a resting body and the menu bar, Dock or screen edge.
    private static let gap = 12.0

    /// The resting centre on a stage of `size`, where `usable` is the part clear of the menu bar and Dock, both in stage
    /// points. The centre is the long-standing reminder spot, and every spot keeps the whole arrival on screen.
    func home(stage size: CGSize, usable: CGRect, reach r: Reach) -> CGPoint {
        let gx = Self.gap + r.body.width / 2, gy = Self.gap + r.body.height / 2
        let xs = [max(usable.minX + gx, r.side), size.width / 2, min(usable.maxX - gx, size.width - r.side)]
        let ys = [max(usable.minY + gy, r.top), size.height * 0.32, min(usable.maxY - gy, size.height - r.bottom)]
        return CGPoint(x: xs[rawValue % 3], y: ys[rawValue / 3])
    }
}
