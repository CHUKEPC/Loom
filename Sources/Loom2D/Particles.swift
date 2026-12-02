import AppKit
import Metal
import QuartzCore
import LoomUI

struct P2ParticleInstance {
    var px: Float, py: Float
    var axx: Float, axy: Float
    var ayx: Float, ayy: Float
    var color: UInt32
    var shape: UInt32
}

final class P2Particles {
    private(set) var count = 0
    private(set) var capacity = 0
    var px = P2Buffer<Float>(capacity: 4), py = P2Buffer<Float>(capacity: 4)
    var vx = P2Buffer<Float>(capacity: 4), vy = P2Buffer<Float>(capacity: 4)
    var angle = P2Buffer<Float>(capacity: 4), spin = P2Buffer<Float>(capacity: 4)
    var phase = P2Buffer<Float>(capacity: 4), flipSpeed = P2Buffer<Float>(capacity: 4)
    var life = P2Buffer<Float>(capacity: 4), maxLife = P2Buffer<Float>(capacity: 4)
    var halfW = P2Buffer<Float>(capacity: 4), halfH = P2Buffer<Float>(capacity: 4)
    var color = P2Buffer<UInt32>(capacity: 4), shape = P2Buffer<UInt32>(capacity: 4)
    let limit: Int

    static let palette: [UInt32] = [0xFF3B30, 0xFF9500, 0xFFCC00, 0x34C759, 0x007AFF, 0xAF52DE, 0xFF2D55, 0x5AC8FA]

    init(limit: Int) {
        self.limit = limit
    }

    deinit {
        for b in [px, py, vx, vy, angle, spin, phase, flipSpeed, life, maxLife, halfW, halfH] { b.free() }
        color.free(); shape.free()
    }

    private func reserve(_ n: Int) {
        guard n > capacity else { return }
        let c = max(n, capacity * 2, 64)
        for k in 0..<12 {
            switch k {
            case 0: px.reserve(c)
            case 1: py.reserve(c)
            case 2: vx.reserve(c)
            case 3: vy.reserve(c)
            case 4: angle.reserve(c)
            case 5: spin.reserve(c)
            case 6: phase.reserve(c)
            case 7: flipSpeed.reserve(c)
            case 8: life.reserve(c)
            case 9: maxLife.reserve(c)
            case 10: halfW.reserve(c)
            default: halfH.reserve(c)
            }
        }
        color.reserve(c)
        shape.reserve(c)
        capacity = c
    }

    func spawn(_ n: Int, colors: [UInt32], random: () -> Float, _ make: (Int) -> (x: Float, y: Float, vx: Float, vy: Float)) {
        let n = min(n, limit - count)
        guard n > 0 else { return }
        reserve(count + n)
        let palette = colors.isEmpty ? P2Particles.palette : colors
        for k in 0..<n {
            let i = count + k
            let s = make(k)
            px[i] = s.x; py[i] = s.y
            vx[i] = s.vx; vy[i] = s.vy
            angle[i] = random() * 2 * .pi
            spin[i] = (random() - 0.5) * 16
            phase[i] = random() * 2 * .pi
            flipSpeed[i] = 6 + random() * 10
            let l = 2.4 + random() * 1.6
            life[i] = l; maxLife[i] = l
            let kind = UInt32(random() * 3) % 3
            shape[i] = kind == 2 ? 1 : 0
            let size = 4 + random() * 4
            halfW[i] = kind == 1 ? size * 0.35 : size * 0.6
            halfH[i] = kind == 2 ? size * 0.5 : size
            let rgb = palette[Int(random() * Float(palette.count)) % palette.count]
            color[i] = (rgb >> 16 & 0xFF) | (rgb & 0xFF00) | (rgb & 0xFF) << 16 | 0xFF00_0000
        }
        count += n
    }

    func step(_ dt: Float, gravity: V2, floor: Float?) {
        let drag: Float = 2.6
        let damp = 1 / (1 + drag * dt)
        var i = 0
        while i < count {
            life[i] -= dt
            if life[i] <= 0 {
                remove(i)
                continue
            }
            phase[i] += flipSpeed[i] * dt
            let sway = sin(phase[i] * 0.5) * 120
            vx[i] = (vx[i] + gravity.x * dt) * damp + sway * dt
            vy[i] = (vy[i] + gravity.y * dt) * damp
            px[i] += vx[i] * dt
            py[i] += vy[i] * dt
            angle[i] += spin[i] * dt
            if let f = floor, py[i] > f - halfH[i] {
                py[i] = f - halfH[i]
                vy[i] = -abs(vy[i]) * 0.15
                vx[i] *= 0.5
                spin[i] *= 0.5
                flipSpeed[i] *= 0.6
            }
            i += 1
        }
    }

    private func remove(_ i: Int) {
        let last = count - 1
        if i != last {
            px[i] = px[last]; py[i] = py[last]; vx[i] = vx[last]; vy[i] = vy[last]
            angle[i] = angle[last]; spin[i] = spin[last]; phase[i] = phase[last]; flipSpeed[i] = flipSpeed[last]
            life[i] = life[last]; maxLife[i] = maxLife[last]; halfW[i] = halfW[last]; halfH[i] = halfH[last]
            color[i] = color[last]; shape[i] = shape[last]
        }
        count -= 1
    }

    func clear() { count = 0 }

    @inline(__always) func instance(_ i: Int) -> P2ParticleInstance {
        let c = cos(angle[i]), s = sin(angle[i])
        let flip = cos(phase[i])
        let fade = min(1, life[i] / 0.6)
        let alpha = UInt32(max(0, min(255, fade * 255)))
        let rgb = color[i] & 0x00FF_FFFF
        let r = Float(rgb & 0xFF) * fade, g = Float(rgb >> 8 & 0xFF) * fade, b = Float(rgb >> 16 & 0xFF) * fade
        let premultiplied = UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | alpha << 24
        return P2ParticleInstance(px: px[i], py: py[i], axx: c * halfW[i], axy: s * halfW[i], ayx: -s * halfH[i] * flip, ayy: c * halfH[i] * flip, color: premultiplied, shape: shape[i])
    }
}

protocol P2ParticleRenderer: AnyObject {
    var layer: CALayer { get }
    var drawableWaitMs: Double { get }
    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat)
}

final class P2MetalParticleRenderer: P2ParticleRenderer {
    static let textureMemoryCap = 24 << 20
    static let framesInFlight = 3

    struct Shared {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }

    static var sharedState: Shared?
    static var failed = false

    static func shared() -> Shared? {
        if let s = sharedState { return s }
        if failed { return nil }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shaderSource, options: nil),
              let vertex = library.makeFunction(name: "loom2dParticleVertex"), let fragment = library.makeFunction(name: "loom2dParticleFragment") else {
            failed = true
            return nil
        }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else {
            failed = true
            return nil
        }
        let s = Shared(device: device, queue: queue, pipeline: pipeline)
        sharedState = s
        return s
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct Instance { float2 pos; float2 ax; float2 ay; uint color; uint shape; };
    struct VOut { float4 position [[position]]; float2 uv; float4 color; uint shape [[flat]]; };
    vertex VOut loom2dParticleVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device Instance *instances [[buffer(0)]], constant float2 &viewport [[buffer(1)]]) {
        Instance i = instances[iid];
        float2 c = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
        float2 p = i.pos + i.ax * c.x + i.ay * c.y;
        VOut o;
        o.position = float4(p.x / viewport.x * 2.0 - 1.0, 1.0 - p.y / viewport.y * 2.0, 0.0, 1.0);
        o.uv = c;
        o.color = unpack_unorm4x8_to_float(i.color);
        o.shape = i.shape;
        return o;
    }
    fragment float4 loom2dParticleFragment(VOut in [[stage_in]]) {
        float d = in.shape == 1 ? length(in.uv) : max(abs(in.uv.x), abs(in.uv.y));
        float w = max(fwidth(d), 0.001);
        float a = 1.0 - smoothstep(1.0 - w, 1.0, d);
        return in.color * a;
    }
    """

    let shared: Shared
    let metalLayer = CAMetalLayer()
    var layer: CALayer { metalLayer }
    var buffers: [MTLBuffer] = []
    var bufferCapacity = 0
    var frame = 0
    var drawableWaitMs: Double = 0
    let inFlight = DispatchSemaphore(value: P2MetalParticleRenderer.framesInFlight)

    init?() {
        guard let s = P2MetalParticleRenderer.shared() else { return nil }
        shared = s
        metalLayer.device = s.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        if #available(macOS 10.13.2, *) { metalLayer.maximumDrawableCount = P2MetalParticleRenderer.framesInFlight }
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.zPosition = 1000
    }

    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat) {
        drawableWaitMs = 0
        guard (1...16_384).contains(size.width), (1...16_384).contains(size.height) else { return }
        var s = scale.isFinite ? min(max(1, scale), 8) : 1
        let perScale = Double(size.width * size.height) * 4 * Double(P2MetalParticleRenderer.framesInFlight)
        if perScale * Double(s * s) > Double(P2MetalParticleRenderer.textureMemoryCap) {
            s = max(0.5, CGFloat((Double(P2MetalParticleRenderer.textureMemoryCap) / perScale).squareRoot()))
        }
        let drawable = CGSize(width: min(16_384, max(1, floor(size.width * s))),
                              height: min(16_384, max(1, floor(size.height * s))))
        if metalLayer.contentsScale != s { metalLayer.contentsScale = s }
        if metalLayer.drawableSize != drawable { metalLayer.drawableSize = drawable }
        let n = particles.count
        if n > bufferCapacity {
            let c = max(n, bufferCapacity * 2, 256)
            buffers = (0..<P2MetalParticleRenderer.framesInFlight).compactMap { _ in shared.device.makeBuffer(length: c * MemoryLayout<P2ParticleInstance>.stride, options: .storageModeShared) }
            guard buffers.count == P2MetalParticleRenderer.framesInFlight else { buffers = []; bufferCapacity = 0; return }
            bufferCapacity = c
        }
        guard inFlight.wait(timeout: .now()) == .success else { return }
        let waitStart = DispatchTime.now().uptimeNanoseconds
        let next = metalLayer.nextDrawable()
        drawableWaitMs = Double(DispatchTime.now().uptimeNanoseconds - waitStart) / 1e6
        guard let target = next, let commands = shared.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        if n > 0, let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            let buffer = buffers[frame % buffers.count]
            frame += 1
            let out = buffer.contents().bindMemory(to: P2ParticleInstance.self, capacity: n)
            for i in 0..<n { out[i] = particles.instance(i) }
            var viewport = SIMD2<Float>(Float(size.width), Float(size.height))
            encoder.setRenderPipelineState(shared.pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&viewport, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
            encoder.endEncoding()
        } else if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            encoder.endEncoding()
        }
        let semaphore = inFlight
        commands.addCompletedHandler { _ in semaphore.signal() }
        commands.present(target)
        commands.commit()
    }
}

final class P2LayerParticleRenderer: P2ParticleRenderer {
    static let maxLayers = 300
    let layer = CALayer()
    let drawableWaitMs: Double = 0
    private struct LayerSlot {
        let layer: CALayer
        var shownColor: UInt32?
    }

    private var pool: [LayerSlot] = []

    init() {
        layer.zPosition = 1000
    }

    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat) {
        let n = min(particles.count, P2LayerParticleRenderer.maxLayers)
        while pool.count < n {
            let l = CALayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "backgroundColor": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
            layer.addSublayer(l)
            pool.append(LayerSlot(layer: l))
        }
        for i in 0..<pool.count {
            let l = pool[i].layer
            guard i < n else {
                l.isHidden = true
                continue
            }
            let p = particles.instance(i)
            let hw = CGFloat(hypot(p.axx, p.axy)), hh = CGFloat(hypot(p.ayx, p.ayy))
            l.isHidden = false
            l.bounds = CGRect(x: 0, y: 0, width: hw * 2, height: max(hh * 2, 0.5))
            l.position = CGPoint(x: CGFloat(p.px), y: CGFloat(p.py))
            l.transform = CATransform3DMakeRotation(CGFloat(atan2(p.axy, p.axx)), 0, 0, 1)
            l.cornerRadius = particles.shape[i] == 1 ? hw : 0
            if pool[i].shownColor != p.color {
                let a = CGFloat(p.color >> 24) / 255
                let scale: CGFloat = a > 0 ? 1 / (a * 255) : 0
                l.backgroundColor = CGColor.loomSRGB(red: CGFloat(p.color & 0xFF) * scale, green: CGFloat(p.color >> 8 & 0xFF) * scale, blue: CGFloat(p.color >> 16 & 0xFF) * scale, alpha: a)
                pool[i].shownColor = p.color
            }
        }
    }
}
