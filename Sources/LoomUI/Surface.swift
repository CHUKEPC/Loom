import AppKit
import LoomCore

final class LoomReplicatorLayer: CAReplicatorLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomTransformLayer: CATransformLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

class LoomEmitterLayer: CAEmitterLayer {
    var signature: Value = .null
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomMaskHostLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomSurface {
    var replicator: LoomReplicatorLayer?
    var scene: LoomTransformLayer?
    var emitter: LoomEmitterLayer?
    var maskHost: LoomMaskHostLayer?
    var glass: LoomGlass?
    var hostedGlass: LoomHostedGlassSlot?
    var baked: CALayer?
    var glassGroup: LoomHostedGlassGroupSlot?
    var material: LoomMaterial?
    var variableBlur: LoomVariableBlur?
    var beginTime: CGFloat = 0
    var hostChanged = false
    var childHost: CALayer? { replicator ?? scene }
    var isEmpty: Bool { replicator == nil && scene == nil && emitter == nil && maskHost == nil && glass == nil && hostedGlass == nil && baked == nil && glassGroup == nil && material == nil && variableBlur == nil && beginTime == 0 }
}

struct LoomLimits: Equatable {
    let particles: Float
    let replicas: Int
    let blur: CGFloat
    let duration: Double
    let repeats: Float

    static func of(_ trust: LoomTrust) -> LoomLimits {
        trust == .untrusted
            ? LoomLimits(particles: 300, replicas: 64, blur: 30, duration: 10, repeats: 100)
            : LoomLimits(particles: 5000, replicas: 1000, blur: 200, duration: 600, repeats: .infinity)
    }
}

extension LoomLayer {
    func surfaceIfNeeded() -> LoomSurface {
        if let s = surface { return s }
        let s = LoomSurface()
        surface = s
        return s
    }

    func consumeHostChange() -> Bool {
        guard let s = surface, s.hostChanged else { return false }
        s.hostChanged = false
        return true
    }
}

enum LoomSurfaceValues {
    static func field(_ v: Value, _ names: String...) -> Value? {
        guard case let .record(r) = v else { return nil }
        for n in names { if let x = r[n] { return x } }
        return nil
    }

    static func dashPattern(_ v: Value) -> [NSNumber]? {
        let list: [Value]
        switch v {
        case let .list(d): list = d
        case .record: list = field(v, "pattern", "value")?.asList ?? []
        default: return nil
        }
        guard !list.isEmpty else { return nil }
        return list.map { NSNumber(value: max(0, $0.asDouble ?? 0)) }
    }

    static func number(_ v: Value, _ names: String..., default d: CGFloat) -> CGFloat {
        guard case let .record(r) = v else { return d }
        for n in names { if let x = r[n]?.asDouble { return CGFloat(x) } }
        return d
    }

    static func matrix(_ v: Value) -> CATransform3D? {
        let list: [Value]
        switch v {
        case let .list(l): list = l
        case let .record(r):
            guard case let .list(l)? = r["matrix"] ?? r["value"] else { return nil }
            list = l
        default: return nil
        }
        let n = list.map { CGFloat($0.asDouble ?? 0) }
        if n.count == 6 {
            return CATransform3DMakeAffineTransform(CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]))
        }
        guard n.count == 16 else { return nil }
        return CATransform3D(m11: n[0], m12: n[1], m13: n[2], m14: n[3], m21: n[4], m22: n[5], m23: n[6], m24: n[7], m31: n[8], m32: n[9], m33: n[10], m34: n[11], m41: n[12], m42: n[13], m43: n[14], m44: n[15])
    }

    static func anchor(_ v: Value) -> CGPoint {
        switch v {
        case let .record(r):
            return CGPoint(x: CGFloat(r["x"]?.asDouble ?? 0.5), y: CGFloat(r["y"]?.asDouble ?? 0.5))
        case let .string(s):
            switch s {
            case "leading": return CGPoint(x: 0, y: 0.5)
            case "trailing": return CGPoint(x: 1, y: 0.5)
            case "top": return CGPoint(x: 0.5, y: 0)
            case "bottom": return CGPoint(x: 0.5, y: 1)
            case "topLeading": return CGPoint(x: 0, y: 0)
            case "topTrailing": return CGPoint(x: 1, y: 0)
            case "bottomLeading": return CGPoint(x: 0, y: 1)
            case "bottomTrailing": return CGPoint(x: 1, y: 1)
            default: return CGPoint(x: 0.5, y: 0.5)
            }
        default:
            return CGPoint(x: 0.5, y: 0.5)
        }
    }

    static let blendModes: Set<String> = ["multiply", "screen", "overlay", "darken", "lighten", "colorDodge", "colorBurn", "softLight", "hardLight", "difference", "exclusion", "hue", "saturation", "color", "luminosity", "sourceAtop", "sourceIn", "sourceOut", "sourceOver", "linearBurn", "linearDodge", "subtract", "divide"]

    static func blendFilter(_ name: String) -> CIFilter? {
        guard blendModes.contains(name) else { return nil }
        let base = name.prefix(1).uppercased() + name.dropFirst()
        if name.hasPrefix("source") { return CIFilter(name: "CI\(base)Compositing") }
        return CIFilter(name: "CI\(base)BlendMode")
    }

    static func lineCap(_ s: String) -> CAShapeLayerLineCap {
        switch s {
        case "round": return .round
        case "square": return .square
        default: return .butt
        }
    }

    static func lineJoin(_ s: String) -> CAShapeLayerLineJoin {
        switch s {
        case "round": return .round
        case "bevel": return .bevel
        default: return .miter
        }
    }

    static func elementCount(_ path: CGPath?) -> Int {
        var n = 0
        path?.applyWithBlock { _ in n += 1 }
        return n
    }
}

extension Renderer {
    var limits: LoomLimits { LoomLimits.of(trust) }

    static func anchorPoint(_ e: Element) -> CGPoint {
        e.style.anchor == .null || e.kind.isScroll ? CGPoint(x: 0.5, y: 0.5) : LoomSurfaceValues.anchor(e.style.anchor)
    }

    func applySurface(_ l: LoomLayer, _ e: Element) {
        let s = e.style
        let anchor = Renderer.anchorPoint(e)
        if l.anchorPoint != anchor { l.anchorPoint = anchor }
        if s.blend.isEmpty {
            if l.compositingFilter != nil { l.compositingFilter = nil }
        } else {
            l.compositingFilter = LoomSurfaceValues.blendFilter(s.blend)
        }
        applyBackdrop(l, s)
        applyGlass(l, e)
        applyMaterial(l, e)
        applyVariableBlur(l, e)
        applyTiming(l, s)
        applyReplicator(l, e)
        applyScene(l, e)
        applyEmitter(l, e)
    }

    private func applyBackdrop(_ l: LoomLayer, _ s: ElementStyle) {
        guard s.backdrop != .null, LoomSurfaceValues.field(s.backdrop, "material") == nil else {
            if l.backgroundFilters?.isEmpty == false { l.backgroundFilters = nil }
            return
        }
        var filters: [Any] = []
        let blur = min(limits.blur, LoomSurfaceValues.number(s.backdrop, "blur", "value", default: s.backdrop.asDouble.map { CGFloat($0) } ?? 20))
        if blur > 0, let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur]) { filters.append(f) }
        let saturation = LoomSurfaceValues.number(s.backdrop, "saturation", default: 1)
        let brightness = LoomSurfaceValues.number(s.backdrop, "brightness", default: 0)
        if saturation != 1 || brightness != 0, let f = CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: saturation, kCIInputBrightnessKey: brightness]) { filters.append(f) }
        l.backgroundFilters = filters
        l.masksToBounds = true
    }

    private func applyTiming(_ l: LoomLayer, _ s: ElementStyle) {
        if let scrub = s.scrub, let k = l.keyframes ?? s.keyframes {
            if l.speed != 0 { l.speed = 0 }
            let t = CFTimeInterval(max(0, min(1, scrub))) * k.duration
            if l.timeOffset != t { l.timeOffset = t }
        } else {
            let speed = Float(max(0, min(s.speed, 100)))
            if l.speed != speed { l.speed = speed }
            if l.timeOffset != CFTimeInterval(s.timeOffset) { l.timeOffset = CFTimeInterval(s.timeOffset) }
        }
        let begin = s.beginTime
        if begin != (l.surface?.beginTime ?? 0) {
            l.surfaceIfNeeded().beginTime = begin
            l.beginTime = begin > 0 ? CACurrentMediaTime() + CFTimeInterval(min(Double(begin), limits.duration)) : 0
        }
    }

    private func applyReplicator(_ l: LoomLayer, _ e: Element) {
        let v = e.style.replicate
        guard v != .null else {
            if let r = l.surface?.replicator {
                r.removeFromSuperlayer()
                l.surface?.replicator = nil
                l.surface?.hostChanged = true
            }
            return
        }
        let surface = l.surfaceIfNeeded()
        let r: LoomReplicatorLayer
        if let existing = surface.replicator {
            r = existing
        } else {
            r = LoomReplicatorLayer()
            r.contentsScale = scale
            l.addSublayer(r)
            surface.replicator = r
            surface.hostChanged = true
        }
        r.frame = l.bounds
        let count = Int(LoomSurfaceValues.number(v, "count", "value", default: v.asDouble.map { CGFloat($0) } ?? 1))
        r.instanceCount = max(1, min(count, limits.replicas))
        var t = CATransform3DIdentity
        let x = LoomSurfaceValues.number(v, "x", default: 0), y = LoomSurfaceValues.number(v, "y", default: 0)
        if x != 0 || y != 0 { t = CATransform3DTranslate(t, x, y, 0) }
        let rotation = LoomSurfaceValues.number(v, "rotation", default: 0)
        if rotation != 0 { t = CATransform3DRotate(t, rotation * .pi / 180, 0, 0, 1) }
        let s = LoomSurfaceValues.number(v, "scale", default: 1)
        if s != 1 { t = CATransform3DScale(t, s, s, 1) }
        r.instanceTransform = t
        r.instanceDelay = CFTimeInterval(LoomSurfaceValues.number(v, "delay", default: 0))
        r.instanceAlphaOffset = Float(LoomSurfaceValues.number(v, "opacity", "alpha", default: 0))
    }

    private func applyScene(_ l: LoomLayer, _ e: Element) {
        guard e.kind == .scene3D, e.style.scene3d == .null else { return }
        let surface = l.surfaceIfNeeded()
        let scene: LoomTransformLayer
        if let existing = surface.scene {
            scene = existing
        } else {
            scene = LoomTransformLayer()
            l.addSublayer(scene)
            surface.scene = scene
            surface.hostChanged = true
        }
        scene.frame = l.bounds
        let perspective = LoomSurfaceValues.number(e.style.transform, "perspective", default: 800)
        var t = CATransform3DIdentity
        if perspective > 0 { t.m34 = -1 / perspective }
        l.sublayerTransform = t
    }

    private func applyEmitter(_ l: LoomLayer, _ e: Element) {
        let v = e.style.particles
        let spriteKit = e.kind == .particles && (e.style.image.hasSuffix(".sks") || LoomSurfaceValues.field(v, "engine")?.text == "spritekit")
        guard (v != .null || e.kind == .particles) && !spriteKit else {
            if let em = l.surface?.emitter {
                em.removeFromSuperlayer()
                l.surface?.emitter = nil
            }
            return
        }
        let surface = l.surfaceIfNeeded()
        let dustMode: LoomMediaDustLayer.Mode? = LoomSurfaceValues.field(v, "style")?.text == "spoiler"
            ? (LoomSurfaceValues.field(v, "stationary")?.isTruthy == true ? .stationary : .moving)
            : nil
        if let old = surface.emitter, (old as? LoomMediaDustLayer)?.mode != dustMode {
            old.removeFromSuperlayer()
            surface.emitter = nil
        }
        if let dustMode {
            applyMediaDust(l, surface, mode: dustMode, revealed: LoomSurfaceValues.field(v, "revealed")?.isTruthy ?? false)
            return
        }
        let emitter: LoomEmitterLayer
        if let existing = surface.emitter {
            emitter = existing
        } else {
            emitter = LoomEmitterLayer()
            l.addSublayer(emitter)
            surface.emitter = emitter
        }
        emitter.frame = l.bounds
        let b = l.bounds
        emitter.emitterPosition = CGPoint(x: b.width * LoomSurfaceValues.number(v, "x", default: 0.5), y: b.height * LoomSurfaceValues.number(v, "y", default: 0.5))
        emitter.emitterSize = CGSize(width: b.width * LoomSurfaceValues.number(v, "width", default: 1), height: b.height * LoomSurfaceValues.number(v, "height", default: 1))
        emitter.emitterShape = CAEmitterLayerEmitterShape(rawValue: LoomSurfaceValues.field(v, "shape")?.text ?? "point")
        emitter.emitterMode = CAEmitterLayerEmitterMode(rawValue: LoomSurfaceValues.field(v, "mode")?.text ?? "volume")
        emitter.renderMode = CAEmitterLayerRenderMode(rawValue: LoomSurfaceValues.field(v, "renderMode")?.text ?? "unordered")
        let tint = theme.color(LoomSurfaceValues.field(v, "color").flatMap { ColorRef($0) } ?? e.style.foreground, default: "white")
        let signature: Value = .list([v, .string(e.style.image), .string(String(describing: tint.components ?? []))])
        guard emitter.signature != signature else { return }
        emitter.signature = signature
        var specs: [Value] = [v]
        if case let .list(list)? = LoomSurfaceValues.field(v, "cells"), !list.isEmpty { specs = list }
        let cells = specs.map { cell($0, defaults: v, e) }
        let live = cells.reduce(Float(0)) { $0 + $1.birthRate * max($1.lifetime, 0.01) }
        if live > limits.particles {
            let k = limits.particles / live
            for c in cells { c.birthRate *= k }
        }
        emitter.emitterCells = cells
        emitter.beginTime = CACurrentMediaTime()
    }

    private func applyMediaDust(_ l: LoomLayer, _ surface: LoomSurface, mode: LoomMediaDustLayer.Mode, revealed: Bool) {
        let dust: LoomMediaDustLayer
        let created: Bool
        if let existing = surface.emitter as? LoomMediaDustLayer {
            dust = existing
            created = false
        } else {
            dust = LoomMediaDustLayer(mode: mode)
            dust.windowFrozen = dustFrozen
            l.addSublayer(dust)
            surface.emitter = dust
            mediaDust.add(dust)
            created = true
        }
        dust.layout(in: l.bounds, particles: trust == .untrusted ? limits.particles : nil)
        dust.setRevealed(revealed, animated: !created)
        if created { cutMediaDust(dust) }
    }

    func cutMediaDust() {
        for d in mediaDust.allObjects { cutMediaDust(d) }
    }

    private func cutMediaDust(_ dust: LoomMediaDustLayer) {
        guard dust.mode == .moving, let host = dust.superlayer as? LoomLayer, let e = host.owner else { return }
        var rects: [(CGRect, CGFloat)] = []
        func collect(_ x: Element) {
            for c in x.children {
                if c.kind.isTransparent {
                    collect(c)
                } else if let cl = c.renderObject as? CALayer, cl.superlayer === host, !cl.isHidden {
                    rects.append((cl.frame, cl.cornerRadius))
                }
            }
        }
        collect(e)
        dust.cut(rects)
    }

    private func cell(_ v: Value, defaults: Value, _ e: Element) -> CAEmitterCell {
        func n(_ name: String, _ d: CGFloat) -> CGFloat {
            LoomSurfaceValues.number(v, name, default: LoomSurfaceValues.number(defaults, name, default: d))
        }
        let c = CAEmitterCell()
        c.birthRate = Float(n("birthRate", 10))
        c.lifetime = Float(min(n("lifetime", 2), CGFloat(limits.duration)))
        c.lifetimeRange = Float(n("lifetimeRange", 0))
        c.velocity = n("velocity", 40)
        c.velocityRange = n("velocityRange", 0)
        c.emissionLongitude = n("direction", -90) * .pi / 180
        c.emissionRange = n("emissionRange", 0) * .pi / 180
        c.spin = n("spin", 0) * .pi / 180
        c.spinRange = n("spinRange", 0) * .pi / 180
        c.scale = n("scale", 1)
        c.scaleRange = n("scaleRange", 0)
        c.scaleSpeed = n("scaleSpeed", 0)
        c.alphaSpeed = Float(n("alphaSpeed", 0))
        c.alphaRange = Float(n("alphaRange", 0))
        c.xAcceleration = n("xAcceleration", 0)
        c.yAcceleration = n("yAcceleration", 0)
        let colorValue = LoomSurfaceValues.field(v, "color") ?? LoomSurfaceValues.field(defaults, "color")
        c.color = theme.color(colorValue.flatMap { ColorRef($0) } ?? e.style.foreground, default: "white")
        let range = Float(n("colorRange", 0))
        c.redRange = range
        c.greenRange = range
        c.blueRange = range
        let size = n("size", 8)
        let name = (LoomSurfaceValues.field(v, "image") ?? LoomSurfaceValues.field(defaults, "image"))?.text ?? (e.kind == .particles ? e.style.image : "")
        c.contents = name.isEmpty ? Renderer.dot(size: size, scale: scale) : (theme.images?(name) ?? ImageLayer.render(name, size: CGSize(width: size, height: size), color: LoomTheme.rgb(0xFFFFFF), scale: scale, weight: nil))
        c.contentsScale = scale
        return c
    }

    static func dot(size: CGFloat, scale: CGFloat) -> CGImage? {
        let px = max(1, Int(size * scale))
        guard let bitmap = LoomBitmap(width: px, height: px, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.setFillColor(LoomTheme.rgb(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: px, height: px))
        return bitmap.makeImage()
    }

    func maskHost(_ l: LoomLayer) -> CALayer {
        let surface = l.surfaceIfNeeded()
        let host = surface.maskHost ?? LoomMaskHostLayer()
        surface.maskHost = host
        host.frame = l.bounds
        if l.mask !== host { l.mask = host }
        return host
    }

    func resetSurface(_ l: LoomLayer) {
        if let s = l.surface {
            s.replicator?.removeFromSuperlayer()
            s.scene?.removeFromSuperlayer()
            s.emitter?.removeFromSuperlayer()
            if let g = s.glass { recycleGlass(g) }
            if let h = s.hostedGlass { recycleHostedGlass(h) }
            s.baked?.removeFromSuperlayer()
            if let g = s.glassGroup { recycleGlassGroup(g) }
            if let m = s.material { recycleMaterial(m) }
            s.variableBlur?.layer.removeFromSuperlayer()
            l.surface = nil
        }
        let center = CGPoint(x: 0.5, y: 0.5)
        if l.anchorPoint != center { l.anchorPoint = center }
        if l.compositingFilter != nil { l.compositingFilter = nil }
        if l.backgroundFilters != nil { l.backgroundFilters = nil }
        if l.speed != 1 { l.speed = 1 }
        if l.timeOffset != 0 { l.timeOffset = 0 }
        if l.beginTime != 0 { l.beginTime = 0 }
        if !CATransform3DIsIdentity(l.sublayerTransform) { l.sublayerTransform = CATransform3DIdentity }
    }
}
