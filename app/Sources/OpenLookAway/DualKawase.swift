import CoreImage
import Metal

/// Equal-axis extension of Bjørge's dual filter, following Aras Pranckevičius's
/// radius mapping and sampling grids: github.com/aras-p/blur-playground/blob/main/js/dual-kawase.js
final class DualKawase {
    private let queue: MTLCommandQueue
    private let down, up: MTLComputePipelineState
    let context: CIContext
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    // The pyramid for the render in progress. The caller serializes access and calls `purge()` when done with it.
    private var textures: [Int: MTLTexture] = [:]
    private var size = CGSize.zero

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil),
              let d = library.makeFunction(name: "downsample"), let u = library.makeFunction(name: "reconstruct"),
              let down = try? device.makeComputePipelineState(function: d),
              let up = try? device.makeComputePipelineState(function: u) else { return nil }
        self.queue = queue
        self.down = down
        self.up = up
        context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
    }

    /// Frees the pyramid, over 130 MB in half floats on a Retina screen. Renders are minutes apart.
    func purge() {
        textures.removeAll()
        size = .zero
        context.clearCaches()
    }

    private func texture(_ slot: Int, _ width: Int, _ height: Int) -> MTLTexture? {
        if let texture = textures[slot] { return texture }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width,
                                                            height: height, mipmapped: false)
        desc.storageMode = .private
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        let texture = queue.device.makeTexture(descriptor: desc)
        textures[slot] = texture
        return texture
    }

    func filter(_ image: CIImage, radius: Double) -> CIImage? {
        let extent = image.extent
        if size != extent.size {
            textures.removeAll()
            size = extent.size
        }
        let width = Int(size.width), height = Int(size.height)
        guard let original = texture(0, width, height), let command = queue.makeCommandBuffer() else { return nil }
        context.render(image, to: original, commandBuffer: command, bounds: extent, colorSpace: linear)
        func pass(_ pipeline: MTLComputePipelineState, _ source: MTLTexture, _ destination: MTLTexture,
                  blendWith base: MTLTexture? = nil, fraction: Float = 1) -> Bool {
            guard let enc = command.makeComputeCommandEncoder() else { return false }
            enc.setComputePipelineState(pipeline)
            enc.setTexture(source, index: 0)
            enc.setTexture(destination, index: 1)
            if pipeline === up {
                var f = fraction
                enc.setTexture(base ?? source, index: 2)
                enc.setBytes(&f, length: MemoryLayout<Float>.size, index: 0)
            }
            enc.dispatchThreadgroups(MTLSize(width: (destination.width + 7)/8, height: (destination.height + 7)/8, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.endEncoding()
            return true
        }

        // Endpoints are radii 0, 6, 12, 24, ... . Mix at the deepest common level.
        var lower = 0.0, upper = 6.0, depth = 1
        while radius > upper {
            lower = upper
            upper *= 2
            depth += 1
        }
        let t = (radius - lower) / (upper - lower)
        let fraction = Float(t * (2 + t) / 3)
        var current = original
        var pyramid = [original]
        for level in 1...depth {
            guard let next = texture(level, max(1, width >> level), max(1, height >> level)),
                  pass(down, current, next) else { return nil }
            pyramid.append(next)
            current = next
        }
        for level in (0..<depth).reversed() {
            let base = pyramid[level]
            guard let next = texture(-level-1, base.width, base.height),
                  pass(up, current, next, blendWith: base, fraction: level == depth-1 ? fraction : 1)
            else { return nil }
            current = next
        }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        return CIImage(mtlTexture: current, options: [.colorSpace: linear])
    }

    // Embedded so SwiftPM executables and the standalone app ship the same kernels.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler bilinear(coord::normalized, address::clamp_to_edge, filter::linear);
    kernel void downsample(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        if (p.x >= dst.get_width() || p.y >= dst.get_height()) return;
        float2 size(dst.get_width(), dst.get_height());
        float2 uv = (float2(p) + 0.5) / size, d = 0.5 / size;
        float2 e(d.x, -d.y);
        float4 sum = 4 * src.sample(bilinear, uv) + src.sample(bilinear, uv+d) + src.sample(bilinear, uv-d)
                   + src.sample(bilinear, uv+e) + src.sample(bilinear, uv-e);
        dst.write(sum / 8, p);
    }
    kernel void reconstruct(texture2d<float, access::sample> src [[texture(0)]],
                            texture2d<float, access::write> dst [[texture(1)]],
                            texture2d<float, access::read> base [[texture(2)]],
                            constant float &fraction [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        if (p.x >= dst.get_width() || p.y >= dst.get_height()) return;
        float2 uv = (float2(p)+0.5) / float2(dst.get_width(), dst.get_height());
        float2 step = 1.0 / float2(src.get_width(), src.get_height());
        float2 x(step.x, 0), y(0, step.y), d = step * 0.5, e(d.x, -d.y);
        float4 axial = src.sample(bilinear, uv+x) + src.sample(bilinear, uv-x)
                     + src.sample(bilinear, uv+y) + src.sample(bilinear, uv-y);
        float4 diag = src.sample(bilinear, uv+d) + src.sample(bilinear, uv-d)
                    + src.sample(bilinear, uv+e) + src.sample(bilinear, uv-e);
        float4 blurred = (axial + 2 * diag) / 12;
        dst.write(fraction == 1 ? blurred : mix(base.read(p), blurred, fraction), p);
    }
    """
}
