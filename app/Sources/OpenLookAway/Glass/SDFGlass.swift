import AppKit
import CoreGraphics
import QuartzCore

/// Non-activating panel that overrides macOS 26+'s active-appearance checks so WindowServer Liquid Glass stays live
/// and refractive without stealing key focus from the user's current app.
final class AlwaysActivePanel: NSPanel {
    private static let installOnce: Void = {
        guard #available(macOS 26, *) else { return }
        let names = [
            "_hasActiveAppearance",
            "_hasActiveAppearanceIgnoringKeyFocus",
            "_hasActiveControls",
            "_hasKeyAppearance",
            "_hasMainAppearance"
        ]
        let yesBlock: @convention(block) (AnyObject) -> Bool = { _ in true }
        let imp = imp_implementationWithBlock(yesBlock)
        for name in names {
            let sel = NSSelectorFromString(name)
            if let method = class_getInstanceMethod(AlwaysActivePanel.self, sel) {
                class_addMethod(AlwaysActivePanel.self, sel, imp, method_getTypeEncoding(method))
            }
        }
    }()

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        _ = Self.installOnce
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
    }
}

/// Visual recipe for the three-layer CoreAnimation SDF glass stack.
struct SDFGlassStyle: Equatable {
    var dark: Bool
    var contourStartAlpha: CGFloat
    var contourEndAlpha: CGFloat
    var contourColor: SIMD3<Double>
    var faceBlack: Double
    var faceWhite: Double
    var faceFillRGBA: SIMD4<Double>
    var blurRadius: Double
    var aberrationScale: Double
    var refractionScale: Double
    var ringShadowOpacity: Double
    var dropShadowOpacity: Double
    var highlightAmount: Double

    /// Deep glossy obsidian core fading into a clear, chromatically dispersive refractive edge.
    static let dark = SDFGlassStyle(
        dark: true,
        contourStartAlpha: 0.85,
        contourEndAlpha: 0.0,
        contourColor: SIMD3(0, 0, 0),
        faceBlack: 0.02,
        faceWhite: 0.95,
        faceFillRGBA: SIMD4(0.16, 0.16, 0.17, 0.05),
        blurRadius: 0.0,
        aberrationScale: 0.047,
        refractionScale: 0.294,
        ringShadowOpacity: 0.40,
        dropShadowOpacity: 0.35,
        highlightAmount: 0.50
    )

    /// Light Crystal variant: soft translucent pearl-frost contour fading to a clear chromatic rim.
    static let lightCrystal = SDFGlassStyle(
        dark: false,
        contourStartAlpha: 0.62,
        contourEndAlpha: 0.0,
        contourColor: SIMD3(0.95, 0.97, 1.0),
        faceBlack: 0.22,
        faceWhite: 0.99,
        faceFillRGBA: SIMD4(0.94, 0.96, 1.0, 0.12),
        blurRadius: 1.5,
        aberrationScale: 0.052,
        refractionScale: 0.30,
        ringShadowOpacity: 0.08,
        dropShadowOpacity: 0.20,
        highlightAmount: 0.60
    )
}

/// System boundary isolating all private macOS 26+ CoreAnimation SDF classes and filter keys.
@MainActor
private enum CoreAnimationSPI {
    private static let requiredClasses = [
        "CABackdropLayer",
        "CASDFLayer",
        "CASDFElementLayer",
        "CASDFOutputEffect",
        "CASDFGradientContourEffect",
        "CASDFKeyFillHighlightEffect",
        "CAPortalLayer",
        "CAFilter"
    ]

    static let supportedGlassKeys: Set<String> = {
        guard #available(macOS 26, *),
              let filter = makeFilter("glassBackground"),
              let keys = filter.value(forKey: "inputKeys") as? [String] else { return [] }
        return Set(keys)
    }()

    static let isAvailable: Bool = {
        guard #available(macOS 26, *) else { return false }
        for name in requiredClasses where NSClassFromString(name) == nil {
            return false
        }
        return makeFilter("glassBackground") != nil
    }()

    static let supportsDisplacementRipple: Bool = {
        guard isAvailable else { return false }
        return makeFilter("displacementMap") != nil
            && makeFilter("colorMatrix") != nil
            && makeFilter("plusL") != nil
    }()

    static let rippleMapImage: CGImage = makeRippleMapImage()
    static let rippleSheenImage: CGImage = makeRippleSheenImage()

    static func makeObject(_ className: String) -> NSObject? {
        guard let cls = NSClassFromString(className) as? NSObject.Type else { return nil }
        return cls.init()
    }

    static func makeLayer(_ className: String) -> CALayer? {
        makeObject(className) as? CALayer
    }

    static func makeFilter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel) else { return nil }
        return cls.perform(sel, with: type)?.takeUnretainedValue() as? NSObject
    }

    static func makeChannelColorMatrix(channel: Int) -> NSValue {
        var m = RawColorMatrix()
        switch channel {
        case 0: m.m11 = 1
        case 1: m.m22 = 1
        default: m.m33 = 1
        }
        return NSValue(bytes: &m, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
    }

    static func setGlassKey(_ key: String, _ value: Any, on filter: NSObject) {
        if supportedGlassKeys.isEmpty || supportedGlassKeys.contains(key) {
            filter.setValue(value, forKey: key)
        }
    }

    static func setLiveGlassKey(_ key: String, _ value: Any, on backdrop: CALayer) {
        if supportedGlassKeys.isEmpty || supportedGlassKeys.contains(key) {
            backdrop.setValue(value, forKeyPath: "filters.glassBackground.\(key)")
        }
    }

    private struct RawColorMatrix {
        var m11: Float = 0, m12: Float = 0, m13: Float = 0, m14: Float = 0, m15: Float = 0
        var m21: Float = 0, m22: Float = 0, m23: Float = 0, m24: Float = 0, m25: Float = 0
        var m31: Float = 0, m32: Float = 0, m33: Float = 0, m34: Float = 0, m35: Float = 0
        var m41: Float = 0, m42: Float = 0, m43: Float = 0, m44: Float = 1, m45: Float = 0
    }

    /// Static 512x512 dual-crest radial normal map centered at 128 (0.501961) so pixels outside the ring stay neutral.
    private static func makeRippleMapImage(size: Int = 512) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let half = Double(size) / 2.0
        for y in 0..<size {
            for x in 0..<size {
                let nx = (Double(x) + 0.5 - half) / half
                let ny = (Double(y) + 0.5 - half) / half
                let r = hypot(nx, ny)
                var dx = 0.0, dy = 0.0
                if r > 0.001 && r < 0.98 {
                    let ux = nx / r, uy = ny / r
                    let x1 = (r - 0.78) / 0.095
                    let w1 = x1 * exp(-x1 * x1) * 1.65
                    let x2 = (r - 0.56) / 0.105
                    let w2 = x2 * exp(-x2 * x2) * 0.95
                    let edgeFade = max(0.0, min(1.0, (0.96 - r) / 0.08))
                    let wave = (w1 + w2) * edgeFade
                    dx = ux * wave
                    dy = uy * wave
                }
                let idx = (y * size + x) * 4
                bytes[idx + 0] = UInt8(max(0, min(255, Int(round(128.0 + dx * 127.0)))))
                bytes[idx + 1] = UInt8(max(0, min(255, Int(round(128.0 + dy * 127.0)))))
                bytes[idx + 2] = 128
                bytes[idx + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func makeRippleSheenImage(size: Int = 256) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let half = Double(size) / 2.0
        for y in 0..<size {
            for x in 0..<size {
                let nx = (Double(x) + 0.5 - half) / half
                let ny = (Double(y) + 0.5 - half) / half
                let r = hypot(nx, ny)
                var a = 0.0
                if r < 0.98 {
                    let x1 = (r - 0.76) / 0.06
                    let x2 = (r - 0.54) / 0.07
                    let edgeFade = max(0.0, min(1.0, (0.96 - r) / 0.08))
                    a = min(1.0, (exp(-x1 * x1) + 0.55 * exp(-x2 * x2)) * edgeFade)
                }
                let v = UInt8(max(0, min(255, Int(round(a * 255.0)))))
                let idx = (y * size + x) * 4
                bytes[idx + 0] = v; bytes[idx + 1] = v; bytes[idx + 2] = v; bytes[idx + 3] = v
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// Renders all `GlassBody` groups and chromatic `GlassRipple` waves on macOS 26+ using WindowServer-composited
/// CoreAnimation layers, requiring zero Screen Recording permission.
@MainActor
final class SDFGlassCanvas {
    let layer = CALayer()
    private weak var rippleHost: CALayer?
    private let scale: CGFloat
    private var groups: [Int: SDFGlassGroup] = [:]
    private var ripples: [SDFRippleRig] = []

    var handlesRipples: Bool { CoreAnimationSPI.supportsDisplacementRipple }

    /// `rippleHost` must be the panel's root `CALayer` (`view.layer`) so chromatic `CABackdropLayer`s using `plusL`
    /// composite directly without an intermediate `CALayer` group (which darkens their bounding rect on WindowServer).
    init?(scale: CGFloat, rippleHost: CALayer) {
        guard CoreAnimationSPI.isAvailable else { return nil }
        self.scale = scale
        self.rippleHost = rippleHost
        layer.contentsScale = scale
    }

    func update(scene: GlassScene, stageSize: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let stageBounds = CGRect(origin: .zero, size: stageSize)
        if layer.frame != stageBounds {
            layer.frame = stageBounds
        }

        if handlesRipples, let host = rippleHost {
            let activeRipples = scene.ripples.filter { $0.progress > 0 && $0.progress < 1 }
            while ripples.count < activeRipples.count {
                // A fullscreen app can hand its video or game straight to the display, where no backdrop can
                // read it. The refraction passes would then copy black over the ripple's whole square, so over
                // a fullscreen app the ripple only lights its crest.
                guard let rig = SDFRippleRig(scale: scale, refracts: !System.frontAppIsFullscreen()) else { break }
                rig.attach(to: host, below: layer)
                ripples.append(rig)
            }
            while ripples.count > activeRipples.count {
                ripples.removeLast().detach()
            }
            for (i, ripple) in activeRipples.enumerated() {
                ripples[i].update(ripple: ripple, light: scene.light, stageBounds: stageBounds)
            }
        }

        let style: SDFGlassStyle = scene.light ? .lightCrystal : .dark

        var grouped: [Int: [GlassBody]] = [:]
        var order: [Int] = []
        for body in scene.bodies where body.size.width > 0.5 && body.size.height > 0.5 {
            if grouped[body.group] == nil { order.append(body.group) }
            grouped[body.group, default: []].append(body)
        }

        for (id, rig) in groups where grouped[id] == nil {
            rig.root.removeFromSuperlayer()
            groups.removeValue(forKey: id)
        }

        for id in order {
            guard let bodies = grouped[id] else { continue }
            let rig: SDFGlassGroup
            if let existing = groups[id] {
                rig = existing
            } else if let created = SDFGlassGroup(scale: scale) {
                groups[id] = created
                layer.addSublayer(created.root)
                rig = created
            } else {
                continue
            }
            rig.update(bodies: bodies, style: style, stageBounds: stageBounds)
        }
    }

    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for rig in groups.values { rig.root.removeFromSuperlayer() }
        groups.removeAll()
        for rig in ripples { rig.detach() }
        ripples.removeAll()
        CATransaction.commit()
    }
}

/// Three-pass chromatic displacement ripple (Red/Green/Blue `CABackdropLayer`s sharing a `groupName` with
/// `CAFilter("displacementMap")` + `CAFilter("colorMatrix")` and `plusL` compositing), requiring zero Screen Recording.
@MainActor
private final class SDFRippleRig {
    private static let channelMultipliers: [Double] = [1.30, 1.00, 0.70]

    private let passes: [CALayer]
    private let sheen = CALayer()

    init?(scale: CGFloat, refracts: Bool) {
        let groupID = "olaRipple-\(UUID().uuidString)"
        let mapImg = CoreAnimationSPI.rippleMapImage
        var built: [CALayer] = []

        for channel in 0..<(refracts ? 3 : 0) {
            guard let bd = CoreAnimationSPI.makeLayer("CABackdropLayer"),
                  let dm = CoreAnimationSPI.makeFilter("displacementMap"),
                  let cm = CoreAnimationSPI.makeFilter("colorMatrix") else {
                return nil
            }
            bd.contentsScale = scale
            bd.setValue(1.0, forKey: "scale")
            bd.setValue(groupID, forKey: "groupName")
            if channel > 0 {
                bd.compositingFilter = "plusL" as NSString
            }

            dm.setValue("displacementMap", forKey: "name")
            dm.setValue(mapImg, forKey: "inputMaskImage")
            dm.setValue(NSValue(point: NSPoint(x: 0.501961, y: 0.501961)), forKey: "inputOffset")
            dm.setValue(0.0, forKey: "inputAmount")
            cm.setValue(CoreAnimationSPI.makeChannelColorMatrix(channel: channel), forKey: "inputColorMatrix")
            bd.filters = [dm, cm]
            built.append(bd)
        }

        sheen.contentsScale = scale
        sheen.contents = CoreAnimationSPI.rippleSheenImage
        sheen.compositingFilter = "plusL" as NSString
        sheen.opacity = 0

        self.passes = built
    }

    func attach(to host: CALayer, below sibling: CALayer) {
        for bd in passes { host.insertSublayer(bd, below: sibling) }
        host.insertSublayer(sheen, below: sibling)
    }

    func detach() {
        for bd in passes { bd.removeFromSuperlayer() }
        sheen.removeFromSuperlayer()
    }

    func update(ripple: GlassRipple, light: Bool, stageBounds: CGRect) {
        let t = min(max(ripple.progress, 0), 1)
        let ease = 1.0 - pow(1.0 - t, 2.2)
        let reach = 135.0 * ease
        let w = ripple.size.width + reach * 2
        let h = ripple.size.height + reach * 2
        let cx = ripple.center.x
        let cy = stageBounds.height - ripple.center.y
        let frame = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)

        let attack = min(1.0, t / 0.08)
        let env = pow(1.0 - t, 1.55) * attack
        let amount = 26.0 * env

        for (i, bd) in passes.enumerated() {
            bd.frame = frame
            bd.setValue(amount * Self.channelMultipliers[i], forKeyPath: "filters.displacementMap.inputAmount")
        }
        sheen.frame = frame
        sheen.opacity = Float(env * (light ? 0.10 : 0.16))
    }
}

/// One pooled 3-layer CoreAnimation SDF rig (backdrop + glassBackground, gradient contour, key/fill specular highlight)
/// for a single `GlassBody.group` so bodies in the same group metaball-merge cleanly.
@MainActor
private final class SDFGlassGroup {
    let root = CALayer()
    private let scale: CGFloat
    private let shadowHolder = CALayer()
    private let backdrop: CALayer
    private let orb: CALayer
    private let shapeHolder = CALayer()
    private let contourLayer: CALayer
    private let contourPortal: CALayer
    private let contourEffect: NSObject
    private let highlightLayer: CALayer
    private let highlightPortal: CALayer
    private let highlightEffect: NSObject
    private let rimHolder = CALayer()
    private let glassFilter: NSObject

    private var elements: [CALayer] = []
    private var shadowLayers: [CALayer] = []
    private var rimLayers: [CALayer] = []

    private var appliedStyle: SDFGlassStyle?
    private var appliedDiameter: CGFloat = -1
    private var appliedGradientOffset: Double = -1
    private var appliedBounds: CGRect = .zero

    init?(scale: CGFloat) {
        guard let backdrop = CoreAnimationSPI.makeLayer("CABackdropLayer"),
              let orb = CoreAnimationSPI.makeLayer("CASDFLayer"),
              let outEffect = CoreAnimationSPI.makeObject("CASDFOutputEffect"),
              let contourLayer = CoreAnimationSPI.makeLayer("CASDFLayer"),
              let contourPortal = CoreAnimationSPI.makeLayer("CAPortalLayer"),
              let contourEffect = CoreAnimationSPI.makeObject("CASDFGradientContourEffect"),
              let highlightLayer = CoreAnimationSPI.makeLayer("CASDFLayer"),
              let highlightPortal = CoreAnimationSPI.makeLayer("CAPortalLayer"),
              let highlightEffect = CoreAnimationSPI.makeObject("CASDFKeyFillHighlightEffect"),
              let glassFilter = CoreAnimationSPI.makeFilter("glassBackground") else {
            return nil
        }

        self.scale = scale
        self.backdrop = backdrop
        self.orb = orb
        self.contourLayer = contourLayer
        self.contourPortal = contourPortal
        self.contourEffect = contourEffect
        self.highlightLayer = highlightLayer
        self.highlightPortal = highlightPortal
        self.highlightEffect = highlightEffect
        self.glassFilter = glassFilter

        for l in [root, shadowHolder, backdrop, orb, shapeHolder, contourLayer, contourPortal, highlightLayer, highlightPortal, rimHolder] {
            l.contentsScale = scale
        }

        orb.name = "sdf"
        orb.setValue(outEffect, forKey: "effect")
        orb.addSublayer(shapeHolder)

        glassFilter.setValue("glassBackground", forKey: "name")
        configureStaticFilterDefaults()

        backdrop.setValue(true, forKey: "windowServerAware")
        backdrop.setValue(0.99, forKey: "scale")
        backdrop.setValue(true, forKey: "sourceSublayerDefinesBounds")
        backdrop.setValue(true, forKey: "allowsFilteredLuma")
        backdrop.filters = [glassFilter]
        backdrop.addSublayer(orb)

        contourPortal.setValue(shapeHolder, forKey: "sourceLayer")
        contourLayer.setValue(contourEffect, forKey: "effect")
        contourLayer.addSublayer(contourPortal)

        highlightPortal.setValue(shapeHolder, forKey: "sourceLayer")
        highlightLayer.setValue(highlightEffect, forKey: "effect")
        highlightLayer.compositingFilter = CoreAnimationSPI.makeFilter("plusL")
        highlightLayer.addSublayer(highlightPortal)

        root.addSublayer(shadowHolder)
        root.addSublayer(backdrop)
        root.addSublayer(contourLayer)
        root.addSublayer(highlightLayer)
        root.addSublayer(rimHolder)
    }

    private func configureStaticFilterDefaults() {
        let f = glassFilter
        CoreAnimationSPI.setGlassKey("inputSourceSublayerName", "sdf", on: f)
        CoreAnimationSPI.setGlassKey("inputOuterRefractionAmount", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputOuterRefractionHeight", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputRefractionDistance0", -1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputRefractionDistance1", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputRefractionOpacity", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputBlurOpacity0", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputBlurOpacity1", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputBlurOpacity2", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputBlurOpacity3", 0.0, on: f)
        CoreAnimationSPI.setGlassKey("inputFaceOpacity", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputFaceColorMatrixSaturation", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputShadowOffset", NSValue(size: NSSize(width: 0, height: -4)), on: f)
        CoreAnimationSPI.setGlassKey("inputShadowColorMatrixWhite", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputShadowColorMatrixSaturation", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputShadowColorMatrixFillColor", CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28), on: f)
        CoreAnimationSPI.setGlassKey("inputKeyFillHighlightHeight", 0.5, on: f)
        CoreAnimationSPI.setGlassKey("inputKeyFillHighlightAngle", 1.5708, on: f)
        CoreAnimationSPI.setGlassKey("inputKeyFillHighlightSpread", 1.309, on: f)
        CoreAnimationSPI.setGlassKey("inputKeyFillHighlightColorBias", -0.25, on: f)
        CoreAnimationSPI.setGlassKey("inputBlurFillBlurRadius", 8.0, on: f)
        CoreAnimationSPI.setGlassKey("inputSDRHoldingToneWhite", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputSDRGradientDistance1", 1.0, on: f)
        CoreAnimationSPI.setGlassKey("inputMaxHeadroom", 9999.0, on: f)
        CoreAnimationSPI.setGlassKey("inputClamp", 1.0, on: f)

        // Static directional highlight angles and diffusion curve (LookAway GlassOrbView exact values).
        highlightEffect.setValue(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1.0), forKey: "keyColor")
        highlightEffect.setValue(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9), forKey: "fillColor")
        highlightEffect.setValue(2.44346, forKey: "keyAngle")
        highlightEffect.setValue(1.39626, forKey: "keySpread")
        highlightEffect.setValue(5.41052, forKey: "fillAngle")
        highlightEffect.setValue(1.39626, forKey: "fillSpread")
        highlightEffect.setValue(16.0, forKey: "diffuseHeightScale")
        highlightEffect.setValue(0.15, forKey: "diffuseAmountScale")
        highlightEffect.setValue(0.65, forKey: "diffuseSpreadScale")
        highlightEffect.setValue(0.75, forKey: "curvature")

        contourEffect.setValue(Double.pi, forKey: "angle")
        contourEffect.setValue(0.5, forKey: "gradientOffset")
        contourEffect.setValue(0.0, forKey: "shadowAlpha")
    }

    func update(bodies: [GlassBody], style: SDFGlassStyle, stageBounds: CGRect) {
        if appliedBounds != stageBounds {
            appliedBounds = stageBounds
            for l in [root, shadowHolder, backdrop, orb, shapeHolder, contourLayer, contourPortal, highlightLayer, highlightPortal, rimHolder] {
                l.frame = stageBounds
            }
        }

        // Convert top-left stage points to CoreAnimation's bottom-left origin.
        var frames: [(CGRect, CGFloat)] = []
        frames.reserveCapacity(bodies.count)
        var diameter: CGFloat = 0
        for b in bodies {
            let x = b.center.x - b.size.width / 2
            let y = stageBounds.height - (b.center.y + b.size.height / 2)
            let frame = CGRect(x: x, y: y, width: b.size.width, height: b.size.height)
            let radius = b.cornerRadius ?? min(b.size.width, b.size.height) / 2
            frames.append((frame, radius))
            diameter = max(diameter, min(b.size.width, b.size.height))
        }

        let fade = Float(min(1, max(0, (diameter - 0.5) / 6.0)))
        root.opacity = fade

        syncElementPool(count: frames.count)
        for (i, (frame, radius)) in frames.enumerated() {
            let el = elements[i]
            el.frame = frame
            el.cornerRadius = radius
        }

        let showLightAccents = !style.dark
        shadowHolder.isHidden = !showLightAccents
        rimHolder.isHidden = !showLightAccents
        if showLightAccents {
            syncAccentPools(count: frames.count)
            for (i, (frame, radius)) in frames.enumerated() {
                let s = shadowLayers[i]
                s.frame = frame
                s.cornerRadius = radius
                s.shadowPath = CGPath(roundedRect: s.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)

                let r = rimLayers[i]
                r.frame = frame
                r.cornerRadius = radius
            }
        }

        let primary = bodies[0].size
        let gradientOffset = primary.height > 0 ? min(Double(primary.width / primary.height), 1.0) * 0.5 : 0.5

        let styleChanged = appliedStyle != style
        let diameterChanged = abs(appliedDiameter - diameter) > 0.25
        let gradientChanged = abs(appliedGradientOffset - gradientOffset) > 0.005

        if styleChanged {
            applyStyle(style, diameter: diameter, gradientOffset: gradientOffset)
            appliedStyle = style
            appliedDiameter = diameter
            appliedGradientOffset = gradientOffset
        } else {
            if diameterChanged {
                applyDiameter(diameter, style: style)
                appliedDiameter = diameter
            }
            if gradientChanged {
                contourEffect.setValue(gradientOffset, forKey: "gradientOffset")
                contourLayer.setValue(contourEffect, forKey: "effect")
                appliedGradientOffset = gradientOffset
            }
        }
    }

    private func diameterFilterValues(_ d: Double, style: SDFGlassStyle) -> [(String, Double)] {
        [
            ("inputInnerRefractionHeight", 0.50 * d),
            ("inputInnerRefractionAmount", -style.refractionScale * d),
            ("inputAberrationAmount", style.aberrationScale * d),
            ("inputAberrationHeight", 0.235 * d),
            ("inputRingShadowOffset", (32.0 / 105.0) * d),
            ("inputRingShadowStrokeWidth", (12.0 / 105.0) * d),
            ("inputRingShadowBlurRadius", (12.0 / 105.0) * d),
            ("inputShadowBlurRadius", 0.24 * d),
            ("inputShadowRadius", 0.16 * d)
        ]
    }

    private func applyStyle(_ style: SDFGlassStyle, diameter: CGFloat, gradientOffset: Double) {
        let d = Double(max(diameter, 4))
        let f = glassFilter
        CoreAnimationSPI.setGlassKey("inputBlurRadius", style.blurRadius, on: f)
        CoreAnimationSPI.setGlassKey("inputFaceColorMatrixWhite", style.faceWhite, on: f)
        CoreAnimationSPI.setGlassKey("inputFaceColorMatrixBlack", style.faceBlack, on: f)
        let fc = CGColor(srgbRed: style.faceFillRGBA.x, green: style.faceFillRGBA.y, blue: style.faceFillRGBA.z, alpha: style.faceFillRGBA.w)
        CoreAnimationSPI.setGlassKey("inputFaceColorMatrixFillColor", fc, on: f)
        CoreAnimationSPI.setGlassKey("inputRingShadowOpacity", style.ringShadowOpacity, on: f)
        CoreAnimationSPI.setGlassKey("inputShadowOpacity", style.dropShadowOpacity, on: f)
        for (key, value) in diameterFilterValues(d, style: style) {
            CoreAnimationSPI.setGlassKey(key, value, on: f)
        }
        backdrop.filters = [f]

        let c = style.contourColor
        contourEffect.setValue(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: style.contourStartAlpha), forKey: "startColor")
        contourEffect.setValue(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: style.contourEndAlpha), forKey: "endColor")
        contourEffect.setValue(gradientOffset, forKey: "gradientOffset")
        contourLayer.setValue(contourEffect, forKey: "effect")

        highlightEffect.setValue(style.highlightAmount, forKey: "keyAmount")
        highlightEffect.setValue(style.highlightAmount, forKey: "fillAmount")
        applyHighlightAndSmoothness(d)
    }

    private func applyDiameter(_ diameter: CGFloat, style: SDFGlassStyle) {
        let d = Double(max(diameter, 4))
        for (key, value) in diameterFilterValues(d, style: style) {
            CoreAnimationSPI.setLiveGlassKey(key, value, on: backdrop)
        }
        applyHighlightAndSmoothness(d)
    }

    private func applyHighlightAndSmoothness(_ d: Double) {
        highlightEffect.setValue(0.011 * d, forKey: "keyHeight")
        highlightEffect.setValue(0.011 * d, forKey: "fillHeight")
        highlightLayer.setValue(highlightEffect, forKey: "effect")

        let smooth = min(5.0, d * 0.09)
        orb.setValue(smooth, forKey: "smoothness")
        contourLayer.setValue(smooth, forKey: "smoothness")
        highlightLayer.setValue(smooth, forKey: "smoothness")
    }

    private func syncElementPool(count: Int) {
        while elements.count < count {
            guard let el = CoreAnimationSPI.makeLayer("CASDFElementLayer") else { break }
            el.contentsScale = scale
            el.cornerCurve = .continuous
            el.setValue("bounds", forKey: "mode")
            el.setValue("union", forKey: "operation")
            el.setValue(0.5, forKey: "gradientOvalization")
            shapeHolder.addSublayer(el)
            elements.append(el)
        }
        while elements.count > count {
            elements.removeLast().removeFromSuperlayer()
        }
    }

    private func syncAccentPools(count: Int) {
        while shadowLayers.count < count {
            let s = CALayer()
            s.contentsScale = scale
            s.cornerCurve = .continuous
            s.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.001)
            s.shadowColor = CGColor(srgbRed: 0.05, green: 0.08, blue: 0.16, alpha: 1.0)
            s.shadowOpacity = 0.20
            s.shadowRadius = 9
            s.shadowOffset = CGSize(width: 0, height: -4)
            shadowHolder.addSublayer(s)
            shadowLayers.append(s)
        }
        while shadowLayers.count > count {
            shadowLayers.removeLast().removeFromSuperlayer()
        }

        while rimLayers.count < count {
            let r = CALayer()
            r.contentsScale = scale
            r.cornerCurve = .continuous
            r.borderWidth = 0.5
            r.borderColor = CGColor(srgbRed: 0.45, green: 0.52, blue: 0.65, alpha: 0.20)
            rimHolder.addSublayer(r)
            rimLayers.append(r)
        }
        while rimLayers.count > count {
            rimLayers.removeLast().removeFromSuperlayer()
        }
    }
}
