import AppKit
import LoomCore

public enum LoomGlassPressMotion: Equatable {
    case immediate
    case liftOn
    case liftOff

    var spring: LoomSpring? {
        switch self {
        case .immediate: return nil
        case .liftOn: return .liftOn
        case .liftOff: return .liftOff
        }
    }
}

extension LoomView {
    public static func glassPressTransform(size: CGSize, stretch: CGPoint) -> CATransform3D {
        LoomGlassTouch.transform(size: size, tracking: true, stretch: stretch)
    }

    func glassElement(id: String) -> Element? {
        var first: Element?
        var glass: Element?
        func visit(_ e: Element) {
            if glass != nil { return }
            if e.style.id == id {
                if first == nil { first = e }
                if (e.renderObject as? LoomLayer)?.surface?.hostedGlass != nil || LoomGlassTouch.isInteractive(e) {
                    glass = e
                    return
                }
            }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return glass ?? first
    }

    @discardableResult
    public func pressGlass(id: String, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard let e = glassElement(id: id), let l = e.renderObject as? LoomLayer else { return false }
        if transform == nil, l.pressTransform == nil { return true }
        LoomGlassTouch.apply(l, transform, spring: motion.spring)
        return true
    }

    @discardableResult
    public func pressScale(_ e: Element, on: Bool) -> Bool {
        guard e.style.pressScale != 1, let l = e.renderObject as? CALayer else { return false }
        LoomView.pressScale(l, e.style.pressScale, on)
        return true
    }

    public func hostedGlassFrame(id: String) -> CGRect? {
        guard let root = layer, let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        let target: CALayer
        if let slot = l.surface?.hostedGlass, slot.group != nil, let placed = slot.placedLayers.first {
            target = placed
        } else {
            target = l
        }
        guard let parent = target.superlayer else { return nil }
        let frame: CGRect
        if target.animationKeys()?.isEmpty == false, let presentation = target.presentation() {
            frame = presentation.frame
        } else {
            frame = target.frame
        }
        return parent.convert(frame, to: root)
    }

    public func isGlassGrouped(id: String) -> Bool {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return false }
        return l.surface?.hostedGlass?.group != nil
    }

    public func hostedGlassView(id: String) -> NSView? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.glass.view
    }

    public func removeLayerAnimations(id: String) {
        guard let e = element(id: id), let l = e.renderObject as? CALayer else { return }
        l.removeAllAnimations()
    }
}
