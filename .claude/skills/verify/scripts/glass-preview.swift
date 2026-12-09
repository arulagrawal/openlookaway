import AppKit
import CoreGraphics
import Foundation
import Metal
import SwiftUI

struct InkConfig: Codable {
    var colorR: Double = 0.16
    var colorG: Double = 0.16
    var colorB: Double = 0.19
    var colorA: Double = 0.88
    var shadowR: Double = 1.0
    var shadowG: Double = 1.0
    var shadowB: Double = 1.0
    var shadowA: Double = 0.70
    var shadowRadiusScale: Double = 0.18
    var shadowY: Double = 0.0
    var shadow2R: Double = 0.0
    var shadow2G: Double = 0.0
    var shadow2B: Double = 0.0
    var shadow2A: Double = 0.0
    var shadow2RadiusScale: Double = 0.0
    var shadow2Y: Double = 0.0
}

struct GlassBody {
    var center: CGPoint
    var size: CGSize
    var group: Int
    var cornerRadius: CGFloat? = nil
}

struct GlassLabel {
    var texture: MTLTexture
    var center: CGPoint
    var size: CGSize
    var opacity: Double = 1.0
    var blur: Double = 0.0
}

struct GlassScene {
    var bodies: [GlassBody] = []
    var labels: [GlassLabel] = []
    var light: Bool = true
}

@MainActor
final class OffscreenGlass {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let glass: MTLRenderPipelineState
    let label: MTLRenderPipelineState
    let sampler: MTLSamplerState
    let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    init(shaderSource: String) throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw NSError(domain: "OffscreenGlass", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Metal device available"])
        }
        let library = try device.makeLibrary(source: shaderSource, options: nil)
        func makePipe(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: s) else {
            throw NSError(domain: "OffscreenGlass", code: 2, userInfo: [NSLocalizedDescriptionKey: "Sampler failed"])
        }
        self.device = device
        self.queue = queue
        self.glass = try makePipe("fullscreen", "glass")
        self.label = try makePipe("labelVertex", "labelFragment")
        self.sampler = sampler
    }

    func texture(_ image: CGImage) -> MTLTexture? {
        let w = image.width, h = image.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: t)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return t
    }

    func labelTexture<V: View>(_ view: V, scale: CGFloat) -> (MTLTexture, CGSize)? {
        let r = ImageRenderer(content: view)
        r.scale = scale
        guard let cg = r.cgImage, let t = texture(cg) else { return nil }
        return (t, CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    func renderTile(scene: GlassScene, backdropImage: CGImage, pointSize: CGSize, scale: CGFloat, hasBack: Bool) -> CGImage? {
        let pw = Int(pointSize.width * scale)
        let ph = Int(pointSize.height * scale)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .shared
        let backTex: MTLTexture? = hasBack ? texture(backdropImage) : nil
        guard let target = device.makeTexture(descriptor: td),
              (!hasBack || backTex != nil),
              let cb = queue.makeCommandBuffer() else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return nil }

        let s = Float(scale)
        var bodies: [SIMD4<Float>] = scene.bodies.sorted { $0.group < $1.group }.flatMap { b in
            [SIMD4(Float(b.center.x) * s, Float(b.center.y) * s, Float(b.size.width / 2) * s, Float(b.size.height / 2) * s),
             SIMD4(Float(b.cornerRadius ?? min(b.size.width, b.size.height) / 2) * s, Float(b.group), 0, 0)]
        }
        let ripples: [SIMD4<Float>] = [.zero, .zero]
        var u = SIMD4(Float(pw), Float(ph), s, hasBack ? 1 : 0)
        var counts = SIMD4(Float(scene.bodies.count), 0, 12, scene.light ? 1 : 0)
        var backRect = SIMD4(Float(0), Float(0), Float(pw), Float(ph))
        if bodies.isEmpty { bodies = [.zero, .zero] }

        enc.setRenderPipelineState(glass)
        enc.setFragmentBytes(&u, length: 16, index: 0)
        enc.setFragmentBytes(bodies, length: bodies.count * 16, index: 1)
        enc.setFragmentBytes(ripples, length: ripples.count * 16, index: 2)
        enc.setFragmentBytes(&counts, length: 16, index: 3)
        enc.setFragmentBytes(&backRect, length: 16, index: 4)
        enc.setFragmentTexture(backTex, index: 0)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        enc.setRenderPipelineState(label)
        enc.setVertexBytes(&u, length: 16, index: 1)
        enc.setFragmentBytes(&u, length: 16, index: 1)
        enc.setFragmentBytes(bodies, length: bodies.count * 16, index: 3)
        enc.setFragmentBytes(&counts, length: 16, index: 4)
        enc.setFragmentBytes(&backRect, length: 16, index: 5)
        enc.setFragmentTexture(backTex, index: 1)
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
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: pw * ph * 4)
        target.getBytes(&bytes, bytesPerRow: pw * 4, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)

        let bgraInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let glassCG = CGImage(width: pw, height: ph, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pw * 4,
                                    space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bgraInfo),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }

        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(backdropImage, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.draw(glassCG, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        return ctx.makeImage()
    }
}

struct StyledInk: ViewModifier {
    let size: CGFloat
    let light: Bool
    let cfg: InkConfig
    func body(content: Content) -> some View {
        if light {
            let base = content
                .foregroundStyle(Color(red: cfg.colorR, green: cfg.colorG, blue: cfg.colorB).opacity(cfg.colorA))
                .shadow(color: Color(red: cfg.shadowR, green: cfg.shadowG, blue: cfg.shadowB).opacity(cfg.shadowA),
                        radius: size * cfg.shadowRadiusScale, y: cfg.shadowY)
            if cfg.shadow2A > 0.001 {
                base.shadow(color: Color(red: cfg.shadow2R, green: cfg.shadow2G, blue: cfg.shadow2B).opacity(cfg.shadow2A),
                            radius: size * cfg.shadow2RadiusScale, y: cfg.shadow2Y)
            } else {
                base
            }
        } else {
            content
                .foregroundStyle(.white)
                .shadow(color: Color(red: 1, green: 0.38, blue: 0.46).opacity(0.85), radius: size * 0.5)
                .shadow(color: Color(red: 1, green: 0.55, blue: 0.6).opacity(0.35), radius: size * 0.12)
        }
    }
}

@MainActor
func makeGlowing<V: View>(_ content: V, size: CGFloat, light: Bool, cfg: InkConfig) -> some View {
    content
        .font(.system(size: size, weight: .semibold))
        .modifier(StyledInk(size: size, light: light, cfg: cfg))
        .padding(size)
        .fixedSize()
}

@MainActor
func renderBackdrop(_ view: some View, pointSize: CGSize, scale: CGFloat) -> CGImage? {
    let r = ImageRenderer(content: view.frame(width: pointSize.width, height: pointSize.height).clipped())
    r.scale = scale
    return r.cgImage
}

struct DarkAppBackdrop: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 10, height: 10)
                Spacer()
                Text("kedaya.ai").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text("models.json").font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Color(red: 0.11, green: 0.11, blue: 0.12))

            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)

            HStack(spacing: 12) {
                Text("检测站 (chanshi)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.08, green: 0.62, blue: 0.48))
                    .frame(width: 16, height: 16)
                    .overlay(Text("B").font(.system(size: 10, weight: .bold)).foregroundStyle(.white))
                Text("Claude, GPT and DeepSeek API").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Color(red: 0.15, green: 0.15, blue: 0.16))

            VStack(alignment: .leading, spacing: 6) {
                Text("\"providers\": {").foregroundStyle(.white.opacity(0.85))
                Text("  \"kedaya_ai\": {").foregroundStyle(Color(red: 0.55, green: 0.82, blue: 1.0))
                Text("    \"baseUrl\": \"https://kedaya.ai/v1\",").foregroundStyle(.white.opacity(0.90))
                Text("    \"apiKey\": \"sk-live-94a8f...\"").foregroundStyle(Color(red: 0.62, green: 0.90, blue: 0.65))
            }
            .font(.system(size: 13, design: .monospaced))
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.05, green: 0.05, blue: 0.06))
        }
    }
}

struct LightAppBackdrop: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 10, height: 10)
                Spacer()
                Text("OpenLookAway — Notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.82))
                Spacer()
                Text("Edited today").font(.system(size: 11)).foregroundStyle(.black.opacity(0.42))
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Color(red: 0.94, green: 0.94, blue: 0.96))

            Rectangle().fill(.black.opacity(0.08)).frame(height: 1)

            HStack(spacing: 12) {
                Text("Inbox").font(.system(size: 12, weight: .medium)).foregroundStyle(.black.opacity(0.65))
                RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.16, green: 0.48, blue: 0.96))
                    .frame(width: 16, height: 16)
                    .overlay(Text("S").font(.system(size: 10, weight: .bold)).foregroundStyle(.white))
                Text("Design Review & Typography Notes").font(.system(size: 12, weight: .medium)).foregroundStyle(.black.opacity(0.8))
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Color(red: 0.97, green: 0.97, blue: 0.98))

            VStack(alignment: .leading, spacing: 6) {
                Text("Quarterly product review and schedule").foregroundStyle(.black.opacity(0.86))
                Text("Take a 20-second look away every 20 minutes.").foregroundStyle(.black.opacity(0.68))
                Text("https://openlookaway.app/docs/glass").foregroundStyle(Color(red: 0.10, green: 0.42, blue: 0.88))
                Text("Contrast target >= 4.5:1 on both dark and light windows.").foregroundStyle(.black.opacity(0.62))
            }
            .font(.system(size: 13))
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.99, green: 0.99, blue: 1.0))
        }
    }
}

struct WallpaperBackdrop: View {
    let image: NSImage?
    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [Color(red: 0.12, green: 0.35, blue: 0.72), Color(red: 0.45, green: 0.75, blue: 0.95), Color(red: 0.95, green: 0.65, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct SplitBackdrop: View {
    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color(red: 0.06, green: 0.07, blue: 0.09)
                VStack(alignment: .leading, spacing: 8) {
                    Text("DARK WINDOW").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.35))
                    Text("let theme = .dark").font(.system(size: 13, design: .monospaced)).foregroundStyle(Color(red: 0.45, green: 0.78, blue: 1.0))
                    Text("background: #0f1117").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
                    Text("border: rgba(255,255,255,0.1)").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.55))
                }.padding(14)
            }
            Rectangle().fill(Color(red: 0.95, green: 0.35, blue: 0.55)).frame(width: 4)
            ZStack(alignment: .topLeading) {
                Color(red: 0.97, green: 0.97, blue: 0.99)
                VStack(alignment: .leading, spacing: 8) {
                    Text("LIGHT WINDOW").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.black.opacity(0.35))
                    Text("let theme = .light").font(.system(size: 13, design: .monospaced)).foregroundStyle(Color(red: 0.12, green: 0.38, blue: 0.85))
                    Text("background: #f7f7fc").font(.system(size: 12, design: .monospaced)).foregroundStyle(.black.opacity(0.75))
                    Text("border: rgba(0,0,0,0.08)").font(.system(size: 12, design: .monospaced)).foregroundStyle(.black.opacity(0.55))
                }.padding(14)
            }
        }
    }
}

func extractLiveShader(from glassSwiftPath: String) throws -> String {
    let source = try String(contentsOfFile: glassSwiftPath, encoding: .utf8)
    let startMarker = "private static let shader = \"\"\"\n"
    let endMarker = "\n    \"\"\""
    guard let startRange = source.range(of: startMarker),
          let endRange = source.range(of: endMarker, range: startRange.upperBound..<source.endIndex) else {
        throw NSError(domain: "GlassPreview", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not locate shader string in \(glassSwiftPath)"])
    }
    let raw = String(source[startRange.upperBound..<endRange.lowerBound])
    return raw.split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : String($0) }
        .joined(separator: "\n") + "\n"
}

func savePNG(_ image: CGImage, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "PNG", code: 1)
    }
    try data.write(to: url)
}

@MainActor
func run() throws {
    let args = CommandLine.arguments
    func arg(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    guard let outPath = arg("--out") else {
        fputs("Usage: glass-preview --out <sheet.png> [--shader <glass.metal>] [--repo <root>] [--ink <ink.json>] [--wallpaper <img.jpg>] [--title <label>] [--mode light|dark] [--noback]\n", stderr)
        exit(2)
    }
    let repoRoot = arg("--repo") ?? FileManager.default.currentDirectoryPath
    let shaderSource: String
    let defaultTitle: String
    if let shaderPath = arg("--shader") {
        shaderSource = try String(contentsOfFile: shaderPath, encoding: .utf8)
        defaultTitle = URL(fileURLWithPath: shaderPath).deletingLastPathComponent().lastPathComponent
    } else {
        let livePath = URL(fileURLWithPath: repoRoot).appendingPathComponent("app/Sources/OpenLookAway/Glass/Glass.swift").path
        shaderSource = try extractLiveShader(from: livePath)
        defaultTitle = "Live Glass.swift"
    }

    let title = arg("--title") ?? defaultTitle
    let light = (arg("--mode") ?? "light") != "dark"
    let hasBack = !args.contains("--noback")
    var inkCfg = InkConfig()
    if let inkPath = arg("--ink"), let data = try? Data(contentsOf: URL(fileURLWithPath: inkPath)) {
        inkCfg = try JSONDecoder().decode(InkConfig.self, from: data)
    }
    let renderer = try OffscreenGlass(shaderSource: shaderSource)

    let scale: CGFloat = 2.0
    let tileSize = CGSize(width: 440, height: 150)

    let wallPath = arg("--wallpaper") ?? URL(fileURLWithPath: repoRoot).appendingPathComponent("site/assets/wall-blue.jpg").path
    let wallImg = NSImage(contentsOfFile: wallPath)

    let backdrops: [(String, CGImage)] = [
        ("Dark UI (IDE / Browser)", renderBackdrop(DarkAppBackdrop(), pointSize: tileSize, scale: scale)!),
        ("Light UI (Bright Window)", renderBackdrop(LightAppBackdrop(), pointSize: tileSize, scale: scale)!),
        ("Color Wallpaper (wall-blue)", renderBackdrop(WallpaperBackdrop(image: wallImg), pointSize: tileSize, scale: scale)!),
        ("Split Dark / Light Edge", renderBackdrop(SplitBackdrop(), pointSize: tileSize, scale: scale)!)
    ]

    func makeHeadsUpScene() -> GlassScene {
        var s = GlassScene(light: light)
        let h: CGFloat = 52
        let gap: CGFloat = 10
        let mainLbl = renderer.labelTexture(makeGlowing(Text("17:43").monospacedDigit(), size: h * 0.34, light: light, cfg: inkCfg), scale: scale)!
        let pillW = mainLbl.1.width + h * (0.92 - 2 * 0.34)
        let totalW = pillW + 3 * (gap + h)
        let startX = (tileSize.width - totalW) / 2 + pillW / 2
        let cy = tileSize.height / 2 + 2
        s.bodies.append(GlassBody(center: CGPoint(x: startX, y: cy), size: CGSize(width: pillW, height: h), group: 1))
        s.labels.append(GlassLabel(texture: mainLbl.0, center: CGPoint(x: startX, y: cy), size: mainLbl.1))
        var bx = startX + pillW / 2 - h / 2
        for txt in ["+1", "+5", "+15"] {
            bx += gap + h
            let bl = renderer.labelTexture(makeGlowing(Text(txt), size: h * 0.30, light: light, cfg: inkCfg), scale: scale)!
            s.bodies.append(GlassBody(center: CGPoint(x: bx, y: cy), size: CGSize(width: h, height: h), group: 1))
            s.labels.append(GlassLabel(texture: bl.0, center: CGPoint(x: bx, y: cy), size: bl.1))
        }
        return s
    }

    func makeReminderScene() -> GlassScene {
        var s = GlassScene(light: light)
        let h: CGFloat = 64
        let gap: CGFloat = h * 0.2
        let titleLbl = renderer.labelTexture(
            makeGlowing(HStack(spacing: h * 0.18) { Image(systemName: "drop.fill"); Text("Drink water").lineLimit(1) },
                        size: h * 0.30, light: light, cfg: inkCfg),
            scale: scale
        )!
        let checkLbl = renderer.labelTexture(
            makeGlowing(Image(systemName: "checkmark"), size: h * 0.34, light: light, cfg: inkCfg),
            scale: scale
        )!
        let pillW = titleLbl.1.width + h * (0.92 - 2 * 0.30)
        let totalW = pillW + gap + h
        let pillX = (tileSize.width - totalW) / 2 + pillW / 2
        let checkX = pillX + pillW / 2 - h / 2 + gap + h
        let cy = tileSize.height / 2 + 2
        s.bodies.append(GlassBody(center: CGPoint(x: pillX, y: cy), size: CGSize(width: pillW, height: h), group: 2))
        s.labels.append(GlassLabel(texture: titleLbl.0, center: CGPoint(x: pillX, y: cy), size: titleLbl.1))
        s.bodies.append(GlassBody(center: CGPoint(x: checkX, y: cy), size: CGSize(width: h, height: h), group: 2))
        s.labels.append(GlassLabel(texture: checkLbl.0, center: CGPoint(x: checkX, y: cy), size: checkLbl.1))
        return s
    }

    let sceneA = makeHeadsUpScene()
    let sceneB = makeReminderScene()

    var tilesA: [(String, CGImage)] = []
    var tilesB: [(String, CGImage)] = []
    for (name, bg) in backdrops {
        let imgA = renderer.renderTile(scene: sceneA, backdropImage: bg, pointSize: tileSize, scale: scale, hasBack: hasBack)!
        let imgB = renderer.renderTile(scene: sceneB, backdropImage: bg, pointSize: tileSize, scale: scale, hasBack: hasBack)!
        tilesA.append((name, imgA))
        tilesB.append((name, imgB))
    }

    let sheet = VStack(alignment: .leading, spacing: 14) {
        HStack {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
            Spacer()
            Text(light ? (hasBack ? "Light Mode (Refracted)" : "Light Mode (No Backdrop)") : "Dark Mode Reference")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(.horizontal, 6)

        ForEach(0..<backdrops.count, id: \.self) { i in
            VStack(alignment: .leading, spacing: 5) {
                Text(backdrops[i].0)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                HStack(spacing: 12) {
                    Image(nsImage: NSImage(cgImage: tilesA[i].1, size: tileSize))
                        .resizable()
                        .frame(width: tileSize.width, height: tileSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.14), lineWidth: 1))
                    Image(nsImage: NSImage(cgImage: tilesB[i].1, size: tileSize))
                        .resizable()
                        .frame(width: tileSize.width, height: tileSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.14), lineWidth: 1))
                }
            }
        }
    }
    .padding(18)
    .background(Color(red: 0.09, green: 0.09, blue: 0.11))

    let r = ImageRenderer(content: sheet)
    r.scale = scale
    guard let sheetCG = r.cgImage else {
        throw NSError(domain: "Sheet", code: 1)
    }
    try savePNG(sheetCG, to: outPath)
    print("Rendered \(outPath) (\(sheetCG.width)x\(sheetCG.height))")
}

try MainActor.assumeIsolated { try run() }
