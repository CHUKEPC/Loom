import AppKit
import LoomCore

final class LoomPressedGlass {
    weak var element: Element?
    weak var layer: CALayer?
    var press: CATransform3D
    let views = NSHashTable<NSView>.weakObjects()

    init(element: Element, layer: CALayer, press: CATransform3D) {
        self.element = element
        self.layer = layer
        self.press = press
    }
}

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        let id = ObjectIdentifier(glass)
        let entry: LoomPressedGlass?
        let inside: [NSView]
        if let press, let layer = glass.renderObject as? CALayer {
            let pressed: LoomPressedGlass
            if let existing = pressedGlass[id], existing.element === glass {
                pressed = existing
            } else {
                pressed = LoomPressedGlass(element: glass, layer: layer, press: press)
                for e in renderer.controls.values where LoomView.isInside(e, glass) {
                    if let view = nativeView(for: e) { pressed.views.add(view) }
                }
            }
            pressed.layer = layer
            pressed.press = press
            pressedGlass[id] = pressed
            entry = pressed
            inside = pressed.views.allObjects
        } else {
            guard let removed = pressedGlass.removeValue(forKey: id) else { return }
            entry = nil
            inside = removed.views.allObjects
        }
        for view in inside { followPress(view, entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.element == nil || entry.layer == nil {
            pressedGlass[key] = nil
            for view in entry.views.allObjects { followPress(view, nil, spring: nil) }
        }
    }

    static func isInside(_ e: Element, _ ancestor: Element) -> Bool {
        var p: Element? = e.parent
        while let x = p {
            if x === ancestor { return true }
            p = x.parent
        }
        return false
    }

    func pressedGlass(over e: Element) -> LoomPressedGlass? {
        var p: Element? = e.parent
        while let x = p {
            if let entry = pressedGlass[ObjectIdentifier(x)], entry.element === x, entry.layer != nil { return entry }
            p = x.parent
        }
        return nil
    }

    func unpressedFrame(_ r: CGRect, by glass: LoomPressedGlass, in content: CALayer?) -> CGRect {
        let p = glass.press
        guard let l = glass.layer, let parent = l.superlayer, p.m11 != 0, p.m22 != 0 else { return r }
        let space = content ?? renderer.root
        let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
        return CGRect(x: c.x + (r.minX - c.x - t.x) / p.m11, y: c.y + (r.minY - c.y - t.y) / p.m22,
                      width: r.width / p.m11, height: r.height / p.m22)
    }

    static func pressGeometry(_ l: CALayer, _ parent: CALayer, _ p: CATransform3D, in space: CALayer) -> (center: CGPoint, translation: CGPoint) {
        let c = space.convert(l.position, from: parent)
        let o = space.convert(CGPoint.zero, from: parent)
        let m = space.convert(CGPoint(x: p.m41, y: p.m42), from: parent)
        return (c, CGPoint(x: m.x - o.x, y: m.y - o.y))
    }

    func followPress(_ view: NSView, _ glass: LoomPressedGlass?, spring: LoomSpring?) {
        guard let layer = view.layer else { return }
        var target = CATransform3DIdentity
        if let glass, let l = glass.layer, let parent = l.superlayer, let space = layer.superlayer ?? view.superview?.layer {
            let p = glass.press
            let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
            let position = layer.position
            target.m11 = p.m11
            target.m22 = p.m22
            target.m41 = (p.m11 - 1) * (position.x - c.x) + t.x
            target.m42 = (p.m22 - 1) * (position.y - c.y) + t.y
        }
        if spring == nil, CATransform3DEqualToTransform(layer.transform, target) { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = layer.presentation()?.transform ?? layer.transform
        if spring != nil { layer.removeAnimation(forKey: LoomGlassTouch.key) }
        layer.transform = target
        if let spring, !CATransform3DEqualToTransform(from, target) {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            layer.add(a, forKey: LoomGlassTouch.key)
        }
        CATransaction.commit()
    }
}
