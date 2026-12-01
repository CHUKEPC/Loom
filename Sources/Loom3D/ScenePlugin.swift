import AppKit
import Metal
import CoreImage
import simd
import LoomCore
import LoomUI
import Loom3DPhysics
import LoomModelPayload
import LoomGame

public enum Loom3D {
    private static var installed = false

    public static var modelLoader: ((_ name: String, _ completion: @escaping (Data?) -> Void) -> Void)?

    public static func registerModelPayload(name: String, data: Data) {
        ModelLibrary.registerPayload(name: name, data: data)
    }

    public static func registerModel(name: String, payload: ModelPreviewPayload) {
        ModelLibrary.register(name: name, payload: payload)
    }

    public static func unregisterModel(name: String) {
        ModelLibrary.unregister(name: name)
    }

    public static func clearModelCache() {
        ModelLibrary.clearCache()
    }

    public static func install() {
        guard !installed else { return }
        installed = true
        LoomPlugins.register { view, document in
            LoomScenePlugin.applies(to: document) ? LoomScenePlugin(view: view) : nil
        }
        for f in LoomStandardLibrary.g3d.functions {
            let name = f.name
            switch f.kind {
            case .action:
                LoomStandardLibrary.pluginActions[name] = { args, call in
                    guard let view = call.origin as? LoomView, let p = view.plugin(LoomScenePlugin.self) else { return }
                    p.perform(name, args)
                }
            default:
                LoomStandardLibrary.scopedPluginQueries[name] = { args, origin in
                    (origin as? LoomView)?.plugin(LoomScenePlugin.self)?.query(name, args) ?? .null
                }
            }
        }
    }

    public static var headless = false

    public static var forceNoMetal: Bool {
        get { Metal3D.disabled }
        set { Metal3D.disabled = newValue }
    }
}

public struct LoomSceneStats {
    public var nodes = 0
    public var frames = 0
    public var draws = 0
    public var ticks = 0
    public var lastFrameMs: Double = 0
    public var maxFrameMs: Double = 0
    public var totalFrameMs: Double = 0
    public var gpuMs: Double = 0
    public var drawCalls = 0
    public var instances = 0
    public var triangles = 0
    public var culled = 0
    public var skipped = 0
    public var drawableBytes = 0
    public var drawableWaitMs: Double = 0
    public var panelTextureBytes = 0
    public var running = false
    public var paused = false
    public var metal = false
    public init() {}
}

public final class LoomScenePlugin: LoomViewPlugin {
    struct Camera {
        var kind = "perspective"
        var fov: Float = 50
        var size: Float = 10
        var position = F3(0, 6, 10)
        var target = F3(0, 0, 0)
        var follow = ""
        var offset = F3(0, 7, 7)
        var smoothing: Float = 0.15
        var ortho = false
    }

    struct Config {
        var camera = Camera()
        var background: UInt32 = 0
        var fog: (Float, Float)? = nil
        var fogColor: UInt32? = nil
        var shadows = true
        var paused = false
        var gravity = F3(0, -9.81, 0)
        var fields: [LoomPhysicsField] = []
        var fieldSpec = Value.null
        var seed: UInt64 = 1
    }

    public static func applies(to document: Document) -> Bool {
        document.nodes.contains { n in n.props.contains { $0.key == .scene3d } }
    }

    weak var view: LoomView?
    public let scene = Scene3DModel()
    public internal(set) weak var container: Element?
    var config = Config()
    var configValue: Value = .null
    var renderer: SceneRenderer?
    var fallback: CATextLayer?
    var triedMetal = false
    var stopFrames: (() -> Void)?
    var handlers: Set<String> = []
    var keyParameters = 1
    var animationEventParameters = 1
    var ticking = false
    var lastTick: Double = 0
    var slowFrames = 0
    var needsDraw = true
    var followTarget: F3?
    var followSettled = true
    var cameraOverride: (eye: F3, target: F3, up: F3, fov: Float?)?
    var keysDown: Set<UInt16> = []
    var heldKeyNames: [UInt16: String] = [:]
    var focused = false
    var uniforms = Uniforms3D()
    var planes: [F4] = Array(repeating: F4(0, 0, 0, 0), count: 6)
    var viewProj = M4(diagonal: F4(1, 1, 1, 1))
    var eye = F3(0, 0, 0)
    var lookTarget = F3(0, 0, -1)
    var size = CGSize.zero
    var physics: ScenePhysics?
    var physicsAwake = false
    let game = Scene3DGame()
    var eventIds: [(String, String, String, Value)] = []
    private var requestedModels: Set<String> = []
    private var loadedModels: [String: Model3DAsset] = [:]
    private var loadedModelBytes = 0
    public var physicsStats: ScenePhysicsStats? { physics?.stats }
    public private(set) var stats = LoomSceneStats()
    public var onFrame: ((LoomSceneStats) -> Void)?
    static let slowFramesToPause = 30
    static let shadowMapSize = 1024

    let usesPanels: Bool
    var placements: [ObjectIdentifier: PanelPlacement] = [:]
    var panelTextures: [ObjectIdentifier: PanelTexture] = [:]
    var backdrop: CALayer?
    var panelsBehind = false
    public var needs: LoomPluginNeeds { usesPanels ? [.transforms, .hitMapping] : [] }
    public var transformOrder: Int { 200 }

    init(view: LoomView) {
        self.view = view
        let doc = view.runtime.document
        usesPanels = doc.nodes.contains { n in n.props.contains { $0.key == .panel3d } }
        handlers = Set(doc.handlers.map { $0.name })
        keyParameters = doc.handlers.first(where: { $0.name == "key" })?.parameters ?? 1
        animationEventParameters = doc.handlers.first(where: { $0.name == "animationEvent" })?.parameters ?? 1
        ticking = handlers.contains("tick")
        game.fixedTicking = handlers.contains("fixedTick")
        scene.trust = view.trust
        scene.limits = SceneLimits.forTrust(view.trust)
        scene.allowsPhysics = view.trust == .app || view.models == nil
        scene.modelResolver = { [weak self] name, trust in
            self?.resolveModel(named: name, trust: trust)
        }
    }

    private func resolveModel(named name: String, trust: LoomTrust) -> Model3DAsset? {
        guard (1...200).contains(name.utf8.count) else { return nil }
        if let source = view?.models {
            guard let data = source.modelPayloadData(named: name) else { return nil }
            return ModelLibrary.asset(named: name, sourceScope: source.modelAssetScope, data: data, trust: trust)
        }
        guard trust == .app else { return nil }
        if let asset = loadedModels[name] ?? ModelLibrary.asset(named: name, trust: trust) {
            return asset
        }
        guard let loader = Loom3D.modelLoader, requestedModels.count < 64,
              requestedModels.insert(name).inserted else { return nil }
        loader(name) { [weak self] data in
            DispatchQueue.main.async {
                guard let self, let data, self.loadedModels[name] == nil else { return }
                var limits = ModelLibrary.limits(for: trust)
                let remaining = limits.maxPayloadBytes - self.loadedModelBytes
                limits.maxPayloadBytes = remaining
                guard let asset = try? Model3DAsset(id: name, data: data, limits: limits),
                      asset.byteCost <= remaining else { return }
                self.loadedModels[name] = asset
                self.loadedModelBytes += asset.byteCost
                if self.scene.refreshPendingModels() {
                    self.needsDraw = true
                    self.schedule()
                }
            }
        }
        return nil
    }

    public func detach(_ view: LoomView) {
        stop()
        backdrop?.removeFromSuperlayer()
        physics?.removeAll()
        physics = nil
        renderer?.layer.removeFromSuperlayer()
        fallback?.removeFromSuperlayer()
    }

    deinit { stopFrames?() }

    public func transform(for element: Element) -> CATransform3D? {
        guard !placements.isEmpty, element.style.panel3d != .null, let p = placements[ObjectIdentifier(element)] else { return nil }
        return p.texture ? LoomScenePlugin.hiddenPanel : p.transform
    }

    public func hitTransform(for element: Element) -> CATransform3D? {
        guard !placements.isEmpty, element.style.panel3d != .null, let p = placements[ObjectIdentifier(element)] else { return nil }
        return p.hittable ? p.transform : PanelPlacement.unreachable
    }

    func findContainer(_ root: Element) -> Element? {
        if let c = container, c.style.scene3d != .null, isAttached(c, root) { return c }
        if root.kind == .scene3D, root.style.scene3d != .null { return root }
        var found: Element?
        root.forEachDescendant { e in if found == nil, e.kind == .scene3D, e.style.scene3d != .null { found = e } }
        return found
    }

    func isAttached(_ e: Element, _ root: Element) -> Bool {
        var p: Element? = e
        while let x = p, x !== root { p = x.parent }
        return p != nil
    }

    public func didRender(_ view: LoomView) {
        guard let root = view.runtime.root, let c = findContainer(root) else {
            container = nil
            stop()
            return
        }
        scene.trust = view.trust
        scene.limits = SceneLimits.forTrust(view.trust)
        if container !== c {
            container = c
            scene.structureDirty = true
            needsDraw = true
        }
        if c.style.scene3d != configValue { applyConfig(c.style.scene3d) }
        attachLayer(c)
        if scene.sync(c) { needsDraw = true }
        if scene.hasTerrainWork {
            renderer?.metal.prepareTerrainPipeline()
        }
        if scene.hasPendingModels && scene.refreshPendingModels() { needsDraw = true }
        if usesPanels {
            markTouchedPanels(view)
            if panelTextures.values.contains(where: { $0.dirty }) { needsDraw = true }
        }
        if scene.bodiesChanged || (game.fixedTicking && physics == nil) { syncPhysics() }
        if c.frame.size != size {
            size = c.frame.size
            needsDraw = true
        }
        if !focused, view.onKeyboardFocus == nil, view.playbackActive, handlers.contains("key"), let w = view.window, w.firstResponder === w || w.firstResponder == nil {
            focused = true
            w.makeFirstResponder(view)
        }
        if !scene.modelEvents.isEmpty { dispatchModelEvents(view) }
        schedule()
    }

    func attachLayer(_ c: Element) {
        guard let host = c.renderObject as? CALayer else { return }
        if !triedMetal {
            triedMetal = true
            renderer = Loom3D.headless ? nil : SceneRenderer()
            stats.metal = renderer != nil
            if renderer == nil && !Loom3D.headless {
                let t = CATextLayer()
                t.string = "3D needs Metal"
                t.fontSize = 13
                t.alignmentMode = .center
                t.foregroundColor = NSColor.secondaryLabelColor.cgColor
                t.contentsScale = view?.window?.backingScaleFactor ?? 2
                fallback = t
            }
        }
        let layer: CALayer? = renderer?.layer ?? fallback
        guard let l = layer else { return }
        if l.superlayer !== host {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.addSublayer(l)
            CATransaction.commit()
            needsDraw = true
        }
        let frame = l === fallback ? CGRect(x: 0, y: max(0, host.bounds.height / 2 - 9), width: host.bounds.width, height: 18) : host.bounds
        if l.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.frame = frame
            CATransaction.commit()
            needsDraw = true
        }
    }

    func applyConfig(_ v: Value) {
        configValue = v
        var c = Config()
        if case let .record(r) = v {
            var cam = Camera()
            if let camera = r["camera"] {
                if case let .record(cr) = camera {
                    cam.kind = cr["case"]?.asString ?? "perspective"
                    switch cam.kind {
                    case "ortho":
                        cam.ortho = true
                        cam.size = max(0.01, Scene3DModel.float(cr["size"] ?? cr["_0"], 10))
                        cam.position = Scene3DModel.vec(cr["position"], F3(10, 10, 10))
                    case "follow":
                        cam.follow = cr["_0"]?.asString ?? cr["id"]?.asString ?? ""
                        cam.offset = Scene3DModel.vec(cr["offset"], F3(0, 7, 7))
                        cam.smoothing = max(0, min(5, Scene3DModel.float(cr["smoothing"], 0.15)))
                        if let s = cr["size"] {
                            cam.ortho = true
                            cam.size = max(0.01, Scene3DModel.float(s, 10))
                        }
                        cam.fov = Scene3DModel.float(cr["fov"], 45)
                    default:
                        cam.fov = Scene3DModel.float(cr["fov"] ?? cr["_0"], 50)
                        cam.position = Scene3DModel.vec(cr["position"], F3(0, 6, 10))
                    }
                    cam.target = Scene3DModel.vec(cr["target"], F3(0, 0, 0))
                } else if camera.asString == "ortho" {
                    cam.kind = "ortho"
                    cam.ortho = true
                    cam.position = F3(10, 10, 10)
                }
            }
            cam.fov = max(1, min(170, cam.fov))
            c.camera = cam
            c.background = Scene3DModel.color(r["background"], 0)
            if let f = r["fog"]?.asList, f.count == 2 {
                c.fog = (Scene3DModel.float(f[0], 10), Scene3DModel.float(f[1], 40))
            }
            if let fc = r["fogColor"] { c.fogColor = Scene3DModel.color(fc, 0xFFFF_FFFF) }
            c.gravity = Scene3DModel.vec(r["gravity"], F3(0, -9.81, 0))
            c.fieldSpec = r["fields"] ?? .null
            c.fields = LoomPhysicsField.parse(r["fields"], dimensions: 3)
            if let seed = r["seed"]?.asDouble, seed.isFinite { c.seed = UInt64(max(1, min(abs(seed), 9_007_199_254_740_991))) }
            c.shadows = r["shadows"]?.isTruthy ?? true
            c.paused = r["paused"]?.isTruthy ?? false
        }
        if c.camera.follow != config.camera.follow {
            followTarget = nil
            game.rig = LoomCameraRig()
            game.lastTarget = nil
        }
        let fieldsChanged = c.fieldSpec != config.fieldSpec
        config = c
        physics?.fields = c.fields
        physics?.seed = c.seed
        if fieldsChanged { physics?.wakeAll(); physicsAwake = true }
        physics?.setGravity(c.gravity)
        physics?.resume()
        applyGameConfig(v.asRecord)
        stats.paused = c.paused
        slowFrames = 0
        needsDraw = true
    }

    var wantsClock: Bool {
        guard slowFrames < Self.slowFramesToPause else { return false }
        return scene.hasTerrainWork || !config.paused && (scene.moving || scene.tweening || scene.animatingModels || ticking || game.fixedTicking || !followSettled || panelAnimating || physicsAwake)
    }

    func syncPhysics() {
        scene.bodiesChanged = false
        if physics == nil {
            guard scene.hasBodies || game.fixedTicking, let view else { return }
            let ph = ScenePhysics(trust: view.trust, gravity: config.gravity, handlers: handlers)
            physics = ph
            applyTiming(ph, configValue.asRecord)
        }
        guard let ph = physics else { return }
        ph.fields = config.fields
        ph.seed = config.seed
        scene.update()
        ph.sync(scene)
        physicsAwake = !ph.sleeping
    }

    func schedule() {
        guard let view else { return }
        if wantsClock {
            if stopFrames == nil {
                stats.running = true
                stopFrames = view.loomFrames(maxFps: 0) { [weak self] dt in self?.tick(dt) }
            }
        } else {
            stop()
            if needsDraw && slowFrames < Self.slowFramesToPause { render(dt: 0) }
        }
    }

    func stop() {
        stopFrames?()
        stopFrames = nil
        stats.running = false
    }

    public func tick(_ dt: Double) {
        guard let view, slowFrames < Self.slowFramesToPause else { stop(); return }
        stats.drawableWaitMs = 0
        let t0 = DispatchTime.now().uptimeNanoseconds
        let step = min(max(dt, 0), 0.1)
        if scene.hasTerrainWork {
            let ready = scene.prepareTerrainHeights()
            if scene.bodiesChanged || (game.fixedTicking && physics == nil) { syncPhysics() }
            guard ready else { return }
            scene.buildTerrainChunks()
            needsDraw = true
        }
        if config.paused {
            if needsDraw { render(dt: 0) }
            if !scene.hasTerrainWork { stop() }
            return
        }
        scene.time += step
        if let ph = physics, physicsAwake || ph.followers > 0 || game.fixedTicking || !ph.navAgents.isEmpty { _ = ph.advance(step) }
        scene.update(dt: Float(step))
        if ticking { runTick(step, view) }
        if !scene.modelEvents.isEmpty { dispatchModelEvents(view) }
        render(dt: step, updated: true)
        if physics != nil { physicsEvents(view) }
        let ms = max(0, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 - (renderer?.stats.drawableWaitMs ?? 0))
        stats.frames += 1
        stats.lastFrameMs = ms
        stats.maxFrameMs = max(stats.maxFrameMs, ms)
        stats.totalFrameMs += ms
        if ms > scene.limits.frameBudgetMs {
            slowFrames += 1
            if slowFrames >= LoomScenePlugin.slowFramesToPause {
                config.paused = true
                stats.paused = true
                stop()
                return
            }
        } else {
            slowFrames = 0
        }
        onFrame?(stats)
        if !wantsClock { stop() }
    }

    private func dispatchModelEvents(_ view: LoomView) {
        guard handlers.contains("animationEvent") else {
            scene.modelEvents.removeAll(keepingCapacity: true)
            return
        }
        let queued = scene.modelEvents
        scene.modelEvents.removeAll(keepingCapacity: true)
        for ev in queued {
            let args: [Value]
            if animationEventParameters >= 3 {
                args = [.string(ev.name), .string(ev.id), .string(ev.clip)]
            } else if animationEventParameters == 2 {
                args = [.string(ev.name), .string(ev.id)]
            } else {
                args = [.string(ev.name)]
            }
            _ = view.handle("animationEvent", args)
        }
    }

    func physicsEvents(_ view: LoomView) {
        guard let ph = physics else { return }
        guard !ph.contacts.isEmpty || !ph.sensors.isEmpty || !ph.notes.isEmpty else { return settle(view, ph) }
        let notes = ph.notes
        ph.notes.removeAll(keepingCapacity: true)
        eventIds.removeAll(keepingCapacity: true)
        for c in ph.contacts {
            let a = c.a.map { scene.idOf($0) } ?? "", b = c.b.map { scene.idOf($0) } ?? ""
            if a.isEmpty && b.isEmpty { continue }
            eventIds.append(("collide3d", a, b, r3(c.speed)))
        }
        for (sensor, other) in ph.sensors {
            eventIds.append(("sensor3d", sensor.map { scene.idOf($0) } ?? "", other.map { scene.idOf($0) } ?? "", .null))
        }
        ph.contacts.removeAll(keepingCapacity: true)
        ph.sensors.removeAll(keepingCapacity: true)
        for (name, a, b, speed) in eventIds {
            _ = view.handle(name, name == "collide3d" ? [.string(a), .string(b), speed] : [.string(a), .string(b)])
        }
        eventIds.removeAll(keepingCapacity: true)
        for (name, args) in notes { _ = view.handle(name, args) }
        settle(view, ph)
    }

    func settle(_ view: LoomView, _ ph: ScenePhysics) {
        guard let live = physics, live === ph else { return }
        let awake = !live.sleeping
        if physicsAwake && !awake, handlers.contains("settle3d") {
            physicsAwake = false
            _ = view.handle("settle3d")
            physicsAwake = !live.sleeping
            return
        }
        physicsAwake = awake
    }

    func runTick(_ dt: Double, _ view: LoomView) {
        let rate = scene.limits.ticksPerSecond
        if rate > 0 {
            guard scene.time - lastTick >= 1 / rate * 0.999 else { return }
        }
        let elapsed = min(scene.time - lastTick, 0.25)
        lastTick = scene.time
        stats.ticks += 1
        needsDraw = false
        _ = view.handle("tick", [.double((elapsed * 10000).rounded() / 10000)])
        if needsDraw { scene.update() }
    }

    func updateCamera(dt: Double) {
        let cam = config.camera
        var target = cam.target
        var position = cam.position
        if !cam.follow.isEmpty {
            if let n = scene.node(cam.follow) {
                let want = n.worldPosition
                if game.rigged {
                    followTarget = followRig(want, node: n, dt: dt)
                } else if let cur = followTarget, cam.smoothing > 0, dt > 0 {
                    let k = Float(1 - exp(-dt / Double(cam.smoothing)))
                    let next = cur + (want - cur) * k
                    followTarget = next
                    followSettled = simd_length(want - next) < 0.002
                    if followSettled { followTarget = want }
                } else if followTarget == nil || cam.smoothing == 0 {
                    followTarget = want
                    followSettled = true
                } else {
                    followSettled = simd_length(want - followTarget!) < 0.002
                }
                target = followTarget ?? want
            } else {
                followSettled = true
            }
            position = target + cam.offset
            target += cam.target
        } else {
            followSettled = true
        }
        if !(game.rigged && !cam.follow.isEmpty) {
            let shake = shakeOnly(dt: dt)
            position += shake
            target += shake
        }
        var up = F3(0, 1, 0)
        var fov = cam.fov
        if let o = cameraOverride {
            position = o.eye
            target = o.target
            up = o.up
            fov = o.fov ?? fov
        }
        let w = Float(max(1, size.width)), h = Float(max(1, size.height))
        let aspect = w / h
        let view = M3D.lookAt(eye: position, target: target, up: up)
        let dist = max(0.1, simd_length(position - target))
        let proj: M4
        if cam.ortho {
            let hh = cam.size / 2
            proj = M3D.ortho(halfWidth: hh * aspect, halfHeight: hh, near: 0.1, far: dist * 4 + 100)
        } else {
            proj = M3D.perspective(fovY: fov * .pi / 180, aspect: aspect, near: max(0.05, dist * 0.02), far: dist * 6 + 120)
        }
        viewProj = proj * view
        eye = position
        lookTarget = target
        let p = M3D.frustumPlanes(viewProj)
        for i in 0..<6 { planes[i] = p[i] }
        uniforms.viewProj = viewProj
        uniforms.camPos = F4(position, 1)
        var dirLight: Node3D?
        var ambient = F3(0, 0, 0)
        var hasAmbient = false
        var points = 0
        for n in scene.authoredNodes where n.kind == .light && n.visible {
            switch n.lightKind {
            case .directional: if dirLight == nil { dirLight = n }
            case .ambient:
                ambient += n.lightColor * n.intensity
                hasAmbient = true
            case .point:
                guard points < 4 else { continue }
                let wp = n.worldPosition
                let pc = n.lightColor * n.intensity
                switch points {
                case 0: uniforms.pointPos.0 = F4(wp, n.range); uniforms.pointColor.0 = F4(pc, 0)
                case 1: uniforms.pointPos.1 = F4(wp, n.range); uniforms.pointColor.1 = F4(pc, 0)
                case 2: uniforms.pointPos.2 = F4(wp, n.range); uniforms.pointColor.2 = F4(pc, 0)
                default: uniforms.pointPos.3 = F4(wp, n.range); uniforms.pointColor.3 = F4(pc, 0)
                }
                points += 1
            }
        }
        let anyLight = dirLight != nil || hasAmbient || points > 0
        if !anyLight { ambient = F3(repeating: 0.45) }
        let dir = dirLight?.direction ?? simd_normalize(F3(-0.4, -1, -0.3))
        let lightColor = dirLight.map { $0.lightColor * $0.intensity } ?? (anyLight ? F3(0, 0, 0) : F3(repeating: 0.75))
        let shadowsOn = config.shadows && (dirLight?.shadow ?? !anyLight) && renderer != nil
        uniforms.lightDir = F4(dir, shadowsOn ? 1 : 0)
        uniforms.lightColor = F4(lightColor, 0)
        uniforms.ambient = F4(ambient, Float(points))
        let bg = Scene3DModel.rgb(config.background)
        let fogColor = config.fogColor.map { Scene3DModel.rgb($0) } ?? bg
        uniforms.fogColor = F4(fogColor, 1)
        if let (near, far) = config.fog {
            uniforms.fog = F4(near, far, 1, Float(LoomScenePlugin.shadowMapSize))
        } else {
            uniforms.fog = F4(0, 0, 0, Float(LoomScenePlugin.shadowMapSize))
        }
        if shadowsOn {
            let radius: Float = cam.ortho ? cam.size * 0.75 * max(1, aspect) + 2 : dist * tan(cam.fov * .pi / 360) * 1.6 * max(1, aspect) + 3
            let texel = radius * 2 / Float(LoomScenePlugin.shadowMapSize)
            var lv = M3D.lookAt(eye: target - dir * radius * 2, target: target)
            let c = lv * F4(target, 1)
            let sx = (c.x / texel).rounded() * texel - c.x, sy = (c.y / texel).rounded() * texel - c.y
            lv.columns.3.x += sx
            lv.columns.3.y += sy
            uniforms.lightViewProj = M3D.ortho(halfWidth: radius, halfHeight: radius, near: 0.1, far: radius * 4 + 20) * lv
        }
    }

    @_spi(LoomTools) public func withSnapshot<T>(_ capture: () -> T) -> T? {
        guard let renderer, let view, let parent = renderer.layer.superlayer else { return nil }
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let dimensions = renderer.resize(size, scale: scale, textureCap: scene.limits.textureBytes)
        guard dimensions.width > 0, dimensions.height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(dimensions.width), height: Int(dimensions.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = renderer.metal.device.makeTexture(descriptor: descriptor) else { return nil }
        let draws = stats.draws
        render(dt: 0, snapshot: texture)
        guard stats.draws > draws, let source = CIImage(mtlTexture: texture, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()]) else { return nil }
        let upright = source.transformed(by: CGAffineTransform(scaleX: 1, y: -1))
        guard let image = CIContext(mtlDevice: renderer.metal.device).createCGImage(upright, from: upright.extent) else { return nil }
        let still = CALayer()
        still.frame = renderer.layer.frame
        still.contents = image
        parent.insertSublayer(still, above: renderer.layer)
        defer { still.removeFromSuperlayer() }
        return capture()
    }

    func render(dt: Double, updated: Bool = false, snapshot: MTLTexture? = nil) {
        needsDraw = false
        guard container != nil, size.width >= 1, size.height >= 1 else { return }
        if !updated { scene.update() }
        updateCamera(dt: dt)
        if usesPanels { placePanels() }
        guard let r = renderer, let view else { return }
        r.stats.drawableWaitMs = 0
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard r.resize(size, scale: scale, textureCap: scene.limits.textureBytes) != .zero else { return }
        let shadows = uniforms.lightDir.w > 0.5
        if shadows { r.ensureShadowMap(LoomScenePlugin.shadowMapSize) }
        let bg = panelsBehind ? 0 : config.background
        let a = Double((bg >> 24) & 255) / 255
        let clear = MTLClearColor(red: Double(bg & 255) / 255 * a, green: Double((bg >> 8) & 255) / 255 * a, blue: Double((bg >> 16) & 255) / 255 * a, alpha: a)
        let panels = usesPanels ? panelDraws(scale: scale) : []
        if usesPanels { stats.panelTextureBytes = panelTextures.values.reduce(0) { $0 + $1.bytes } }
        if r.draw(scene, uniforms: &uniforms, planes: planes, clear: clear, shadows: shadows, triangleCap: scene.limits.triangles, panels: panels, snapshot: snapshot) { stats.draws += 1 }
        let s = r.stats
        stats.nodes = scene.nodes.count
        stats.drawCalls = s.drawCalls
        stats.instances = s.instances
        stats.triangles = s.triangles
        stats.culled = s.culled
        stats.skipped = s.skipped
        stats.gpuMs = s.gpuMs
        stats.drawableBytes = s.drawableBytes
        stats.drawableWaitMs = s.drawableWaitMs
    }

    @_spi(Benchmark) public var uploadedMeshBytes: Int { renderer?.metal.uploadedMeshBytes ?? 0 }

    @_spi(Benchmark) public func terrainMemory() -> String {
        var cpuVertices = 0, cpuIndices = 0, bufferBytes = 0, allocated = 0
        var buffers = Set<ObjectIdentifier>(), meshes = Set<ObjectIdentifier>()
        var countedIndices = false, countedQuads = false
        var heights = 0, ranges = 0, chunkObjects = 0
        var owners = Set<ObjectIdentifier>()
        for owner in scene.terrains {
            guard let terrain = owner.terrain else { continue }
            if owners.insert(ObjectIdentifier(terrain.asset)).inserted {
                heights += (terrain.grid.samples?.heights.capacity ?? 0) * MemoryLayout<Float>.stride
                ranges += (terrain.asset.initialRanges?.capacity ?? 0) * MemoryLayout<SIMD2<Float>>.stride
            }
            chunkObjects += terrain.chunks.count * class_getInstanceSize(Node3D.self)
            for tile in terrain.chunks.compactMap(\.mesh) + Array(terrain.asset.meshes.values) {
                let entry = tile.terrainPage ?? tile
                guard meshes.insert(ObjectIdentifier(entry)).inserted else { continue }
                cpuVertices += (entry.terrainWords?.capacity ?? 0) * MemoryLayout<UInt32>.stride
                if let data = entry.data {
                    cpuVertices += data.vertices.capacity * MemoryLayout<Vertex3D>.stride
                    if !entry.sharedTerrainIndices { cpuIndices += data.indices.capacity * MemoryLayout<UInt32>.stride }
                }
                if entry.sharedTerrainIndices && !countedIndices {
                    countedIndices = true
                    cpuIndices += TerrainTile.stripIndices.capacity * MemoryLayout<UInt16>.stride
                }
                if entry.packedQuads && !countedQuads {
                    countedQuads = true
                    cpuIndices += TerrainTile.quadIndices.capacity * MemoryLayout<UInt16>.stride
                }
                if let gpu = entry.gpu {
                    for buffer in [gpu.vertices, gpu.indices] where buffers.insert(ObjectIdentifier(buffer)).inserted {
                        bufferBytes += buffer.length
                        allocated += buffer.allocatedSize
                    }
                }
            }
        }
        return "cpuVertices \(cpuVertices) cpuIndices \(cpuIndices) gpuBuffers \(buffers.count) gpuLengths \(bufferBytes) gpuAllocated \(allocated) deviceAllocated \(renderer?.metal.device.currentAllocatedSize ?? 0) drawableBytes \(stats.drawableBytes) sampleBytes \(heights) rangeBytes \(ranges) chunkObjects \(chunkObjects) worldBytes \(physics?.world.memoryBytes ?? 0)"
    }

    public func waitForGPU() { renderer?.waitIdle(); stats.gpuMs = renderer?.lastGPUMs ?? 0 }

    func local(_ p: CGPoint, _ view: LoomView) -> CGPoint? {
        guard let c = container, let l = c.renderObject as? CALayer else { return nil }
        let q = l.convert(p, from: view.contentLayer)
        guard l.bounds.contains(q) else { return nil }
        return CGPoint(x: q.x - l.bounds.minX, y: q.y - l.bounds.minY)
    }

    func ray(_ q: CGPoint) -> (F3, F3)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let x = Float(q.x / size.width) * 2 - 1, y = 1 - Float(q.y / size.height) * 2
        let inv = viewProj.inverse
        let a = inv * F4(x, y, 0, 1), b = inv * F4(x, y, 1, 1)
        guard a.w != 0, b.w != 0 else { return nil }
        let o = F3(a.x, a.y, a.z) / a.w, f = F3(b.x, b.y, b.z) / b.w
        let d = f - o
        let l = simd_length(d)
        guard l > 0, l.isFinite else { return nil }
        return (o, d / l)
    }

    public func mouseDown(_ view: LoomView, at p: CGPoint, event: NSEvent) -> Bool {
        if usesPanels, panelTarget(view, at: p) != nil { return false }
        guard let q = local(p, view) else { return false }
        if handlers.contains("key"), view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
        guard let (o, d) = ray(q) else { return false }
        if !config.paused, let ph = physics, ph.beginGrab(origin: o, direction: d) {
            physicsAwake = true
            schedule()
            return true
        }
        guard handlers.contains("tap3d") else { return false }
        if let hit = scene.pick(origin: o, direction: d) {
            _ = view.handle("tap3d", [.string(hit.id), r3(hit.point.x), r3(hit.point.y), r3(hit.point.z)])
        } else if abs(d.y) > 1e-5 {
            let t = -o.y / d.y
            guard t > 0 else { return true }
            let g = o + d * t
            _ = view.handle("tap3d", [.string(""), r3(g.x), r3(0), r3(g.z)])
        }
        schedule()
        return true
    }

    public func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard let ph = physics, ph.grabbed != nil else { return false }
        if let q = local(point, view), let (origin, direction) = ray(q) { ph.moveGrab(origin: origin, direction: direction) }
        return true
    }

    public func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        guard let ph = physics, ph.grabbed != nil else { return false }
        ph.endGrab()
        schedule()
        return true
    }

    func r3(_ v: Float) -> Value { .double((Double(v) * 1000).rounded() / 1000) }

    static func keyName(_ event: NSEvent) -> String {
        LoomPlugins.keyName(event)
    }

    public func keyDown(_ view: LoomView, event: NSEvent) -> Bool {
        if !event.isARepeat { heldKeyNames[event.keyCode] = LoomScenePlugin.keyName(event) }
        guard handlers.contains("key") else { return false }
        if event.isARepeat { return true }
        keysDown.insert(event.keyCode)
        _ = view.handle("key", [.string(LoomScenePlugin.keyName(event)), .bool(true)])
        schedule()
        return true
    }

    public func keyUp(_ view: LoomView, event: NSEvent) -> Bool {
        heldKeyNames[event.keyCode] = nil
        guard keysDown.remove(event.keyCode) != nil else { return false }
        if keyParameters >= 2 { _ = view.handle("key", [.string(LoomScenePlugin.keyName(event)), .bool(false)]) }
        schedule()
        return true
    }

    func query(_ name: String, _ args: [Value]) -> Value {
        if let result = queryGame(name, args) { return result }
        if let result = queryCustom(name, args) { return result }
        func num(_ i: Int) -> Float? { args.finiteFloat(at: i) }
        switch name {
        case "g3d.height", "g3d.normal":
            guard let x = num(0), let z = num(1), let node = scene.terrainNode(args.count > 2 ? args[2].asString : nil),
                  let hit = scene.terrainSurface(node, x: x, z: z) else { return .null }
            if name == "g3d.height" { return .double(Double(hit.point.y)) }
            return .list([.double(Double(hit.normal.x)), .double(Double(hit.normal.y)), .double(Double(hit.normal.z))])
        case "g3d.keys":
            return .list(Set(heldKeyNames.values).sorted().map(Value.string))
        case "g3d.position":
            guard let id = args.first?.asString, let n = scene.node(id) else { return .null }
            let p = n.worldPosition
            return .list([r3(p.x), r3(p.y), r3(p.z)])
        case "g3d.jointPosition":
            guard args.count >= 2, let id = args[0].asString, let joint = args[1].asString,
                  let n = scene.node(id), let p = n.jointWorldPosition(named: joint) else { return .null }
            return .list([r3(p.x), r3(p.y), r3(p.z)])
        case "g3d.clips":
            guard let id = args.first?.asString, let n = scene.node(id), let asset = n.modelAsset else { return .list([]) }
            return .list(asset.clips.map { .string($0.name) })
        case "g3d.joints":
            guard let id = args.first?.asString, let n = scene.node(id), let skel = n.modelAsset?.skeleton else { return .list([]) }
            return .list(skel.joints.map { .string($0.name) })
        case "g3d.hit":
            guard args.count >= 2, let id = args[0].asString, let tag = args[1].asString else { return .null }
            return scene.hit(id, tag: tag, margin: num(2) ?? 0).map { .string($0) } ?? .null
        case "g3d.pick":
            guard let x = num(0), let y = num(1), let (o, d) = ray(CGPoint(x: CGFloat(x), y: CGFloat(y))), let hit = scene.pick(origin: o, direction: d) else { return .null }
            if args.count > 2 && args[2].isTruthy {
                return .record(LoomRecord(["id": .string(hit.id), "x": .double(Double(hit.point.x)),
                                           "y": .double(Double(hit.point.y)), "z": .double(Double(hit.point.z))]))
            }
            return .string(hit.id)
        case "g3d.time":
            return .double((scene.time * 10000).rounded() / 10000)
        case "g3d.velocity":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0 else { return .null }
            let v = ph.world.linearVelocity(n.body)
            return .list([r3(v.x), r3(v.y), r3(v.z)])
        case "g3d.raycast":
            guard let ph = physics, let x1 = num(0), let y1 = num(1), let z1 = num(2), let x2 = num(3), let y2 = num(4), let z2 = num(5) else { return .null }
            let start = F3(x1, y1, z1), end = F3(x2, y2, z2)
            let rigid = ph.world.rayCastClosest(from: start, to: end, mask: layerMask(ph, args, 6))
            var nearest = rigid?.fraction ?? 1
            var id = rigid.flatMap { ph.owner($0.body) }.map { scene.idOf($0) } ?? ""
            var normal = rigid?.normal ?? .zero
            for model in ph.deformables {
                if let hit = model.body.raycast(from: start, to: end), hit.fraction < nearest {
                    (nearest, id, normal) = (hit.fraction, model.node.id, hit.normal)
                }
            }
            guard nearest < 1 else { return .null }
            let point = start + nearest * (end - start)
            return .record(["id": .string(id), "x": r3(point.x), "y": r3(point.y), "z": r3(point.z),
                            "nx": r3(normal.x), "ny": r3(normal.y), "nz": r3(normal.z)])
        case "g3d.vehicle":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0, let car = ph.vehicles[n.body] else { return .null }
            let forward = simd_act(ph.world.rotation(n.body), ScenePhysics.vehicleForward)
            return .record(["speed": r3(simd_dot(ph.world.linearVelocity(n.body), forward)), "wheels": .int(car.wheels.count),
                            "contacts": .int(car.wheels.filter(\.contact).count), "steer": r3(car.steerAngle * 180 / .pi)])
        case "g3d.grounded":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0, let c = ph.characters[n.body] else { return .null }
            return .bool(c.grounded)
        case "g3d.shapeCast":
            guard let ph = physics, let r = num(0), let x1 = num(1), let y1 = num(2), let z1 = num(3), let x2 = num(4), let y2 = num(5), let z2 = num(6) else { return .null }
            let start = F3(x1, y1, z1), end = F3(x2, y2, z2)
            guard simd_length(end - start) > 0, simd_length(end - start) < 10_000 else { return .null }
            guard let hit = ph.world.shapeCast(.sphere(radius: min(max(r, 0.001), 100)), from: P3Transform(p: start), translation: end - start, mask: layerMask(ph, args, 7)) else { return .null }
            let center = start + hit.fraction * (end - start)
            return .record(["id": .string(ph.owner(hit.body).map { scene.idOf($0) } ?? ""), "x": r3(center.x), "y": r3(center.y), "z": r3(center.z),
                            "nx": r3(hit.normal.x), "ny": r3(hit.normal.y), "nz": r3(hit.normal.z), "fraction": r3(hit.fraction)])
        case "g3d.pointQuery", "g3d.regionQuery":
            guard let ph = physics, let x = num(0), let y = num(1), let z = num(2) else { return .null }
            let a = F3(x, y, z)
            let b = F3(num(3) ?? x, num(4) ?? y, num(5) ?? z)
            let lo = simd_min(a, b), hi = simd_max(a, b)
            var shapes: [Int32] = []
            let pose = P3Transform(p: (lo + hi) * 0.5)
            ph.world.overlap(.box(halfExtents: simd_max((hi - lo) * 0.5, F3(repeating: 0.0001))), at: pose, &shapes)
            var ids = Set<String>()
            for shape in shapes.prefix(256) {
                if let n = ph.owner(ph.world.bodyOwningShape(shape)), !n.id.isEmpty { ids.insert(n.id) }
            }
            for model in ph.deformables {
                let r = F3(repeating: model.body.radius)
                if !model.node.id.isEmpty && !any(model.mesh.hi + r .< lo) && !any(model.mesh.lo - r .> hi) { ids.insert(model.node.id) }
            }
            let sorted = ids.sorted()
            if name == "g3d.pointQuery" { return sorted.first.map(Value.string) ?? .null }
            return .list(sorted.prefix(64).map(Value.string))
        default:
            return .null
        }
    }

    public func perform(_ name: String, _ args: [Value]) {
        if performGame(name, args) { return }
        if performCustom(name, args) { return }
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch name {
        case "g3d.sculpt":
            guard let id = args.first?.asString, let n = scene.terrainNode(id),
                  let x = num(1), let z = num(2), let radius = num(3), radius > 0, let amount = num(4), amount != 0 else { return }
            let supports = physics?.terrainSupports(n, x: x, z: z, radius: radius, scene: scene) ?? [:]
            let changed = scene.sculpt(n, x: x, z: z, radius: radius, amount: amount)
            guard !changed.isEmpty else { return }
            if n.bodySpec != .null {
                if let terrain = n.terrain, n.body >= 0 {
                    for i in changed.sorted() where i < terrain.colliderShapes.count { physics?.world.refitHeightfield(terrain.colliderShapes[i]) }
                }
                physics?.wakeTerrainSupports(supports, on: n, scene: scene)
                physicsAwake = true
            }
            needsDraw = true
            schedule()
            return
        case "g3d.play":
            guard args.count >= 2, let id = args[0].asString, let clip = args[1].asString,
                  let n = scene.node(id), let player = n.animPlayer else { return }
            let loop = args.count > 2 ? args[2].isTruthy : true
            let blend = num(3) ?? 0
            let speed = num(4)
            player.play(clip: clip, loop: loop, blend: blend, speed: speed)
            scene.animatingModels = scene.animatingModels || player.isActive
            needsDraw = true
            schedule()
            return
        case "g3d.stop":
            guard let id = args.first?.asString, let n = scene.node(id), let player = n.animPlayer else { return }
            player.stop()
            needsDraw = true
            schedule()
            return
        case "g3d.setSpeed":
            guard let id = args.first?.asString, let s = num(1), let n = scene.node(id), let player = n.animPlayer else { return }
            player.setSpeed(s)
            needsDraw = true
            schedule()
            return
        case "g3d.setTime":
            guard let id = args.first?.asString, let t = num(1), let n = scene.node(id), let player = n.animPlayer else { return }
            player.setTime(t)
            needsDraw = true
            schedule()
            return
        default:
            break
        }
        guard let ph = physics else { return }
        func vec(_ from: Int) -> F3? {
            guard let x = num(from), let y = num(from + 1), let z = num(from + 2) else { return nil }
            return F3(x, y, z)
        }
        func target() -> Node3D? {
            guard let id = args.first?.asString, let n = scene.node(id), n.body >= 0 else { return nil }
            return n
        }
        if let id = args.first?.asString, let model = ph.deformables.first(where: { $0.node.id == id }),
           ["g3d.push", "g3d.setVelocity", "g3d.place"].contains(name), let value = vec(1) {
            ph.wakeDeformable(model)
            if name == "g3d.place" {
                model.body.move(by: value - model.body.center)
                model.body.kick(.zero, replacing: true)
            } else {
                model.body.kick(value, replacing: name == "g3d.setVelocity")
            }
            model.draw(alpha: 1)
            physicsAwake = true
            needsDraw = true
            schedule()
            return
        }
        let w = ph.world
        ph.kicked = true
        switch name {
        case "g3d.push":
            guard let n = target(), let v = vec(1) else { return }
            w.setLinearVelocity(n.body, w.linearVelocity(n.body) + v)
        case "g3d.impulse":
            guard let n = target(), let v = vec(1) else { return }
            w.applyLinearImpulse(n.body, v)
        case "g3d.setVelocity":
            guard let n = target(), let v = vec(1) else { return }
            w.setLinearVelocity(n.body, v)
        case "g3d.spin":
            guard let n = target(), let v = vec(1) else { return }
            w.setAngularVelocity(n.body, w.angularVelocity(n.body) + v * (.pi / 180))
        case "g3d.place":
            guard let n = target(), let p = vec(1) else { return }
            w.setTransform(n.body, position: p, rotation: w.rotation(n.body))
            w.setLinearVelocity(n.body, .zero)
            w.setAngularVelocity(n.body, .zero)
            n.bodyPos = p
            n.bodyAwake = true
        case "g3d.gravity":
            guard let g = vec(0) else { return }
            config.gravity = g
            ph.setGravity(g)
        case "g3d.walk":
            guard let n = target(), let x = num(1), let z = num(2) else { return }
            ph.navAgents[n.body] = nil
            ph.walkCharacter(n.body, F3(x, 0, z))
        case "g3d.drive":
            guard let n = target(), let throttle = num(1) else { return }
            ph.driveVehicle(n.body, throttle: throttle, steer: num(2) ?? 0, brake: num(3) ?? 0)
        case "g3d.jump":
            guard let n = target() else { return }
            ph.jumpCharacter(n.body, num(1))
        case "g3d.motor":
            guard let n = target(), let speed = num(1) else { return }
            ph.setMotor(n, speed)
        case "g3d.wake":
            ph.wakeAll()
        case "g3d.reset":
            ph.reset(scene)
        default:
            return
        }
        physicsAwake = !ph.sleeping
        needsDraw = true
        schedule()
    }
}
