import AppKit
import CoreImage
import LoomCore

enum LoomBlur {
    static let keyPath = "filters.gaussianBlur.inputRadius"
    static let animationKey = "loom.blur"
    static let keyframeKey = "loom.kf.blur"

    private static let factory: (NSObjectProtocol, Selector)? = {
        guard let type = NSClassFromString("CAFilter"), let cls = type as AnyObject as? NSObjectProtocol else { return nil }
        for name in ["filterWithType:", "filterWithName:"] {
            let selector = NSSelectorFromString(name)
            if cls.responds(to: selector) { return (cls, selector) }
        }
        return nil
    }()

    static func filter(_ radius: CGFloat) -> NSObject {
        if let (cls, selector) = factory, let f = cls.perform(selector, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject {
            f.setValue(NSNumber(value: Double(radius)), forKey: "inputRadius")
            return f
        }
        let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])!
        f.name = "gaussianBlur"
        return f
    }

    static func radius(_ layer: CALayer) -> CGFloat {
        guard layer.filters?.isEmpty == false, let n = layer.value(forKeyPath: keyPath) as? NSNumber else { return 0 }
        return CGFloat(n.doubleValue)
    }

    static func shownRadius(_ layer: CALayer) -> CGFloat {
        guard layer.animation(forKey: animationKey) != nil || layer.animation(forKey: keyframeKey) != nil, let p = layer.presentation() else { return radius(layer) }
        return radius(p)
    }

    static func install(_ l: LoomLayer, radius: CGFloat) {
        l.filters = [filter(radius)]
        l.hasFilters = true
    }

    static func setModel(_ l: LoomLayer, _ radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if l.hasFilters {
            l.setValue(NSNumber(value: Double(radius)), forKeyPath: keyPath)
        } else {
            install(l, radius: radius)
        }
        CATransaction.commit()
    }

    static func remove(_ l: LoomLayer) {
        l.removeAnimation(forKey: animationKey)
        guard l.hasFilters else { return }
        l.filters = nil
        l.hasFilters = false
    }

    static func animate(_ l: LoomLayer, _ a: CAAnimation, key: String) {
        a.delegate = LoomBlurCleanup(l)
        l.add(a, forKey: key)
    }

    static func basic(from: CGFloat, to: CGFloat, duration: Double, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = NSNumber(value: Double(from))
        a.toValue = NSNumber(value: Double(to))
        a.duration = duration
        a.timingFunction = timing
        return a
    }

    static func transition(_ kind: Substring) -> (kind: Substring, radius: CGFloat?, duration: Double?) {
        guard let plus = kind.firstIndex(of: "+") else { return (kind, nil, nil) }
        let base = kind[..<plus]
        var radius: CGFloat?
        var duration: Double?
        for part in kind[kind.index(after: plus)...].split(separator: "+") where part.hasPrefix("blur") {
            let spec = part.dropFirst(4)
            if let slash = spec.firstIndex(of: "/") {
                radius = Double(spec[..<slash]).map { CGFloat($0) }
                duration = Double(spec[spec.index(after: slash)...])
            } else {
                radius = Double(spec).map { CGFloat($0) }
            }
        }
        return (base, radius.map { max(0, $0) }, duration.map { max(0, $0) })
    }
}

final class LoomBlurCleanup: NSObject, CAAnimationDelegate {
    private weak var layer: LoomLayer?

    init(_ layer: LoomLayer) {
        self.layer = layer
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        guard flag, let l = layer, l.superlayer != nil, l.hasFilters else { return }
        guard l.animation(forKey: LoomBlur.animationKey) == nil, l.animation(forKey: LoomBlur.keyframeKey) == nil else { return }
        if LoomBlur.radius(l) == 0 { LoomBlur.remove(l) }
    }
}

extension Renderer {
    func applyBlur(_ l: LoomLayer, _ s: ElementStyle) {
        let target = min(limits.blur, max(0, s.blur))
        guard target > 0 || l.hasFilters else { return }
        let curve = l.animating && l.curve != nil && !l.geometryOnly && !CATransaction.disableActions() ? l.curve : nil
        let current = LoomBlur.radius(l)
        if l.hasFilters, current == target {
            return
        }
        guard let curve else {
            if target == 0, l.animation(forKey: LoomBlur.keyframeKey) == nil {
                LoomBlur.remove(l)
            } else {
                l.removeAnimation(forKey: LoomBlur.animationKey)
                LoomBlur.setModel(l, target)
            }
            return
        }
        let from = l.hasFilters ? LoomBlur.shownRadius(l) : 0
        LoomBlur.setModel(l, target)
        LoomBlur.animate(l, curve.animation(keyPath: LoomBlur.keyPath, from: NSNumber(value: Double(from)), to: NSNumber(value: Double(target))), key: LoomBlur.animationKey)
    }

    func appearBlur(_ l: LoomLayer, kind: Substring, duration: Double, timing: CAMediaTimingFunction) {
        let (_, radius, own) = LoomBlur.transition(kind)
        guard let radius, radius > 0 else { return }
        let model = l.hasFilters ? LoomBlur.radius(l) : 0
        if !l.hasFilters { LoomBlur.install(l, radius: 0) }
        let a = own != nil ? LoomBlur.basic(from: min(limits.blur, radius), to: model, duration: own!, timing: CAMediaTimingFunction(name: .easeOut)) : LoomBlur.basic(from: min(limits.blur, radius), to: model, duration: duration, timing: timing)
        LoomBlur.animate(l, a, key: LoomBlur.animationKey)
    }

    func exitBlur(_ l: LoomLayer, kind: Substring, duration: Double, timing: CAMediaTimingFunction) {
        let (_, radius, own) = LoomBlur.transition(kind)
        guard let radius, radius > 0 else { return }
        let from = l.hasFilters ? LoomBlur.shownRadius(l) : 0
        if !l.hasFilters { LoomBlur.install(l, radius: 0) }
        let a = own != nil ? LoomBlur.basic(from: from, to: min(limits.blur, radius), duration: own!, timing: CAMediaTimingFunction(name: .easeOut)) : LoomBlur.basic(from: from, to: min(limits.blur, radius), duration: duration, timing: timing)
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
        l.add(a, forKey: LoomBlur.animationKey)
    }
}
