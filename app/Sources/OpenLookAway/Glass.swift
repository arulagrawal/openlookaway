import AppKit
import Metal
import QuartzCore
import SwiftUI

/// A dark glass capsule, in stage points with a top-left origin. Bodies that share a group melt into each other.
struct GlassBody {
    var center: CGPoint
    var size: CGSize
    var group: Int
    /// Defaults to a capsule.
    var cornerRadius: CGFloat?
}

/// Pre-rendered text or symbol, drawn over the glass and clipped to it.
struct GlassLabel {
    var texture: MTLTexture
    var center: CGPoint
    var size: CGSize
    var opacity: Double
    /// 0 is sharp; each step roughly doubles the blur.
    var blur: Double
}

/// A wave that runs outward from a body's outline and bends the screen as it passes.
struct GlassRipple {
    var center: CGPoint
    var size: CGSize
    /// 0 at the start, 1 when it has faded.
    var progress: Double
}

struct GlassScene {
    var bodies: [GlassBody] = []
    var labels: [GlassLabel] = []
    var ripples: [GlassRipple] = []
    /// Light glass with dark labels, for light mode; otherwise dark glass with white labels.
    var light = false

    /// The part of the stage the scene can paint, shadow and ripples included.
    var bounds: CGRect {
        var r = CGRect.null
        for b in bodies { r = r.union(CGRect(center: b.center, size: b.size).insetBy(dx: -40, dy: -48)) }
        for w in ripples { r = r.union(CGRect(center: w.center, size: w.size).insetBy(dx: -150, dy: -150)) }
        return r
    }
}

extension CGRect {
    init(center: CGPoint, size: CGSize) {
        self.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }
}

/// Draws a `GlassScene` with Metal: liquid-glass bodies with convex bevel refraction, spectral dispersion, and a crisp
/// lit rim, plus arrival ripples that refract `backdrop`, a capture of the screen behind the stage. Without a backdrop
/// bodies fall back to solid glass and ripples to a faint lit crest.
@MainActor
final class GlassRenderer {
    static let shared = GlassRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let glass, label: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let library: MTLLibrary
        do { library = try device.makeLibrary(source: Self.shader, options: nil) } catch {
            NSLog("Glass shader failed to compile: \(error)")
            return nil
        }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        guard let glass = pipeline("fullscreen", "glass"), let label = pipeline("labelVertex", "labelFragment"),
              let sampler = device.makeSamplerState(descriptor: s) else { return nil }
        self.device = device
        self.queue = queue
        self.glass = glass
        self.label = label
        self.sampler = sampler
    }

    func configure(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = colorSpace
        layer.isOpaque = false
        layer.framebufferOnly = true
    }

    /// Renders a SwiftUI view to a mipmapped texture, so a label can blur in and out cheaply.
    func texture<V: View>(_ view: V, scale: CGFloat) -> (MTLTexture, CGSize)? {
        let r = ImageRenderer(content: view)
        r.scale = scale
        guard let cg = r.cgImage, let t = texture(cg) else { return nil }
        return (t, CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    func texture(_ image: CGImage) -> MTLTexture? {
        let w = image.width, h = image.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: t)
            blit.endEncoding()
            cb.commit()
        }
        return t
    }

    /// Draws SDF-clipped labels (and fallback Metal bodies/ripples when `SDFGlassCanvas` is unavailable).
    /// Pass `backdrop` when a miniature preview wants real glass refraction over its own desktop image.
    func draw(_ scene: GlassScene, in layer: CAMetalLayer, scale: CGFloat, drawBodies: Bool = true, drawRipples: Bool = true,
              backdrop: MTLTexture? = nil) {
        guard let drawable = layer.nextDrawable(), let cb = queue.makeCommandBuffer(),
              encode(scene, into: drawable.texture, size: layer.drawableSize, scale: scale, drawBodies: drawBodies,
                     drawRipples: drawRipples, backdrop: backdrop, on: cb) else { return }
        cb.present(drawable)
        cb.commit()
    }

    /// Renders `scene` to a transparent image through the same encoder `draw` uses, for offscreen captures that can't
    /// read a `CAMetalLayer`. `size` is in stage points; the image is `size * scale` pixels, premultiplied in Display P3.
    func renderOffscreen(_ scene: GlassScene, size: CGSize, scale: CGFloat, backdrop: MTLTexture? = nil) -> CGImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: d), let cb = queue.makeCommandBuffer(),
              encode(scene, into: texture, size: CGSize(width: w, height: h), scale: scale, drawBodies: true,
                     drawRipples: true, backdrop: backdrop, on: cb) else { return nil }
        if texture.storageMode == .managed, let blit = cb.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        guard cb.status == .completed,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = ctx.data else { return nil }
        texture.getBytes(data, bytesPerRow: ctx.bytesPerRow, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return ctx.makeImage()
    }

    /// Encodes the glass and label passes for `scene` into `texture`, whose size in pixels is `size`.
    @discardableResult
    private func encode(_ scene: GlassScene, into texture: MTLTexture, size: CGSize, scale: CGFloat, drawBodies: Bool,
                        drawRipples: Bool, backdrop: MTLTexture?, on cb: MTLCommandBuffer) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return false }

        let s = Float(scale)
        let full = CGRect(origin: .zero, size: size)
        let area = CGRect(x: scene.bounds.minX * scale, y: scene.bounds.minY * scale,
                          width: scene.bounds.width * scale, height: scene.bounds.height * scale).integral.intersection(full)
        if !area.isNull, !area.isEmpty {
            enc.setScissorRect(MTLScissorRect(x: Int(area.minX), y: Int(area.minY), width: Int(area.width), height: Int(area.height)))
            // Bodies sorted by group, so the shader can melt each run together.
            var bodies: [SIMD4<Float>] = scene.bodies.sorted { $0.group < $1.group }.flatMap { b in
                [SIMD4(Float(b.center.x) * s, Float(b.center.y) * s, Float(b.size.width / 2) * s, Float(b.size.height / 2) * s),
                 SIMD4(Float(b.cornerRadius ?? min(b.size.width, b.size.height) / 2) * s, Float(b.group), 0, 0)]
            }
            var ripples: [SIMD4<Float>] = scene.ripples.flatMap { r in
                [SIMD4(Float(r.center.x) * s, Float(r.center.y) * s, Float(r.size.width / 2) * s, Float(r.size.height / 2) * s),
                 SIMD4(Float(min(r.size.width, r.size.height) / 2) * s, Float(r.progress), 0, 0)]
            }
            var u = SIMD4(Float(size.width), Float(size.height), s, backdrop == nil ? 0 : 1)
            let rippleCount = drawRipples ? scene.ripples.count : 0
            var glassCounts = SIMD4(Float(drawBodies ? scene.bodies.count : 0), Float(rippleCount), 12, scene.light ? 1 : 0)
            var labelCounts = SIMD4(Float(scene.bodies.count), Float(rippleCount), 12, scene.light ? 1 : 0)
            var backRect = SIMD4<Float>(0, 0, Float(size.width), Float(size.height))
            if bodies.isEmpty { bodies = [.zero, .zero] }
            if ripples.isEmpty { ripples = [.zero, .zero] }

            if drawBodies || rippleCount > 0 {
                enc.setRenderPipelineState(glass)
                enc.setFragmentBytes(&u, length: 16, index: 0)
                enc.setFragmentBytes(bodies, length: bodies.count * 16, index: 1)
                enc.setFragmentBytes(ripples, length: ripples.count * 16, index: 2)
                enc.setFragmentBytes(&glassCounts, length: 16, index: 3)
                enc.setFragmentBytes(&backRect, length: 16, index: 4)
                enc.setFragmentTexture(backdrop, index: 0)
                enc.setFragmentSamplerState(sampler, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }

            if !scene.labels.isEmpty {
                enc.setRenderPipelineState(label)
                enc.setVertexBytes(&u, length: 16, index: 1)
                enc.setFragmentBytes(&u, length: 16, index: 1)
                enc.setFragmentBytes(bodies, length: bodies.count * 16, index: 3)
                enc.setFragmentBytes(&labelCounts, length: 16, index: 4)
                enc.setFragmentSamplerState(sampler, index: 0)
                for l in scene.labels where l.opacity > 0.001 {
                    var rect = SIMD4(Float(l.center.x - l.size.width / 2) * s, Float(l.center.y - l.size.height / 2) * s,
                                     Float(l.size.width) * s, Float(l.size.height) * s)
                    var m = SIMD4(Float(min(l.opacity, 1)), Float(max(l.blur, 0)), 0, 0)
                    enc.setVertexBytes(&rect, length: 16, index: 0)
                    enc.setFragmentBytes(&m, length: 16, index: 2)
                    enc.setFragmentTexture(l.texture, index: 0)
                    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
            }
        }
        enc.endEncoding()
        return true
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; float2 uv; };

    vertex VOut fullscreen(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VOut o;
        o.pos = float4(p * 2 - 1, 0, 1);
        o.uv = float2(p.x, 1 - p.y);
        return o;
    }

    float sdBox(float2 p, float4 b, float r) {
        float2 q = abs(p - b.xy) - b.zw + r;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    float smin(float a, float b, float k) {
        float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
        return mix(b, a, h) - k * h * (1 - h);
    }

    // Distance to the nearest body; bodies in one group melt together.
    float field(float2 p, constant float4 *b, int n, float k) {
        float d = 1e5, gd = 1e5, g = -1;
        for (int i = 0; i < n; i++) {
            float di = sdBox(p, b[2 * i], b[2 * i + 1].x);
            float gi = b[2 * i + 1].y;
            if (gi != g) { d = min(d, gd); gd = di; g = gi; }
            else { gd = smin(gd, di, k); }
        }
        return min(d, gd);
    }

    // Returns half the smaller side of the body closest to p. A small droplet gets a thin rim and a solid core.
    float nearest(float2 p, constant float4 *b, int n) {
        float best = 1e5, out = 1e5;
        for (int i = 0; i < n; i++) {
            float di = sdBox(p, b[2 * i], b[2 * i + 1].x);
            if (di < best) { best = di; out = min(b[2 * i].z, b[2 * i].w); }
        }
        return out;
    }

    float2 fieldNormal(float2 p, constant float4 *b, int n, float k, float e) {
        float2 g = float2(field(p + float2(e, 0), b, n, k) - field(p - float2(e, 0), b, n, k),
                          field(p + float2(0, e), b, n, k) - field(p - float2(0, e), b, n, k));
        float l = length(g);
        return l > 1e-5 ? g / l : float2(0, -1);
    }

    // br is the stage rect the capture covers, in pixels.
    float3 sampleBack(texture2d<float> back, sampler s, float2 p, float4 br, float lod) {
        return back.sample(s, (p - br.xy) / br.zw, level(lod)).rgb;
    }

    fragment float4 glass(VOut in [[stage_in]],
                          constant float4 &u [[buffer(0)]],
                          constant float4 *b [[buffer(1)]],
                          constant float4 *r [[buffer(2)]],
                          constant float4 &c [[buffer(3)]],
                          constant float4 &br [[buffer(4)]],
                          texture2d<float> back [[texture(0)]],
                          sampler s [[sampler(0)]]) {
        float2 size = u.xy;
        float sc = u.z;
        bool hasBack = u.w > 0.5;
        int nb = int(c.x), nr = int(c.y);
        float k = c.z * sc;
        float2 p = in.uv * size;

        float d = field(p, b, nb, k);
        float4 outc = float4(0);

        // Soft shadow, dropped below the body.
        bool light = c.w > 0.5;
        float ds = field(p - float2(0, 10 * sc), b, nb, k) + 3 * sc;
        float shadow = (light ? 0.12 : 0.24) * exp(-max(ds, 0.0) / (13 * sc));
        outc = float4(0, 0, 0, shadow);

        // Each ripple sends two crests outward from the body's outline, and they push the screen around as they pass.
        float2 disp = float2(0);
        float ring = 0, crestLight = 0;
        for (int j = 0; j < nr; j++) {
            float t = r[2 * j + 1].y;
            if (t <= 0 || t >= 1) continue;
            float4 rb = r[2 * j];
            float rr = r[2 * j + 1].x;
            float dr = sdBox(p, rb, rr);
            if (dr < 0) continue;
            float e = 1.5 * sc;
            float2 n = normalize(float2(sdBox(p + float2(e, 0), rb, rr) - sdBox(p - float2(e, 0), rb, rr),
                                        sdBox(p + float2(0, e), rb, rr) - sdBox(p - float2(0, e), rb, rr)) + 1e-6);
            for (int crest = 0; crest < 2; crest++) {
                float tc = (t - crest * 0.16) / (1 - crest * 0.16);
                if (tc <= 0) continue;
                float reach = (2 + 64 * (1 - pow(1 - tc, 2.2))) * sc;
                float w = (7 + 6 * tc) * sc;
                float x = (dr - reach) / w;
                float env = pow(1 - tc, 1.6) * (crest == 0 ? 1.0 : 0.6) * smoothstep(0.0, 0.08, tc);
                float g = exp(-x * x);
                disp += n * x * g * env * 15 * sc;
                ring = max(ring, g * env);
                crestLight += max(-x, 0.0) * g * env;
            }
        }
        if (ring > 0.003) {
            if (hasBack) {
                float a = clamp(ring * 3, 0.0, 1.0);
                float3 col = float3(
                    sampleBack(back, s, p - disp * 1.18, br, 0).r,
                    sampleBack(back, s, p - disp,        br, 0).g,
                    sampleBack(back, s, p - disp * 0.82, br, 0).b
                );
                col += crestLight * 0.08;
                float4 rc = float4(col * a, a);
                outc = rc + outc * (1 - rc.a);
            } else {
                // Without the screen to bend, a crest is a faint lit line on dark glass and a faint shade on light.
                float a = crestLight * 0.08;
                outc = (light ? float4(0, 0, 0, a * 0.7) : float4(a, a, a, a)) + outc * (1 - a);
            }
        }

        // Convex liquid-glass body: curved bevel refracts inward with spectral dispersion around a smoked/frosted core.
        if (d < 2 * sc) {
            float aa = clamp(0.5 - d / sc, 0.0, 1.0);
            float depth = max(-d, 0.0);
            float2 n = fieldNormal(p, b, nb, k, 1.0 * sc);
            float halfMinor = nearest(p, b, nb);
            float band = clamp(halfMinor * 0.72, 10.0 * sc, 32.0 * sc);
            float u = clamp(depth / band, 0.0, 1.0);
            float edge = 1.0 - u;
            float core = smoothstep(0.0, band * 1.15, depth);
            float3 base = light ? float3(0.975, 0.977, 0.985) : float3(0.022, 0.019, 0.030);
            float3 col;
            float alpha;

            float key = pow(max(dot(n, normalize(float2(-0.55, -0.83))), 0.0), 2.2);
            float fill = pow(max(dot(n, normalize(float2(0.55, 0.83))), 0.0), 2.2);

            if (hasBack) {
                // Convex lens bends rays inward along -n, strongest at the steep outer bevel and flat in the core.
                float lens = pow(edge, 2.2);
                float maxDisp = min(halfMinor * 0.80, 28.0 * sc);
                float2 off = n * (lens * maxDisp);
                float dispSpread = light ? 0.16 : 0.25;
                float lod = mix(0.5, 2.2, smoothstep(0.0, 1.0, u));

                float3 c0 = sampleBack(back, s, p - off * (1.0 - dispSpread),       br, lod);
                float3 c1 = sampleBack(back, s, p - off * (1.0 - dispSpread * 0.5), br, lod);
                float3 c2 = sampleBack(back, s, p - off,                            br, lod);
                float3 c3 = sampleBack(back, s, p - off * (1.0 + dispSpread * 0.5), br, lod);
                float3 c4 = sampleBack(back, s, p - off * (1.0 + dispSpread),       br, lod);
                float3 refr = float3(
                    c4.r * 0.55 + c3.r * 0.35 + c2.r * 0.10,
                    c1.g * 0.20 + c2.g * 0.60 + c3.g * 0.20,
                    c0.b * 0.55 + c1.b * 0.35 + c2.b * 0.10
                );
                float refrLum = dot(refr, float3(0.299, 0.587, 0.114));
                refr = mix(float3(refrLum), refr, light ? 1.18 : 1.32);

                float3 frost = sampleBack(back, s, p, br, 4.6);
                if (light) {
                    float frostLum = dot(frost, float3(0.299, 0.587, 0.114));
                    frost = mix(float3(frostLum), frost, 1.25);
                    frost = mix(frost, float3(0.975, 0.978, 0.99), 0.56);
                    float bottomness = smoothstep(-0.2, 0.85, n.y);
                    float3 bevelCol = mix(refr, float3(1.0), mix(0.18, 0.08, bottomness));
                    col = mix(bevelCol, frost, core);
                } else {
                    // Upper dome is deep obsidian; lower bevel is clear translucent glass so refracted highlights and
                    // prism fringes curve cleanly along the bottom while the dark core keeps white labels crisp.
                    float bottomness = smoothstep(-0.20, 0.85, n.y);
                    float3 darkCore = mix(base, frost * 0.40, 0.08);
                    float bevelCurve = pow(1.0 - core, 1.15);
                    float bevelVis = bevelCurve * mix(0.26, 0.88, bottomness);
                    col = mix(darkCore, refr, bevelVis);
                    // Whisper of crystal internal reflection at the bottom curve and top-left corner, without milkiness.
                    col += float3(0.025, 0.025, 0.032) * bottomness * pow(edge, 2.0);
                    col += float3(0.035, 0.035, 0.042) * key * pow(edge, 2.5);
                }
                alpha = 1.0;
            } else {
                col = base;
                alpha = light ? mix(0.88, 0.96, core) : mix(0.78, 0.92, core);
            }

            // Razor-sharp specular rim: brightest at top-left and bottom-right, with a fine edge along top and bottom straights.
            float rim = exp(-depth / (0.68 * sc));
            float straightEdge = smoothstep(0.55, 1.0, abs(n.y));
            if (light) {
                col *= 1.0 - rim * 0.15 * (1.0 - max(key, fill * 0.7));
                col = mix(col, float3(1.0), clamp(rim * (0.78 * key + 0.42 * fill + 0.12 * straightEdge), 0.0, 1.0));
            } else {
                col += rim * (0.03 + 0.48 * key + 0.46 * fill + 0.13 * straightEdge);
                if (!hasBack) col += exp(-depth / (5 * sc)) * 0.05 * (key + 0.4);
            }
            float4 bc = float4(col * alpha, alpha) * aa;
            outc = bc + outc * (1 - bc.a);
        }
        return outc;
    }

    struct LOut { float4 pos [[position]]; float2 uv; float2 p; };

    vertex LOut labelVertex(uint vid [[vertex_id]], constant float4 &rect [[buffer(0)]], constant float4 &u [[buffer(1)]]) {
        float2 corner = float2(vid & 1, vid >> 1);
        float2 p = rect.xy + corner * rect.zw;
        LOut o;
        o.pos = float4(p.x / u.x * 2 - 1, 1 - p.y / u.y * 2, 0, 1);
        o.uv = corner;
        o.p = p;
        return o;
    }

    fragment float4 labelFragment(LOut in [[stage_in]],
                                  constant float4 &u [[buffer(1)]],
                                  constant float4 &m [[buffer(2)]],
                                  constant float4 *b [[buffer(3)]],
                                  constant float4 &c [[buffer(4)]],
                                  texture2d<float> tex [[texture(0)]],
                                  sampler s [[sampler(0)]]) {
        float4 t = tex.sample(s, in.uv, level(m.y));
        float d = field(in.p, b, int(c.x), c.z * u.z);
        float clip = clamp(0.5 - (d + 2 * u.z) / u.z, 0.0, 1.0);
        return t * m.x * clip;
    }
    """
}
