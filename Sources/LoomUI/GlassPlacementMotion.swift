import AppKit

struct LoomGlassPlacementMotion {
    private static let installationKey = "loomGlassMotionInstallation"

    let start: CFTimeInterval
    let duration: CFTimeInterval
    let timing: CAMediaTimingFunction
    private let installed: CFTimeInterval?
    private let beginTime: CFTimeInterval

    static func recordInstallation(of animation: CAAnimation, at time: CFTimeInterval) {
        animation.setValue(time, forKey: installationKey)
    }

    static func isGeometryPath(_ path: String) -> Bool {
        path == "position" || path.hasPrefix("position.") || path == "bounds" || path.hasPrefix("bounds.")
    }

    static func geometry(_ animation: CAAnimation) -> CABasicAnimation? {
        let child: CAAnimation
        if let group = animation as? CAAnimationGroup {
            guard let animations = group.animations, animations.count == 1 else { return nil }
            child = animations[0]
        } else {
            child = animation
        }
        guard let basic = child as? CABasicAnimation, let path = basic.keyPath, isGeometryPath(path) else { return nil }
        return basic
    }

    static func hasUnitLayerSpeed(from layer: CALayer) -> Bool {
        var current: CALayer? = layer
        while let layer = current {
            guard layer.speed == 1 else { return false }
            current = layer.superlayer
        }
        return true
    }

    static func installationTime(of animation: CAAnimation) -> CFTimeInterval? {
        animation.value(forKey: installationKey) as? Double
    }

    func matches(_ animation: CAAnimation) -> Bool {
        guard let geometry = Self.geometry(animation), !geometry.isAdditive,
              animation.speed == 1, geometry.speed == 1 else { return false }
        if let installed {
            return Self.installationTime(of: animation) == installed
        }
        return animation.beginTime == beginTime
    }

    init?(_ outer: CAAnimation, geometry: CABasicAnimation, on layer: CALayer, now: CFTimeInterval, justInstalled: Bool) {
        guard !geometry.isAdditive, outer.speed == 1, geometry.speed == 1, !outer.autoreverses, !geometry.autoreverses,
              outer.repeatCount == 0, geometry.repeatCount == 0,
              outer.repeatDuration == 0, geometry.repeatDuration == 0 else { return nil }
        installed = Self.installationTime(of: outer)
        beginTime = outer.beginTime
        let localNow = layer.convertTime(now, from: nil)
        let attachedAt = justInstalled ? nil : installed
        let outerStart = beginTime != 0 ? beginTime : attachedAt.map { layer.convertTime($0, from: nil) } ?? localNow
        let innerStart = outer is CAAnimationGroup ? geometry.beginTime - geometry.timeOffset : 0
        start = now + (outerStart - outer.timeOffset + innerStart - localNow)
        if let spring = geometry as? CASpringAnimation {
            duration = 2 * .pi * sqrt(Double(spring.mass / spring.stiffness))
            timing = CAMediaTimingFunction(controlPoints: 0.5, 1.133, 1, 1)
        } else {
            duration = geometry.duration
            timing = geometry.timingFunction ?? CAMediaTimingFunction(name: .linear)
        }
        guard start.isFinite, duration.isFinite, duration > 0, start + duration > now else { return nil }
    }

    func transition(at now: CFTimeInterval) -> LoomGlassTransition? {
        let elapsed = max(0, now - start)
        guard elapsed < duration else { return nil }
        return LoomGlassTransition(duration: duration - elapsed, timingFunction: remainingTiming(at: elapsed / duration))
    }

    private func remainingTiming(at time: Double) -> CAMediaTimingFunction {
        guard time > 0 else { return timing }
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &a)
        timing.getControlPoint(at: 2, values: &b)
        let p1 = CGPoint(x: CGFloat(a[0]), y: CGFloat(a[1]))
        let p2 = CGPoint(x: CGFloat(b[0]), y: CGFloat(b[1]))
        let end = CGPoint(x: 1, y: 1)
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        func rightCurve(at t: CGFloat) -> (start: CGPoint, first: CGPoint, second: CGPoint) {
            let left = mix(.zero, p1, t)
            let middle = mix(p1, p2, t)
            let right = mix(p2, end, t)
            let first = mix(middle, right, t)
            return (mix(mix(left, middle, t), first, t), first, right)
        }
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<24 {
            let t = (low + high) / 2
            if rightCurve(at: t).start.x < CGFloat(time) { low = t } else { high = t }
        }
        let (offset, c1, c2) = rightCurve(at: (low + high) / 2)
        let x = 1 - offset.x, y = 1 - offset.y
        guard x > 0, abs(y) > 0.000001 else { return timing }
        return CAMediaTimingFunction(controlPoints: Float((c1.x - offset.x) / x), Float((c1.y - offset.y) / y),
                                     Float((c2.x - offset.x) / x), Float((c2.y - offset.y) / y))
    }
}

struct LoomGlassPlacementGeometry {
    var position: CGPoint
    var bounds: CGRect
    let anchor: CGPoint

    init(_ layer: CALayer) {
        position = layer.position
        bounds = layer.bounds
        anchor = layer.anchorPoint
    }

    var origin: CGPoint {
        CGPoint(x: position.x - anchor.x * bounds.width, y: position.y - anchor.y * bounds.height)
    }

    static func frame(_ layer: CALayer) -> CGRect {
        guard !CATransform3DIsIdentity(layer.transform) else { return layer.frame }
        let geometry = Self(layer)
        return CGRect(origin: geometry.origin, size: geometry.bounds.size)
    }

    mutating func sample(_ geometry: CABasicAnimation, on layer: CALayer, startsLater: Bool) {
        let from = startsLater ? geometry.fromValue as? NSValue : nil
        let presentation = layer.presentation()
        let scalar = (from as? NSNumber).map { CGFloat($0.doubleValue) }
        switch geometry.keyPath {
        case "position": position = from?.pointValue ?? presentation?.position ?? position
        case "position.x": position.x = scalar ?? presentation?.position.x ?? position.x
        case "position.y": position.y = scalar ?? presentation?.position.y ?? position.y
        case "bounds": bounds = from?.rectValue ?? presentation?.bounds ?? bounds
        case "bounds.size": bounds.size = from?.sizeValue ?? presentation?.bounds.size ?? bounds.size
        case "bounds.origin": bounds.origin = from?.pointValue ?? presentation?.bounds.origin ?? bounds.origin
        case "bounds.size.width": bounds.size.width = scalar ?? presentation?.bounds.width ?? bounds.width
        case "bounds.size.height": bounds.size.height = scalar ?? presentation?.bounds.height ?? bounds.height
        case "bounds.origin.x": bounds.origin.x = scalar ?? presentation?.bounds.origin.x ?? bounds.origin.x
        case "bounds.origin.y": bounds.origin.y = scalar ?? presentation?.bounds.origin.y ?? bounds.origin.y
        default: break
        }
    }
}

extension Renderer {
    func blendingGlassMotion(from member: CALayer, to group: CALayer, joining: Bool, now: CFTimeInterval)
        -> (motion: LoomGlassPlacementMotion, initialFrame: CGRect, layer: CALayer, key: String)? {
        guard LoomGlassPlacementMotion.hasUnitLayerSpeed(from: member) else { return nil }
        var initialFrame = joining ? Self.unpressedGlassFrame(member, in: group) : .zero
        var best: (motion: LoomGlassPlacementMotion, layer: CALayer, key: String)?
        var current: CALayer? = member
        while let layer = current, layer !== group {
            var sampled: LoomGlassPlacementGeometry?
            for key in layer.animationKeys() ?? [] {
                guard let outer = layer.animation(forKey: key), let geometry = LoomGlassPlacementMotion.geometry(outer) else { continue }
                let installed = LoomGlassPlacementMotion.installationTime(of: outer)
                if geometry.isAdditive || (installed == nil && (layer as? LoomLayer)?.mayMove == true) { return nil }
                let fresh = installed.map { $0 >= (glassMotionPassStart ?? .infinity) } ?? false
                guard joining || fresh else { continue }
                guard outer.speed == 1, geometry.speed == 1 else { return nil }
                guard let motion = LoomGlassPlacementMotion(outer, geometry: geometry, on: layer, now: now, justInstalled: fresh) else { continue }
                if best.map({ $0.motion.start + $0.motion.duration < motion.start + motion.duration }) ?? true {
                    best = (motion, layer, key)
                }
                if joining {
                    var start = sampled ?? LoomGlassPlacementGeometry(layer)
                    start.sample(geometry, on: layer, startsLater: fresh || now <= motion.start)
                    sampled = start
                }
            }
            if let sampled {
                let model = LoomGlassPlacementGeometry(layer)
                let dw = sampled.bounds.width - model.bounds.width, dh = sampled.bounds.height - model.bounds.height
                initialFrame.origin.x += sampled.position.x - model.position.x - model.anchor.x * dw
                initialFrame.origin.y += sampled.position.y - model.position.y - model.anchor.y * dh
                if layer === member {
                    initialFrame.size.width += dw
                    initialFrame.size.height += dh
                } else {
                    initialFrame.origin.x -= sampled.bounds.minX - model.bounds.minX
                    initialFrame.origin.y -= sampled.bounds.minY - model.bounds.minY
                }
            }
            current = layer.superlayer
        }
        guard current === group, let best else { return nil }
        return (best.motion, joining ? snap(initialFrame) : .zero, best.layer, best.key)
    }
}
