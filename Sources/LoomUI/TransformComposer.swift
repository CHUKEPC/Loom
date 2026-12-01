import AppKit
import LoomCore

final class LoomTransformComposer {
    struct Tween {
        var from: CATransform3D
        var to: CATransform3D
        var start: Double
        var curve: LoomCurve
        weak var element: Element?
    }

    weak var view: LoomView?
    let transformers: [LoomViewPlugin]
    let hitters: [LoomViewPlugin]
    private var tweens: [ObjectIdentifier: Tween] = [:]
    private var lastLocal: [ObjectIdentifier: CATransform3D] = [:]
    private var stopFrames: (() -> Void)?
    static var now: () -> Double = { CACurrentMediaTime() }

    init(view: LoomView, transformers: [LoomViewPlugin], hitters: [LoomViewPlugin]) {
        self.view = view
        self.transformers = transformers
        self.hitters = hitters
    }

    deinit { stopFrames?() }

    func stop() {
        stopFrames?()
        stopFrames = nil
        tweens.removeAll()
        lastLocal.removeAll()
    }

    var tweenCount: Int { tweens.count }

    func hasTween(for id: ObjectIdentifier) -> Bool { tweens[id] != nil }

    private func contributions(_ e: Element, replacing plugin: LoomViewPlugin?, with own: CATransform3D?) -> (CATransform3D, Bool)? {
        var acc: CATransform3D?
        var owns = false
        for p in transformers {
            let t = p === plugin ? own : p.transform(for: e)
            guard let t else { continue }
            acc = acc.map { CATransform3DConcat($0, t) } ?? t
            if p.ownsPose { owns = true }
        }
        return acc.map { ($0, owns) }
    }

    private func local(_ e: Element, _ s: ElementStyle, owns: Bool) -> CATransform3D {
        if !tweens.isEmpty, let t = tweens[ObjectIdentifier(e)] { return value(t, at: LoomTransformComposer.now()) }
        return Renderer.localTransform(e, s, pose: !owns) ?? CATransform3DIdentity
    }

    func transform(_ e: Element, _ s: ElementStyle, curve: LoomCurve?) -> CATransform3D? {
        let contributed = contributions(e, replacing: nil, with: nil)
        let id = ObjectIdentifier(e)
        guard s.animation > 0 || curve != nil else {
            guard let (c, owns) = contributed else { return nil }
            let target = Renderer.localTransform(e, s, pose: !owns) ?? CATransform3DIdentity
            return CATransform3DIsIdentity(target) ? c : CATransform3DConcat(target, c)
        }
        let target = Renderer.localTransform(e, s, pose: !(contributed?.1 ?? (s.body != .null))) ?? CATransform3DIdentity
        let now = LoomTransformComposer.now()
        if contributed != nil, let curve, curve.duration + curve.delay > 0, let last = lastLocal[id], !CATransform3DEqualToTransform(last, target) {
            let from = tweens[id].map { value($0, at: now) } ?? last
            tweens[id] = Tween(from: from, to: target, start: now, curve: curve, element: e)
            startClock()
        }
        lastLocal[id] = target
        guard let (c, _) = contributed else { return nil }
        let shown = tweens[id].map { value($0, at: now) } ?? target
        return CATransform3DIsIdentity(shown) ? c : CATransform3DConcat(shown, c)
    }

    func compose(_ e: Element, from plugin: LoomViewPlugin, _ t: CATransform3D) -> CATransform3D {
        var c = t
        var owns = plugin.ownsPose
        if transformers.count > 1, let (all, o) = contributions(e, replacing: plugin, with: t) {
            c = all
            owns = o
        }
        let l = local(e, e.style, owns: owns)
        return CATransform3DIsIdentity(l) ? c : CATransform3DConcat(l, c)
    }

    func contentTransform(_ e: Element) -> CGAffineTransform? {
        for p in hitters { if let t = p.contentTransform(for: e) { return t } }
        return nil
    }

    func hitTransform(_ e: Element) -> CATransform3D? {
        if hitters.count == 1 {
            let p = hitters[0]
            guard let c = p.hitTransform(for: e) else { return nil }
            let l = local(e, e.style, owns: p.ownsPose)
            return CATransform3DIsIdentity(l) ? c : CATransform3DConcat(l, c)
        }
        var acc: CATransform3D?
        var owns = false
        for p in hitters {
            guard let t = p.hitTransform(for: e) else { continue }
            acc = acc.map { CATransform3DConcat($0, t) } ?? t
            if p.ownsPose { owns = true }
        }
        guard let c = acc else { return nil }
        let l = local(e, e.style, owns: owns)
        return CATransform3DIsIdentity(l) ? c : CATransform3DConcat(l, c)
    }

    private func startClock() {
        guard stopFrames == nil, let view else { return }
        stopFrames = view.loomFrames(maxFps: 0) { [weak self] _ in self?.frame() }
    }

    func frame() {
        let now = LoomTransformComposer.now()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var done: [ObjectIdentifier] = []
        for (id, t) in tweens {
            guard let e = t.element else { done.append(id); continue }
            let finished = now >= t.start + t.curve.delay + t.curve.duration
            if finished { done.append(id) }
            guard let l = e.renderObject as? CALayer, let (c, _) = contributions(e, replacing: nil, with: nil) else { continue }
            let shown = finished ? t.to : value(t, at: now)
            let full = CATransform3DIsIdentity(shown) ? c : CATransform3DConcat(shown, c)
            if !CATransform3DEqualToTransform(l.transform, full) { l.transform = full }
        }
        for id in done { tweens[id] = nil }
        CATransaction.commit()
        if tweens.isEmpty {
            stopFrames?()
            stopFrames = nil
        }
    }

    func value(_ t: Tween, at now: Double) -> CATransform3D {
        let k = CGFloat(LoomTransformComposer.progress(t.curve, now - t.start))
        if k >= 1 { return t.to }
        return LoomTransformComposer.mix(t.from, t.to, k)
    }

    static func mix(_ a: CATransform3D, _ b: CATransform3D, _ k: CGFloat) -> CATransform3D {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        return CATransform3D(
            m11: m(a.m11, b.m11), m12: m(a.m12, b.m12), m13: m(a.m13, b.m13), m14: m(a.m14, b.m14),
            m21: m(a.m21, b.m21), m22: m(a.m22, b.m22), m23: m(a.m23, b.m23), m24: m(a.m24, b.m24),
            m31: m(a.m31, b.m31), m32: m(a.m32, b.m32), m33: m(a.m33, b.m33), m34: m(a.m34, b.m34),
            m41: m(a.m41, b.m41), m42: m(a.m42, b.m42), m43: m(a.m43, b.m43), m44: m(a.m44, b.m44))
    }

    static func progress(_ c: LoomCurve, _ elapsed: Double) -> Double {
        let t = elapsed - c.delay
        guard t > 0 else { return 0 }
        guard c.duration > 0, t < c.duration else { return 1 }
        let x = t / c.duration
        switch c.kind {
        case let .timing(name):
            switch name {
            case "linear": return x
            case "easeIn": return bezier(0.42, 0, 1, 1, x)
            case "easeOut": return bezier(0, 0, 0.58, 1, x)
            case "easeInOut": return bezier(0.42, 0, 0.58, 1, x)
            default: return bezier(0.25, 0.1, 0.25, 1, x)
            }
        case let .bezier(a, b, cc, d):
            return bezier(a, b, cc, d, x)
        case let .spring(mass, stiffness, damping, springDuration):
            let time = springDuration > 0 ? x * springDuration : t
            let m = max(0.001, mass)
            let w0 = sqrt(max(0, stiffness) / m)
            let zeta = damping / (2 * sqrt(max(0.0001, stiffness * m)))
            if zeta < 1 {
                let wd = w0 * sqrt(1 - zeta * zeta)
                return 1 - exp(-zeta * w0 * time) * (cos(wd * time) + zeta * w0 / wd * sin(wd * time))
            }
            if springDuration > 0, zeta > 1 {
                let root = sqrt(zeta * zeta - 1)
                let slow = -w0 / (zeta + root)
                let fast = -w0 * (zeta + root)
                return 1 - (fast * exp(slow * time) - slow * exp(fast * time)) / (fast - slow)
            }
            return 1 - exp(-w0 * time) * (1 + w0 * time)
        }
    }

    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        func coord(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            let v = coord(t, x1, x2)
            if abs(v - x) < 1e-5 { break }
            if v < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return coord(t, y1, y2)
    }
}
