import AppKit
import Metal
import QuartzCore
import LoomCore

public final class LoomShaders {
    static var live = 0
    private static var refreshScheduled = false
    public static var ignoresVisibility = false
    public static var allowsDocumentPrograms = true
    public internal(set) static var drawCount = 0
    private static var instance: LoomShaders?
    private static var pendingBundles: [Bundle] = []

    static var shared: LoomShaders {
        if let s = instance { return s }
        let s = LoomShaders()
        instance = s
        return s
    }

    let device: MTLDevice?
    let queue: MTLCommandQueue?
    private var libraries: [MTLLibrary] = []
    private var loaded: Set<String> = []
    private var vertex: MTLFunction?
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var missing: Set<String> = []
    private var documentLibraries: [Int: MTLLibrary] = [:] {
        didSet { if documentLibraries.count > LoomShaders.maxDocumentLibraries { evict() } }
    }
    private var libraryOrder: [Int] = []
    static let maxDocumentLibraries = 16
    private var compiling: [Int: [() -> Void]] = [:]
    private(set) var failures: [Int: String] = [:]
    var tripped: Set<String> = []
    private(set) lazy var placeholder: MTLTexture? = {
        guard let device = device else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        return device.makeTexture(descriptor: d)
    }()
    let states = LoomShaderSet()

    private init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        if let bundle = LoomShaders.builtinBundle() { load(bundle) }
        vertex = libraries.lazy.compactMap { $0.makeFunction(name: "loom_shader_vertex") }.first
        for b in LoomShaders.pendingBundles { load(b) }
        LoomShaders.pendingBundles = []
    }

    public static var isAvailable: Bool { shared.device != nil && shared.vertex != nil }

    public static func register(bundle: Bundle) {
        if let s = instance { s.load(bundle) } else { pendingBundles.append(bundle) }
    }

    private func load(_ bundle: Bundle) {
        guard let device = device, !loaded.contains(bundle.bundlePath) else { return }
        loaded.insert(bundle.bundlePath)
        if let library = try? device.makeDefaultLibrary(bundle: bundle) {
            libraries.insert(library, at: 0)
            missing.removeAll()
        }
    }

    static func builtinBundle() -> Bundle? {
        let name = "Loom_LoomUI.bundle"
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent(name)) }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(name))
        let own = Bundle(for: LoomShaders.self)
        if let r = own.resourceURL { candidates.append(r.appendingPathComponent(name)) }
        candidates.append(own.bundleURL.deletingLastPathComponent().appendingPathComponent(name))
        if let exe = Bundle.main.executableURL { candidates.append(exe.deletingLastPathComponent().appendingPathComponent(name)) }
        for url in candidates {
            if let b = Bundle(url: url) { return b }
        }
        return nil
    }

    static func library(for meta: LoomRecord, shaders: [LoomShaderInfo], ready: @escaping () -> Void) -> Int? {
        guard allowsDocumentPrograms else { return nil }
        let s = shared
        guard let device = s.device else { return nil }
        let program = LoomShaderCode.program(shaders)
        var h = Hasher()
        h.combine(program)
        let key = h.finalize()
        if s.documentLibraries[key] != nil {
            s.libraryOrder.removeAll { $0 == key }
            s.libraryOrder.append(key)
            return key
        }
        if s.failures[key] != nil { return key }
        s.libraryOrder.append(key)
        if s.compiling[key] != nil {
            s.compiling[key]?.append(ready)
            return key
        }
        if let encoded = meta["shaderLibrary"]?.text, let data = Data(base64Encoded: encoded) {
            let dispatch = data.withUnsafeBytes { DispatchData(bytes: $0) }
            if let library = try? device.makeLibrary(data: dispatch as __DispatchData) {
                s.documentLibraries[key] = library
                return key
            }
        }
        s.compiling[key] = [ready]
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        device.makeLibrary(source: program, options: options) { library, error in
            DispatchQueue.main.async {
                let s = LoomShaders.shared
                if let library { s.documentLibraries[key] = library } else { s.failures[key] = error?.localizedDescription ?? "compile failed" }
                let waiting = s.compiling.removeValue(forKey: key) ?? []
                if library != nil { waiting.forEach { $0() } }
            }
        }
        return key
    }

    private func evict() {
        while documentLibraries.count > LoomShaders.maxDocumentLibraries, let oldest = libraryOrder.first {
            libraryOrder.removeFirst()
            guard documentLibraries[oldest] != nil else { continue }
            documentLibraries[oldest] = nil
            let prefix = "\(oldest):"
            pipelines = pipelines.filter { !$0.key.hasPrefix(prefix) }
            missing = missing.filter { !$0.hasPrefix(prefix) }
        }
    }

    public static func compileError(_ document: Document, file: String = "screen.loom") -> (message: String, line: Int, column: Int)? {
        let shaders = LoomShaderCode.shaders(in: document.meta)
        guard allowsDocumentPrograms, !shaders.isEmpty, let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            _ = try device.makeLibrary(source: LoomShaderCode.program(shaders, file: file), options: nil)
            return nil
        } catch {
            let log = "\(error)"
            if let e = LoomShaderCode.firstError(log, file: file) { return ("Metal: " + e.message, e.line, e.column) }
            return ("Metal: " + String(log.prefix(400)), shaders[0].line, 1)
        }
    }

    func pipeline(_ name: String, library key: Int? = nil) -> MTLRenderPipelineState? {
        let cacheKey = key.map { "\($0):\(name)" } ?? name
        if let p = pipelines[cacheKey] { return p }
        guard !missing.contains(cacheKey), let device = device, let vertex = vertex else { return nil }
        if key != nil, documentLibraries[key!] == nil { return nil }
        let own = key.flatMap { documentLibraries[$0]?.makeFunction(name: name) }
        if key != nil && own == nil { return pipeline(name, library: nil) }
        let fragment = own ?? libraries.lazy.compactMap { $0.makeFunction(name: name) ?? $0.makeFunction(name: "loom_" + name) }.first
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard fragment != nil, let p = try? device.makeRenderPipelineState(descriptor: d) else {
            missing.insert(cacheKey)
            return nil
        }
        pipelines[cacheKey] = p
        return p
    }

    func makeTexture(width: Int, height: Int, renderTarget: Bool = false) -> MTLTexture? {
        guard let device = device else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = renderTarget ? [.shaderRead, .renderTarget] : .shaderRead
        d.storageMode = device.loomUnifiedMemory ? .shared : .managed
        return device.makeTexture(descriptor: d)
    }

    static func readBack(_ texture: MTLTexture?) -> CGImage? {
        guard let t = texture, let queue = shared.queue, let buffer = queue.makeCommandBuffer() else { return nil }
        if t.storageMode == .managed, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: t)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard let ctx = LoomShaderState.context(t.width, t.height), let data = ctx.data else { return nil }
        t.getBytes(data, bytesPerRow: ctx.bytesPerRow, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return ctx.makeImage()
    }

    static func refresh() {
        guard let s = instance else { return }
        autoreleasepool {
            for state in s.states.all { state.refresh() }
        }
    }

    private static var captureScheduled = false

    static func scheduleCaptures() {
        guard !captureScheduled else { return }
        captureScheduled = true
        DispatchQueue.main.async {
            captureScheduled = false
            guard let s = instance else { return }
            autoreleasepool {
                let states = s.states.all
                for state in states { state.prepareCapture() }
                CATransaction.flush()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for state in states { state.captureIfNeeded() }
                CATransaction.commit()
            }
        }
    }

    static func contentsChanged() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async {
            refreshScheduled = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            refresh()
            CATransaction.commit()
        }
    }

    public static func renderImage(_ name: String, content: CGImage?, size: CGSize, scale: CGFloat, args: [Value] = [], time: Double = 0, theme: LoomTheme = .light, library: Int? = nil) -> CGImage? {
        let s = shared
        guard let device = s.device, let queue = s.queue, let pipeline = s.pipeline(name, library: library) else { return nil }
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = device.loomUnifiedMemory ? .shared : .managed
        guard let target = device.makeTexture(descriptor: d) else { return nil }
        var input: MTLTexture? = nil
        if let content = content, let ctx = LoomShaderState.context(pw, ph) {
            ctx.draw(content, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            input = s.makeTexture(width: pw, height: ph)
            if let data = ctx.data { input?.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow) }
        }
        var uniforms = LoomShaderState.uniforms(size: size, scale: scale, time: Float(time), args: LoomShaderState.pack(args, theme: theme))
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        encoder.setFragmentTexture(input ?? s.placeholder, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        if !device.loomUnifiedMemory, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard let ctx = LoomShaderState.context(pw, ph), let data = ctx.data else { return nil }
        target.getBytes(data, bytesPerRow: ctx.bytesPerRow, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)
        return ctx.makeImage()
    }
}

final class LoomShaderSet {
    private struct Entry {
        weak var state: LoomShaderState?
    }
    private var entries: [ObjectIdentifier: Entry] = [:]

    func add(_ s: LoomShaderState) { entries[ObjectIdentifier(s)] = Entry(state: s) }

    func remove(_ s: LoomShaderState) { entries[ObjectIdentifier(s)] = nil }

    var all: [LoomShaderState] {
        entries = entries.filter { $0.value.state != nil }
        return entries.values.compactMap { $0.state }
    }

    var isEmpty: Bool { all.isEmpty }
}

final class LoomShaderMetalLayer: CAMetalLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomShaderSource: CALayer {
    weak var owner: LoomLayer?
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomShaderState {
    let source = LoomShaderSource()
    private let canvas = LoomShaderSource()
    private var renderer: CARenderer?
    let metal = LoomShaderMetalLayer()
    weak var owner: LoomLayer?
    var name = ""
    var library: Int?
    var budget: Double = 0.008
    private var overBudget = 0
    var args: [Float] = Array(repeating: 0, count: 32)
    var fill = false
    var animated = false
    var contents: Any?
    var background: CGColor?
    var borderWidth: CGFloat = 0
    private var texture: MTLTexture?
    private var signature: Int?
    private var drawnSize = CGSize.zero
    private var needsDraw = true
    private var dynamic = false
    private var needsCapture = false
    var holdsTexture: Bool { texture != nil }
    private let start = CACurrentMediaTime()
    private var pausedAt: Double?
    private var offset: Double = 0

    init(owner: LoomLayer) {
        self.owner = owner
        source.owner = owner
        source.anchorPoint = .zero
        canvas.anchorPoint = .zero
        canvas.isGeometryFlipped = false
        source.isGeometryFlipped = true
        metal.anchorPoint = .zero
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = true
        metal.presentsWithTransaction = true
        if #available(macOS 10.13.2, *) { metal.maximumDrawableCount = 2 }
        metal.colorspace = LoomRasterSpace.sRGB
        metal.device = LoomShaders.shared.device
        metal.isHidden = true
        LoomShaders.live += 1
        LoomShaders.shared.states.add(self)
    }

    deinit {
        LoomShaders.live -= 1
        LoomShaders.shared.states.remove(self)
        LoomShaderTicker.shared.remove(self)
    }

    static func context(_ w: Int, _ h: Int) -> CGContext? {
        LoomRasterSpace.context(width: w, height: h)
    }

    static func pack(_ values: [Value], theme: LoomTheme, space: CGColorSpace = LoomRasterSpace.sRGB) -> [Float] {
        var out = [Float](repeating: 0, count: 32)
        for (i, v) in values.prefix(8).enumerated() {
            switch v {
            case .int, .double, .bool:
                out[i * 4] = Float(v.asDouble ?? 0)
            case let .list(items):
                for (j, item) in items.prefix(4).enumerated() { out[i * 4 + j] = Float(item.asDouble ?? 0) }
            case .string:
                let c = theme.color(ColorRef(v), default: "clear")
                let srgb = c.converted(to: space, intent: .defaultIntent, options: nil) ?? c
                let comps = srgb.components ?? []
                if comps.count >= 4 {
                    for j in 0..<4 { out[i * 4 + j] = Float(comps[j]) }
                } else if comps.count == 2 {
                    out[i * 4] = Float(comps[0]); out[i * 4 + 1] = Float(comps[0]); out[i * 4 + 2] = Float(comps[0]); out[i * 4 + 3] = Float(comps[1])
                }
            default:
                break
            }
        }
        return out
    }

    static func uniforms(size: CGSize, scale: CGFloat, time: Float, args: [Float]) -> [Float] {
        [Float(size.width), Float(size.height), time, Float(scale)] + args
    }

    static func name(of v: Value) -> String {
        if case let .record(r) = v { return r["value"]?.text ?? "" }
        return v.text
    }

    func recordGPUTime(_ seconds: Double) {
        guard seconds > 0 else { return }
        if seconds > budget { overBudget += 1 } else { overBudget = 0 }
        guard overBudget >= 3, let owner else { return }
        LoomShaders.shared.tripped.insert(trippedKey)
        owner.endShading()
    }

    var trippedKey: String { "\(library ?? 0):\(name)" }

    func update(_ v: Value, theme: LoomTheme, bounded: Bool = false) {
        var name = ""
        var values: [Value] = []
        var animated = false
        var fill = false
        switch v {
        case let .string(s): name = s
        case let .record(r):
            name = r["value"]?.text ?? ""
            values = r["args"]?.asList ?? []
            animated = r["animated"]?.isTruthy ?? false
            fill = r["fill"]?.isTruthy ?? false
        default: break
        }
        var packed = LoomShaderState.pack(values, theme: theme, space: fill ? LoomRasterSpace.sRGB : displaySpace)
        if bounded {
            let m = LoomShaderCode.maxUntrustedArgument
            packed = packed.map { $0.isFinite ? max(-m, min(m, $0)) : 0 }
        }
        if name != self.name || packed != args || fill != self.fill {
            if draws > 0 { dynamic = true }
            self.name = name
            self.args = packed
            if fill != self.fill { signature = nil }
            self.fill = fill
            needsDraw = true
        }
        if animated != self.animated {
            self.animated = animated
            if animated { LoomShaderTicker.shared.add(self) } else { LoomShaderTicker.shared.remove(self) }
        }
    }

    func refresh() {
        guard let owner = owner else { return }
        mirror(owner)
        if fill {
            if owner.bounds.size != drawnSize { needsDraw = true }
            if needsDraw { draw() }
            return
        }
        if currentSignature() != signature || (needsDraw && texture == nil) {
            needsCapture = true
            LoomShaders.scheduleCaptures()
            return
        }
        if needsDraw { draw() }
    }

    func captureIfNeeded() {
        guard needsCapture, let owner = owner else { return }
        if pending(source) || (contents == nil && (owner as? TextLayer).map { $0.box != nil && !$0.hasGlyphs } == true) { return }
        needsCapture = false
        signature = currentSignature()
        capture()
        draw()
    }

    private func currentSignature() -> Int {
        var h = Hasher()
        hashOwn(into: &h)
        LoomShaderState.hash(source, into: &h)
        return h.finalize()
    }

    private func mirror(_ owner: LoomLayer) {
        if source.frame != owner.bounds { source.frame = owner.bounds }
        source.backgroundColor = background
        source.borderWidth = borderWidth
        source.borderColor = owner.borderColor
        source.cornerRadius = owner.cornerRadius
        source.loomCopyCornerCurve(from: owner)
        source.masksToBounds = owner.masksToBounds
        source.contents = contents
        source.contentsGravity = owner.contentsGravity
        source.contentsScale = owner.contentsScale
        source.contentsRect = owner.contentsRect
        source.contentsCenter = owner.contentsCenter
        let radius = fill ? owner.cornerRadius : 0
        if metal.cornerRadius != radius {
            metal.cornerRadius = radius
            metal.loomCopyCornerCurve(from: owner)
            metal.masksToBounds = radius > 0
        }
    }

    private func hashOwn(into h: inout Hasher) {
        h.combine(contents.map { ObjectIdentifier($0 as AnyObject) })
        h.combine(background.map { $0.components ?? [] } ?? [])
        h.combine(borderWidth)
        if let owner = owner {
            h.combine(owner.bounds.width)
            h.combine(owner.bounds.height)
            h.combine(owner.cornerRadius)
            h.combine(owner.masksToBounds)
            h.combine(owner.contentsScale)
        }
    }

    private static func hash(_ l: CALayer, into h: inout Hasher) {
        guard let subs = l.sublayers else { h.combine(0); return }
        h.combine(subs.count)
        for s in subs {
            h.combine(ObjectIdentifier(s))
            h.combine(s.frame.origin.x); h.combine(s.frame.origin.y); h.combine(s.frame.width); h.combine(s.frame.height)
            h.combine(s.isHidden)
            h.combine(s.opacity)
            h.combine(s.cornerRadius)
            h.combine(s.borderWidth)
            h.combine(s.contents.map { ObjectIdentifier($0 as AnyObject) })
            h.combine(s.backgroundColor.map { $0.components ?? [] } ?? [])
            if !CATransform3DIsIdentity(s.transform) { h.combine(s.transform.m11); h.combine(s.transform.m12); h.combine(s.transform.m21); h.combine(s.transform.m22); h.combine(s.transform.m41); h.combine(s.transform.m42) }
            if let shape = s as? CAShapeLayer { h.combine(shape.path.map { ObjectIdentifier($0) }) }
            if let live = s as? LiveTextLayer { h.combine(live.version) }
            if let g = s as? CAGradientLayer { h.combine((g.colors ?? []).count) }
            hash(s, into: &h)
        }
    }

    private func pending(_ l: CALayer) -> Bool {
        for s in l.sublayers ?? [] {
            if let t = s as? TextLayer, t.box != nil, !t.hasGlyphs, t.bounds.width > 0 { return true }
            if pending(s) { return true }
        }
        return false
    }

    static var keepsCaptures = false
    private(set) var lastCapture: CGImage?
    private(set) var captures = 0
    private(set) var draws = 0

    func prepareCapture() {
        guard needsCapture, let owner = owner else { return }
        let scale = owner.contentsScale
        let pw = Int((owner.bounds.width * scale).rounded(.up)), ph = Int((owner.bounds.height * scale).rounded(.up))
        let shaders = LoomShaders.shared
        guard pw > 0, ph > 0, pw <= 8192, ph <= 8192, let queue = shaders.queue else {
            texture = nil
            renderer = nil
            return
        }
        if texture == nil || texture!.width != pw || texture!.height != ph {
            texture = shaders.makeTexture(width: pw, height: ph, renderTarget: true)
        }
        let space = displaySpace
        if metal.colorspace !== space { metal.colorspace = space }
        if renderer == nil || renderer!.bounds.width != CGFloat(pw) || renderer!.bounds.height != CGFloat(ph) || rendererSpace !== space {
            rendererSpace = space
            renderer = texture.map { target in
                if #available(macOS 10.14, *) { return CARenderer(mtlTexture: target, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue]) }
                return CARenderer(mtlTexture: target, options: [kCARendererColorSpace: space])
            }
            renderer?.layer = canvas
            renderer?.bounds = CGRect(x: 0, y: 0, width: pw, height: ph)
        }
        let frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        let transform = CATransform3DScale(CATransform3DMakeTranslation(0, CGFloat(ph), 0), scale, -scale, 1)
        if canvas.frame != frame { canvas.frame = frame }
        if !CATransform3DEqualToTransform(canvas.sublayerTransform, transform) { canvas.sublayerTransform = transform }
        if source.superlayer !== canvas { canvas.addSublayer(source) }
    }

    private func capture() {
        guard let renderer = renderer, let texture = texture, texture.width == Int(renderer.bounds.width), texture.height == Int(renderer.bounds.height) else { return }
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        self.renderer = nil
        captures += 1
        if LoomShaderState.keepsCaptures { lastCapture = LoomShaders.readBack(texture) }
    }

    var time: Double {
        if let p = pausedAt { return p - offset }
        return CACurrentMediaTime() - start - offset
    }

    func pause() {
        if pausedAt == nil { pausedAt = CACurrentMediaTime() - start }
    }

    func resume() {
        if let p = pausedAt {
            offset += (CACurrentMediaTime() - start) - p
            pausedAt = nil
        }
    }

    func draw() {
        guard let owner = owner else { return }
        let s = LoomShaders.shared
        guard let queue = s.queue, let pipeline = s.pipeline(name, library: library) else {
            owner.endShading()
            return
        }
        let scale = owner.contentsScale
        let size = owner.bounds.size
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0 else { return }
        if !fill && texture == nil {
            needsCapture = true
            LoomShaders.scheduleCaptures()
            return
        }
        if metal.frame != owner.bounds { metal.frame = owner.bounds }
        if metal.contentsScale != scale { metal.contentsScale = scale }
        let drawable = CGSize(width: pw, height: ph)
        if metal.drawableSize != drawable { metal.drawableSize = drawable }
        guard let next = metal.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = next.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = LoomShaderState.uniforms(size: size, scale: scale, time: Float(time.truncatingRemainder(dividingBy: 3600)), args: args)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        encoder.setFragmentTexture(fill ? s.placeholder : (texture ?? s.placeholder), index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        if #available(macOS 10.15, *) {
            buffer.addCompletedHandler { [weak self] b in
                let t = b.gpuEndTime - b.gpuStartTime
                guard t > 0 else { return }
                DispatchQueue.main.async { self?.recordGPUTime(t) }
            }
        }
        buffer.commit()
        buffer.waitUntilScheduled()
        next.present()
        drawnSize = size
        needsDraw = false
        draws += 1
        LoomShaders.drawCount += 1
        if !animated && !dynamic && !fill {
            texture = nil
            renderer = nil
        }
        if metal.isHidden { metal.isHidden = false }
    }

    func tick() {
        needsDraw = true
        draw()
    }

    private var rendererSpace: CGColorSpace?

    var displaySpace: CGColorSpace {
        let w = window
        return w?.colorSpace?.cgColorSpace ?? (w?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? LoomRasterSpace.sRGB
    }

    var window: NSWindow? {
        var l: CALayer? = owner
        while let x = l {
            if let v = x.delegate as? NSView { return v.window }
            l = x.superlayer
        }
        return nil
    }
}

enum LoomLayerRedirects {
    private static var subclasses: [ObjectIdentifier: AnyClass] = [:]
    private static var bases: [ObjectIdentifier: AnyClass] = [:]

    @inline(__always)
    static func isClass(_ l: CALayer, _ cls: AnyClass) -> Bool {
        let t = ObjectIdentifier(type(of: l))
        return t == ObjectIdentifier(cls) || (shadedAny && baseIs(t, cls))
    }

    private(set) static var shadedAny = false

    private static func baseIs(_ t: ObjectIdentifier, _ cls: AnyClass) -> Bool {
        guard let base = bases[t] else { return false }
        return ObjectIdentifier(base) == ObjectIdentifier(cls)
    }

    static func shade(_ layer: LoomLayer) {
        guard let cls = object_getClass(layer), bases[ObjectIdentifier(cls)] == nil, let sub = subclass(of: cls) else { return }
        object_setClass(layer, sub)
    }

    static func unshade(_ layer: LoomLayer) {
        guard let isa = object_getClass(layer), let base = bases[ObjectIdentifier(isa)] else { return }
        object_setClass(layer, base)
    }

    private static func subclass(of cls: AnyClass) -> AnyClass? {
        if let sub = subclasses[ObjectIdentifier(cls)] { return sub }
        typealias SetObject = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        typealias SetColor = @convention(c) (AnyObject, Selector, CGColor?) -> Void
        typealias SetFloat = @convention(c) (AnyObject, Selector, CGFloat) -> Void
        let contents = #selector(setter: CALayer.contents)
        let background = #selector(setter: CALayer.backgroundColor)
        let border = #selector(setter: CALayer.borderWidth)
        let classSelector = NSSelectorFromString("class")
        guard let c = class_getMethodImplementation(cls, contents), let b = class_getMethodImplementation(cls, background), let w = class_getMethodImplementation(cls, border),
              let sub = objc_allocateClassPair(cls, "LoomShaded_\(NSStringFromClass(cls))", 0) else { return nil }
        let setContents = unsafeBitCast(c, to: SetObject.self)
        let setBackground = unsafeBitCast(b, to: SetColor.self)
        let setBorder = unsafeBitCast(w, to: SetFloat.self)
        let contentsBlock: @convention(block) (AnyObject, AnyObject?) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setContents(object, contents, value)
                return
            }
            s.contents = value
            LoomShaders.contentsChanged()
        }
        let backgroundBlock: @convention(block) (AnyObject, CGColor?) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setBackground(object, background, value)
                return
            }
            s.background = value
        }
        let borderBlock: @convention(block) (AnyObject, CGFloat) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setBorder(object, border, value)
                return
            }
            s.borderWidth = value
        }
        let classBlock: @convention(block) (AnyObject) -> AnyClass = { _ in cls }
        for (selector, block) in [(contents, contentsBlock as Any), (background, backgroundBlock as Any), (border, borderBlock as Any), (classSelector, classBlock as Any)] {
            guard let method = class_getInstanceMethod(cls, selector) else { continue }
            class_addMethod(sub, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        }
        objc_registerClassPair(sub)
        subclasses[ObjectIdentifier(cls)] = sub
        bases[ObjectIdentifier(sub)] = cls
        shadedAny = true
        return sub
    }
}

extension LoomLayer {
    var paintHost: CALayer { shader?.source ?? self }

    var paintedContents: Any? { shader.map { $0.contents } ?? super.contents }

    func beginShading() -> LoomShaderState {
        if let s = shader { return s }
        let s = LoomShaderState(owner: self)
        s.contents = super.contents
        s.background = super.backgroundColor
        s.borderWidth = super.borderWidth
        for sub in sublayers ?? [] { s.source.addSublayer(sub) }
        s.source.frame = bounds
        s.metal.frame = bounds
        addSublayer(s.metal)
        shader = s
        super.contents = nil
        super.backgroundColor = nil
        super.borderWidth = 0
        LoomLayerRedirects.shade(self)
        return s
    }

    func endShading() {
        guard let s = shader else { return }
        shader = nil
        LoomLayerRedirects.unshade(self)
        s.metal.removeFromSuperlayer()
        for sub in s.source.sublayers ?? [] { addSublayer(sub) }
        super.contents = s.contents
        super.backgroundColor = s.background
        super.borderWidth = s.borderWidth
        LoomShaderTicker.shared.remove(s)
    }
}

extension Renderer {
    func shadedFrameInRoot(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let c = x, !(c is LoomShaderSource) { x = c.superlayer }
        guard let source = x as? LoomShaderSource, let owner = source.owner, owner.superlayer != nil else { return nil }
        let r = source === l ? frame : l.convert(frame, to: source)
        return (shadedFrameInRoot(owner, frame: owner.bounds).map { CGRect(origin: CGPoint(x: $0.minX + r.minX, y: $0.minY + r.minY), size: r.size) }) ?? owner.convert(r, to: root)
    }

    func applyShader(_ l: LoomLayer, _ e: Element, _ style: ElementStyle) {
        let v = style.shader
        guard v != .null else {
            if l.shader != nil { l.endShading() }
            return
        }
        let name = LoomShaderState.name(of: v)
        let trusted = trust == .app
        let library = trusted ? shaderLibrary : nil
        guard v != .null, !(l is ScrollLayer), !nativeKinds.contains(e.kind), LoomShaders.isAvailable,
              trusted || LoomShaderCode.curated.contains(name),
              !LoomShaders.shared.tripped.contains("\(library ?? 0):\(name)"),
              LoomShaders.shared.pipeline(name, library: library) != nil else {
            if l.shader != nil { l.endShading() }
            return
        }
        let s = l.beginShading()
        s.library = library
        s.budget = trusted ? 0.008 : 0.002
        s.update(v, theme: theme, bounded: !trusted)
    }
}

final class LoomShaderTicker: NSObject {
    static let shared = LoomShaderTicker()
    private let states = LoomShaderSet()
    private var timer: Timer?
    private var link: AnyObject?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func add(_ s: LoomShaderState) {
        states.add(s)
        observe()
        wake()
    }

    func remove(_ s: LoomShaderState) {
        states.remove(s)
        if states.isEmpty {
            stop()
            unobserve()
        }
    }

    var isRunning: Bool { timer != nil || link != nil }

    private var systemPaused: Bool {
        ProcessInfo.processInfo.loomLowPowerMode || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func eligible(_ s: LoomShaderState) -> Bool {
        guard s.owner != nil, !systemPaused else { return false }
        if LoomShaders.ignoresVisibility { return true }
        guard let w = s.window, w.isVisible, w.occlusionState.contains(.visible) else { return false }
        return true
    }

    func wake() {
        guard !isRunning, states.all.contains(where: eligible) else { return }
        if #available(macOS 14.0, *), let screen = NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if #available(macOS 14.0, *), let l = link as? CADisplayLink { l.invalidate() }
        link = nil
    }

    @objc private func step() {
        var any = false
        autoreleasepool {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for s in states.all {
                if eligible(s) {
                    s.resume()
                    s.tick()
                    any = true
                } else {
                    s.pause()
                }
            }
            CATransaction.commit()
        }
        if !any { stop() }
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let wakeUp: (Notification) -> Void = { [weak self] _ in self?.wake() }
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main, using: wakeUp)))
        if #available(macOS 12.0, *) {
            observers.append((center, center.addObserver(forName: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: wakeUp)))
        }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append((ws, ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: wakeUp)))
    }

    private func unobserve() {
        for (center, o) in observers { center.removeObserver(o) }
        observers.removeAll()
    }
}
