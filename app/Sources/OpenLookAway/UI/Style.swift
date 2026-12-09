import AppKit
import SwiftUI

extension Color {
    static let brandPink = Color(red: 0.90, green: 0.31, blue: 0.82)
    static let brandOrange = Color(red: 0.97, green: 0.65, blue: 0.27)
    static let exerciseOrange = Color(red: 0.98, green: 0.45, blue: 0.10)
    static let breakBlue = Color(red: 0.66, green: 0.85, blue: 1.0)
}

extension ShapeStyle where Self == LinearGradient {
    static var brand: LinearGradient {
        LinearGradient(colors: [.brandPink, .brandOrange], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The mascot: a gradient ball with closed, content eyes.
struct Mascot: View {
    enum Face { case happy, squeeze }
    var face = Face.happy
    /// Without the ball, the face is drawn in `ink`, to sit on glass.
    var ball = true
    var ink = Color.white

    var body: some View {
        GeometryReader { g in
            let s = g.size.width / 64
            ZStack {
                if ball { Circle().fill(.brand) }
                Path { p in
                    switch face {
                    case .happy:
                        for cx in [23.5, 40.5] {
                            p.addArc(center: CGPoint(x: cx * s, y: 31 * s), radius: 5.5 * s,
                                     startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                        }
                    case .squeeze:
                        p.move(to: CGPoint(x: 19 * s, y: 25 * s)); p.addLine(to: CGPoint(x: 27 * s, y: 30 * s)); p.addLine(to: CGPoint(x: 19 * s, y: 35 * s))
                        p.move(to: CGPoint(x: 45 * s, y: 25 * s)); p.addLine(to: CGPoint(x: 37 * s, y: 30 * s)); p.addLine(to: CGPoint(x: 45 * s, y: 35 * s))
                    }
                }
                .stroke(ball ? Color(red: 0.29, green: 0.07, blue: 0.22) : ink, style: StrokeStyle(lineWidth: 3.6 * s, lineCap: .round, lineJoin: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Rounded gradient tile with a white symbol, like System Settings' sidebar icons.
struct Tile: View {
    let symbol: String
    var colors: [Color] = [.brandPink, .brandOrange]
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
    }
}

/// Capsule button for floating panels and overlays. Native Liquid Glass on macOS 26+, a subtle capsule fill before that.
/// `tint` colours the primary action; nil defaults to the brand pink when `prominent` is true.
struct GlassPill: ButtonStyle {
    var prominent = false
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        GlassPillBody(configuration: configuration, prominent: prominent, tint: tint)
    }
}

private struct GlassPillBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let tint: Color?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let label = configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .contentShape(Capsule())
        Group {
            if #available(macOS 26, *) {
                label.glassCapsule(tint: prominent ? (tint ?? .brandPink) : nil)
            } else {
                label
                    .background {
                        if prominent { Capsule().fill(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.brand)) }
                        else { Capsule().fill(.primary.opacity(configuration.isPressed ? 0.24 : 0.12)) }
                    }
                    .opacity(configuration.isPressed ? 0.85 : 1)
            }
        }
        .opacity(enabled ? 1 : 0.45)
    }
}

extension View {
    /// Soft shadow that keeps text readable over a bright backdrop. Not for glass controls, which it would muddy.
    func legible() -> some View { shadow(color: .black.opacity(0.65), radius: 3, y: 1) }

    /// Liquid Glass capsule on macOS 26 and later; a faint fill before that.
    /// Glass is for the controls floating above the content, so tint only the one primary action.
    @ViewBuilder
    func glassCapsule(tint: Color? = nil, pressed: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? Glass.regular.interactive(), in: Capsule())
        } else if let tint {
            background(tint.opacity(pressed ? 0.8 : 1), in: Capsule())
        } else {
            background(.primary.opacity(pressed ? 0.16 : 0.08), in: Capsule())
        }
    }

    /// Groups nearby glass so it renders and blends as one layer (glass can't sample glass).
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 8) -> some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }
}

/// Label ink for glass. Dark glass gets white labels with a warm glow. Light glass gets soft charcoal labels with a
/// faint white halo that lifts them off the frost, the way system vibrancy does.
struct GlassInk: ViewModifier {
    let size: CGFloat
    let light: Bool

    func body(content: Content) -> some View {
        if light {
            content
                .foregroundStyle(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.92))
                .shadow(color: .white.opacity(0.75), radius: size * 0.22)
        } else {
            content
                .foregroundStyle(.white)
                .shadow(color: Color(red: 1, green: 0.38, blue: 0.46).opacity(0.85), radius: size * 0.5)
                .shadow(color: Color(red: 1, green: 0.55, blue: 0.6).opacity(0.35), radius: size * 0.12)
        }
    }
}

enum MenuBarIcon {
    /// Template image: mascot + countdown in a faint pill, so it tints with the menu bar.
    static func image(text: String?) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let label = NSAttributedString(string: text ?? "", attributes: [.font: font, .foregroundColor: NSColor.black])
        let h: CGFloat = 18, icon: CGFloat = 14, pad: CGFloat = 6
        let w = text == nil ? icon + 2 : pad + icon + 5 + ceil(label.size().width) + pad
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
            if text != nil {
                NSColor.black.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let r = NSRect(x: text == nil ? 1 : pad, y: (h - icon) / 2, width: icon, height: icon)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: r).fill()
            // Knock the eyes out of the ball.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let s = icon / 64, eyes = NSBezierPath()
            for cx in [23.5, 40.5] {
                eyes.move(to: NSPoint(x: r.minX + (cx - 5.5) * s, y: r.minY + 33 * s))
                eyes.appendArc(withCenter: NSPoint(x: r.minX + cx * s, y: r.minY + 33 * s), radius: 5.5 * s, startAngle: 180, endAngle: 0, clockwise: true)
            }
            eyes.lineWidth = 5 * s
            eyes.lineCapStyle = .round
            eyes.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            label.draw(at: NSPoint(x: r.maxX + 5, y: (h - label.size().height) / 2))
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// SwiftUI's `State` property wrapper, named so the compiler never picks the
/// `@State` macro newer SDKs declare. That macro's plugin ships only with Xcode,
/// so the Command Line Tools can't expand it.
typealias ViewState = SwiftUI.State
