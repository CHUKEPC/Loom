import AppKit
import LoomCore

public struct LoomSpring: Equatable {
    public let mass: CGFloat
    public let stiffness: CGFloat
    public let damping: CGFloat

    public init(mass: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
    }

    static let liftOn = LoomSpring(mass: 1.36, stiffness: 568, damping: 39.7)
    static let liftOff = LoomSpring(mass: 2, stiffness: 460, damping: 21.8)

    static let pressScale: LoomSpring = {
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        let rate = spring.settlingDuration / 0.3
        return LoomSpring(mass: 5, stiffness: 900 * rate * rate, damping: 88 * rate)
    }()
}

final class LoomGlassTouch {
    weak var element: Element?
    weak var view: LoomView?
    let start: CGPoint
    let external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    static let key = "loom.glassPress"

    init(element: Element, start: CGPoint, external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)? = nil) {
        self.element = element
        self.start = start
        self.external = external
    }

    static func isInteractive(_ e: Element) -> Bool {
        let v = e.style.backdrop
        guard LoomSurfaceValues.field(v, "material")?.text == "glass" else { return false }
        return LoomSurfaceValues.field(v, "interactive")?.isTruthy ?? false
    }

    static func target(_ e: Element) -> Element? {
        var c: Element? = e
        while let x = c {
            if isInteractive(x) { return x }
            c = x.parent
        }
        return ancestorPressed(e)
    }

    static func ancestorPressed(_ e: Element) -> Element? {
        for child in e.children {
            if isInteractive(child), LoomSurfaceValues.field(child.style.backdrop, "ancestorPress")?.isTruthy == true { return child }
            if child.kind.isTransparent, let found = ancestorPressed(child) { return found }
        }
        return nil
    }

    static func transform(size: CGSize, tracking: Bool, stretch: CGPoint) -> CATransform3D {
        let width = max(1, size.width), height = max(1, size.height)
        let aspect = width / height
        guard tracking else { return CATransform3DIdentity }
        let base = 1 + 4 / (width < height ? height : width)
        let x = stretch.x / aspect
        let length = (x * x + stretch.y * stretch.y).squareRoot()
        guard length != 0 else { return CATransform3DMakeScale(base, base, 1) }
        let normal = CGPoint(x: x / length, y: stretch.y / length)
        let k = -1 / ((length / height) / (5 * aspect) + 1) + 1
        let extra = (height + 16 / aspect) / height - 1
        let t = extra * k * aspect
        var m = CATransform3DIdentity
        if abs(normal.x) > abs(normal.y) {
            let d = abs(normal.x) - abs(normal.y)
            m.m11 = base * (1 + t * d)
            m.m22 = base * (1 / (1 + t * d))
        } else {
            let d = abs(normal.y) - abs(normal.x)
            m.m11 = base * (1 / (1 + t * d))
            m.m22 = base * (1 + t * d)
        }
        m.m41 = normal.x * 24 * k
        m.m42 = normal.y * 24 * k
        return m
    }

    static func apply(_ l: LoomLayer, _ press: CATransform3D?, spring: LoomSpring?) {
        l.pressTransform = press
        let style = l.owner.flatMap { Renderer.localTransform($0, $0.style, pose: true) } ?? CATransform3DIdentity
        let target = press.map { CATransform3DConcat(style, $0) } ?? style
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = l.presentation()?.transform ?? l.transform
        l.removeAnimation(forKey: key)
        l.transform = target
        if let spring, !CATransform3DEqualToTransform(from, target) {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            l.add(a, forKey: key)
        }
        CATransaction.commit()
        if let tier = l.surface?.hostedGlass?.group {
            Renderer.pressGlassMembers(of: l, in: tier, transform: press ?? CATransform3DIdentity, spring: spring)
        }
    }

    @discardableResult
    func update(_ p: CGPoint, tracking: Bool, animated: Bool) -> Bool {
        guard let e = element else { return false }
        if let external {
            let stretch = tracking ? CGPoint(x: p.x - start.x, y: p.y - start.y) : .zero
            let press = tracking ? Self.transform(size: e.frame.size, tracking: true, stretch: stretch) : nil
            let motion: LoomGlassPressMotion = animated ? (tracking ? .liftOn : .liftOff) : .immediate
            return external(e, press, motion)
        }
        guard let l = e.renderObject as? LoomLayer else {
            if !tracking { view?.followGlassPress(e, press: nil, spring: nil) }
            return true
        }
        let stretch = tracking ? CGPoint(x: p.x - start.x, y: p.y - start.y) : .zero
        let press = tracking && Self.isInteractive(e) ? Self.transform(size: l.bounds.size, tracking: true, stretch: stretch) : nil
        let spring: LoomSpring? = animated ? (tracking ? .liftOn : .liftOff) : nil
        LoomGlassTouch.apply(l, press, spring: spring)
        view?.followGlassPress(e, press: press, spring: spring)
        return true
    }
}

extension LoomView {
    @discardableResult
    public func pressGlass(id: String, transform: CATransform3D, spring: LoomSpring?) -> Bool {
        guard let element = glassElement(id: id), let layer = element.renderObject as? LoomLayer, let glass = layer.surface?.hostedGlass else { return false }
        if let tier = glass.group {
            Renderer.pressGlassMembers(of: layer, in: tier, transform: transform, spring: spring)
        } else {
            LoomGlassTouch.apply(layer, CATransform3DIsIdentity(transform) ? nil : transform, spring: spring)
        }
        followGlassPress(element, press: CATransform3DIsIdentity(transform) ? nil : transform, spring: spring)
        return true
    }
}
