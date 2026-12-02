import AppKit
import LoomCore

struct LoomFollowStamp {
    let serial: UInt64
    let at: CFTimeInterval
}

final class LoomFollowHub {
    var active = false
    var dirty = Set<ObjectIdentifier>()
    var pending = Set<ObjectIdentifier>()
    var walks = 0
    var dirtyWalks = 0

    var hasWork: Bool { !dirty.isEmpty || !pending.isEmpty }

    func deactivate() {
        active = false
        dirty.removeAll()
        pending.removeAll()
    }

    func note(_ layer: CALayer) {
        guard active else { return }
        dirty.insert(ObjectIdentifier(layer))
    }
}

enum LoomNativeFollow {
    static var serial: UInt64 = 0
    static let keyPrefix = "loom.follow."
    static let transformPaths: Set<String> = ["transform", "transform.translation.x", "transform.translation.y", "transform.scale", "transform.scale.x", "transform.scale.y"]
    static let layerPaths: Set<String> = transformPaths.union(["opacity"])
    static let opacityPaths: Set<String> = ["opacity"]
    static let contentPaths: Set<String> = ["position", "position.x", "position.y"]
    static let none: Set<String> = []
    static let lateAge: CFTimeInterval = 0.02

    static func stamp() -> LoomFollowStamp {
        serial &+= 1
        return LoomFollowStamp(serial: serial, at: CACurrentMediaTime())
    }

    static func skipsKey(_ key: String) -> Bool {
        key == LoomGlassTouch.key || key == LoomView.pressScaleKey || key.hasPrefix("loom.reveal.")
    }

    static func isFollowable(_ animation: CAAnimation, paths: Set<String>) -> Bool {
        if let group = animation as? CAAnimationGroup { return group.animations?.contains { isFollowable($0, paths: paths) } ?? false }
        guard let property = animation as? CAPropertyAnimation, let path = property.keyPath, paths.contains(path) else { return false }
        return animation.repeatCount <= 1 && animation.isRemovedOnCompletion
    }

    static let clipMaskName = "loom.clip"

    static func counterTranslations(_ animations: [String: CAAnimation], flipped: Bool) -> [String: CAAnimation] {
        let ySign: Double = flipped ? 1 : -1
        var result: [String: CAAnimation] = [:]
        for (key, animation) in animations {
            guard let property = animation as? CAPropertyAnimation, property.isAdditive, let keyPath = property.keyPath,
                  let basic = property.copy() as? CABasicAnimation else { continue }
            let countered: Bool
            switch keyPath {
            case "position.x": countered = negatePosition(basic, sign: -1)
            case "position.y": countered = negatePosition(basic, sign: ySign)
            case "transform": countered = negateTranslation(basic, ySign: ySign)
            default: countered = false
            }
            if countered { result[key] = basic }
        }
        return result
    }

    private static func negatePosition(_ animation: CABasicAnimation, sign: Double) -> Bool {
        guard let from = animation.fromValue as? NSNumber, let to = animation.toValue as? NSNumber else { return false }
        animation.fromValue = NSNumber(value: sign * from.doubleValue)
        animation.toValue = NSNumber(value: sign * to.doubleValue)
        return true
    }

    private static func negateTranslation(_ animation: CABasicAnimation, ySign: Double) -> Bool {
        guard var from = (animation.fromValue as? NSValue)?.caTransform3DValue, var to = (animation.toValue as? NSValue)?.caTransform3DValue,
              isTranslation(from), isTranslation(to) else { return false }
        from.m41 = -from.m41
        to.m41 = -to.m41
        from.m42 *= CGFloat(ySign)
        to.m42 *= CGFloat(ySign)
        animation.fromValue = NSValue(caTransform3D: from)
        animation.toValue = NSValue(caTransform3D: to)
        return true
    }

    private static func isTranslation(_ t: CATransform3D) -> Bool {
        t.m11 == 1 && t.m22 == 1 && t.m33 == 1 && t.m44 == 1 && t.m43 == 0 && t.m12 == 0 && t.m13 == 0 && t.m14 == 0 && t.m21 == 0 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m34 == 0
    }

    static func apply(_ desired: [String: CAAnimation], to target: CALayer, tracked: NSHashTable<CALayer>) {
        if desired.isEmpty {
            guard tracked.contains(target) else { return }
            tracked.remove(target)
        } else {
            tracked.add(target)
        }
        for key in target.animationKeys() ?? [] where key.hasPrefix(keyPrefix) && desired[key] == nil {
            target.removeAnimation(forKey: key)
        }
        for (key, animation) in desired where target.animation(forKey: key) == nil {
            target.add(animation, forKey: key)
        }
    }

    struct Geometry {
        let sx: CGFloat
        let sy: CGFloat
        let pivot: CGPoint

        init?(source: CALayer, target: CALayer, space: CALayer) {
            guard let from = source.superlayer else { return nil }
            let origin = space.convert(CGPoint.zero, from: from)
            let x = space.convert(CGPoint(x: 1, y: 0), from: from)
            let y = space.convert(CGPoint(x: 0, y: 1), from: from)
            let center = space.convert(source.position, from: from)
            sx = x.x - origin.x
            sy = y.y - origin.y
            pivot = CGPoint(x: center.x - target.position.x, y: center.y - target.position.y)
        }

        func relative(_ t: CATransform3D) -> CATransform3D {
            var m = t
            m.m41 *= sx
            m.m42 *= sy
            return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-pivot.x, -pivot.y, 0), m), CATransform3DMakeTranslation(pivot.x, pivot.y, 0))
        }
    }

    static func animatesOpacity(_ animation: CAAnimation) -> Bool {
        if let group = animation as? CAAnimationGroup { return group.animations?.contains(where: animatesOpacity) ?? false }
        return (animation as? CAPropertyAnimation)?.keyPath == "opacity"
    }

    static func mirrors(of animation: CAAnimation, from source: CALayer, to target: CALayer, space: CALayer, stamp: LoomFollowStamp, paths: Set<String>, opacityFactor: Float) -> [String: CAAnimation] {
        guard let geometry = Geometry(source: source, target: target, space: space) else { return [:] }
        var result: [String: CAAnimation] = [:]
        if let group = animation as? CAAnimationGroup {
            for child in group.animations ?? [] {
                for (suffix, converted) in single(child, source: source, target: target, geometry: geometry, paths: paths, factor: opacityFactor) {
                    guard let wrapper = group.copy() as? CAAnimationGroup else { continue }
                    wrapper.animations = [converted]
                    result[suffix] = retimed(wrapper, original: group, source: source, target: target, stamp: stamp)
                }
            }
            return result
        }
        for (suffix, converted) in single(animation, source: source, target: target, geometry: geometry, paths: paths, factor: opacityFactor) {
            result[suffix] = retimed(converted, original: animation, source: source, target: target, stamp: stamp)
        }
        return result
    }

    private static func retimed(_ converted: CAAnimation, original: CAAnimation, source: CALayer, target: CALayer, stamp: LoomFollowStamp) -> CAAnimation {
        converted.delegate = nil
        if original.beginTime != 0 {
            converted.beginTime = target.convertTime(source.convertTime(original.beginTime, to: nil), from: nil)
        } else if CACurrentMediaTime() - stamp.at > lateAge {
            converted.beginTime = target.convertTime(stamp.at, from: nil)
        }
        return converted
    }

    static func isPlain(_ t: CATransform3D) -> Bool {
        t.m12 == 0 && t.m13 == 0 && t.m14 == 0 && t.m21 == 0 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 && t.m44 == 1 && t.m43 == 0
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private static func single(_ animation: CAAnimation, source: CALayer, target: CALayer, geometry g: Geometry, paths: Set<String>, factor: Float) -> [(String, CAAnimation)] {
        guard isFollowable(animation, paths: paths), let property = animation as? CAPropertyAnimation, let path = property.keyPath,
              let copy = property.copy() as? CAPropertyAnimation else { return [] }
        switch path {
        case "opacity": return opacity(copy, source: source, factor: factor)
        case "transform": return transform(copy, source: source, geometry: g)
        case "transform.translation.x", "position.x": return translation(copy, path: path, source: source, scale: g.sx, target: "position.x", suffix: ".x")
        case "transform.translation.y", "position.y": return translation(copy, path: path, source: source, scale: g.sy, target: "position.y", suffix: ".y")
        case "position": return point(copy, source: source, geometry: g)
        case "transform.scale": return scale(copy, path: path, source: source, geometry: g, x: true, y: true)
        case "transform.scale.x": return scale(copy, path: path, source: source, geometry: g, x: true, y: false)
        case "transform.scale.y": return scale(copy, path: path, source: source, geometry: g, x: false, y: true)
        default: return []
        }
    }

    private static func opacity(_ copy: CAPropertyAnimation, source: CALayer, factor: Float) -> [(String, CAAnimation)] {
        if let basic = copy as? CABasicAnimation {
            guard let from = number(basic.fromValue) else { return [] }
            basic.fromValue = NSNumber(value: Float(from) * factor)
            basic.toValue = NSNumber(value: Float(number(basic.toValue) ?? Double(source.opacity)) * factor)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { NSNumber(value: Float(number($0) ?? 1) * factor) }
        } else {
            return []
        }
        return [("", copy)]
    }

    private static func translation(_ copy: CAPropertyAnimation, path: String, source: CALayer, scale: CGFloat, target: String, suffix: String) -> [(String, CAAnimation)] {
        let model = copy.isAdditive ? 0 : CGFloat(number(source.value(forKeyPath: path)) ?? 0)
        func delta(_ value: Any?) -> NSNumber? { number(value).map { NSNumber(value: Double((CGFloat($0) - model) * scale)) } }
        if let basic = copy as? CABasicAnimation {
            guard let from = delta(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = delta(basic.toValue) ?? NSNumber(value: 0)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { delta($0) ?? NSNumber(value: 0) }
        } else {
            return []
        }
        copy.keyPath = target
        copy.isAdditive = true
        return [(suffix, copy)]
    }

    private static func point(_ copy: CAPropertyAnimation, source: CALayer, geometry g: Geometry) -> [(String, CAAnimation)] {
        guard let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.pointValue else { return [] }
        let model = basic.isAdditive ? CGPoint.zero : source.position
        let to = (basic.toValue as? NSValue)?.pointValue ?? model
        var result: [(String, CAAnimation)] = []
        for (suffix, target, scale, a, b, m) in [(".x", "position.x", g.sx, from.x, to.x, model.x), (".y", "position.y", g.sy, from.y, to.y, model.y)] {
            guard let axis = basic.copy() as? CABasicAnimation else { continue }
            axis.keyPath = target
            axis.fromValue = NSNumber(value: Double((a - m) * scale))
            axis.toValue = NSNumber(value: Double((b - m) * scale))
            axis.isAdditive = true
            result.append((suffix, axis))
        }
        return result
    }

    private static func transform(_ copy: CAPropertyAnimation, source: CALayer, geometry g: Geometry) -> [(String, CAAnimation)] {
        guard let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.caTransform3DValue else { return [] }
        let to = (basic.toValue as? NSValue)?.caTransform3DValue ?? source.transform
        guard LoomNativeFollow.isPlain(from), LoomNativeFollow.isPlain(to) else { return [] }
        let delta = g.relative(CATransform3DConcat(CATransform3DInvert(to), from))
        guard !CATransform3DIsIdentity(delta) else { return [] }
        basic.fromValue = NSValue(caTransform3D: delta)
        basic.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        basic.byValue = nil
        basic.isAdditive = true
        return [("", basic)]
    }

    private static func scale(_ copy: CAPropertyAnimation, path: String, source: CALayer, geometry g: Geometry, x: Bool, y: Bool) -> [(String, CAAnimation)] {
        let model = number(source.value(forKeyPath: path)).flatMap { $0 != 0 ? CGFloat($0) : nil } ?? 1
        func matrix(_ value: Any?) -> NSValue? {
            guard let v = number(value) else { return nil }
            let relative = CGFloat(v) / model
            let scaled = CATransform3DMakeScale(x ? relative : 1, y ? relative : 1, 1)
            return NSValue(caTransform3D: g.relative(scaled))
        }
        if let basic = copy as? CABasicAnimation {
            guard let from = matrix(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = matrix(basic.toValue) ?? NSValue(caTransform3D: CATransform3DIdentity)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { matrix($0) ?? NSValue(caTransform3D: CATransform3DIdentity) }
        } else {
            return []
        }
        copy.keyPath = "transform"
        copy.isAdditive = true
        return [("", copy)]
    }
}

extension LoomLayer {
    func noteFollowable(_ animation: CAAnimation, forKey key: String) {
        guard LoomNativeFollow.isFollowable(animation, paths: LoomNativeFollow.layerPaths), !LoomNativeFollow.skipsKey(key) else { return }
        if followStamps.count > 8 { followStamps = followStamps.filter { self.animation(forKey: $0.key) != nil } }
        followStamps[key] = LoomNativeFollow.stamp()
        followHub?.note(self)
    }

    func forgetFollowable(forKey key: String) -> Bool {
        guard !followStamps.isEmpty, followStamps.removeValue(forKey: key) != nil else { return false }
        return animation(forKey: key) != nil
    }

    func forgetAllFollowable() -> Bool {
        guard !followStamps.isEmpty else { return false }
        let attached = followStamps.keys.contains { animation(forKey: $0) != nil }
        followStamps.removeAll()
        return attached
    }
}

extension ScrollLayer {
    func noteContentMotion() {
        contentStamp = LoomNativeFollow.stamp()
        followHub?.note(self)
    }
}

extension LoomView {
    static func drawsAppear(_ e: Element) -> Bool {
        guard let layer = e.renderObject as? LoomLayer else { return false }
        return layer.animation(forKey: "appear") != nil || layer.animation(forKey: "appearOpacity") != nil
    }

    func noteFollowCandidate(_ id: ObjectIdentifier, _ control: LoomNativeControl) {
        guard control.followsAncestorMotion || control.followsAncestorOpacity else { return }
        renderer.followHub.active = true
        renderer.followHub.pending.insert(id)
    }

    func suppressFollow(_ id: ObjectIdentifier, for duration: Double) {
        guard duration > 0 else { return }
        followSuppressed[id] = CACurrentMediaTime() + duration + 0.05
        renderer.followHub.pending.insert(id)
    }

    func leavesVisibly(_ view: NSView) -> Bool {
        if view.superview === self { return true }
        if let raised = view.superview as? LoomRaisedView, raised.owner === self { return true }
        guard let document = view.superview as? LoomMediaScrollContainer.Document, let container = document.superview as? LoomMediaScrollContainer else { return false }
        return view.frame.offsetBy(dx: document.frame.minX, dy: document.frame.minY).intersects(container.bounds)
    }

    func resetFollowedOpacity(_ view: NSView) {
        guard followedOpacity.object(forKey: view) != nil else { return }
        followedOpacity.removeObject(forKey: view)
        guard let layer = view.layer, layer.opacity != 1 else { return }
        setFollowedOpacity(1, on: layer)
    }

    func followStaticOpacity(_ control: LoomNativeControl, _ e: Element, _ container: LoomMediaScrollContainer?) {
        let view = control.view
        if view.layer == nil { view.wantsLayer = true }
        guard let layer = view.layer else { return }
        var product: Float = 1
        var x: Element? = e
        while let y = x {
            if let container, mediaContainers[ObjectIdentifier(y)] === container { break }
            product *= Float(y.style.opacity)
            x = y.parent
        }
        var previous = followedOpacity.object(forKey: view)?.floatValue
        applyFollowedOpacity(product, to: layer, previous: &previous)
        storeFollowedOpacity(previous, on: view)
    }

    private func storeFollowedOpacity(_ value: Float?, on view: NSView) {
        if let value { followedOpacity.setObject(NSNumber(value: value), forKey: view) } else { followedOpacity.removeObject(forKey: view) }
    }

    private func setFollowedOpacity(_ value: Float, on layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = value
        CATransaction.commit()
    }

    private func applyFollowedOpacity(_ value: Float, to layer: CALayer, previous: inout Float?) {
        guard value != 1 || previous != nil else { return }
        if layer.opacity != value { setFollowedOpacity(value, on: layer) }
        previous = value == 1 ? nil : value
    }

    private func touches(_ e: Element, _ dirty: Set<ObjectIdentifier>) -> Bool {
        var x: Element? = e
        while let y = x {
            if let layer = y.renderObject as? LoomLayer, dirty.contains(ObjectIdentifier(layer)) { return true }
            x = y.parent
        }
        return false
    }

    func syncNativeMotion() {
        let hub = renderer.followHub
        guard !natives.isEmpty else {
            hub.deactivate()
            return
        }
        if !renderer.raised.isEmpty { hub.active = true }
        guard hub.hasWork else { return }
        hub.walks += 1
        var dirty = Set<ObjectIdentifier>()
        var pending = Set<ObjectIdentifier>()
        swap(&dirty, &hub.dirty)
        swap(&pending, &hub.pending)
        let now = CACurrentMediaTime()
        var processed: [ObjectIdentifier: Int] = [:]
        for (id, control) in natives {
            guard let e = renderer.controls[id], e.kind == .media, let superview = control.view.superview else { continue }
            let document = superview as? LoomMediaScrollContainer.Document
            guard superview === self || document != nil else { continue }
            if !pending.contains(id) {
                let mirrored = control.view.layer.map { followedTargets.contains($0) } ?? false
                    || (document?.superview?.layer).map { followedTargets.contains($0) } ?? false
                guard mirrored || touches(e, dirty) else { continue }
                hub.dirtyWalks += 1
            }
            let opacity = control.followsAncestorOpacity
            let motion = control.followsAncestorMotion
            guard motion || opacity else { continue }
            let pressed = !pressedGlass.isEmpty && pressedGlass(over: e) != nil
            var transforms = motion && !pressed
            if let until = followSuppressed[id] {
                if until > now { transforms = false } else { followSuppressed[id] = nil }
            }
            let paths = transforms ? (opacity ? LoomNativeFollow.layerPaths : LoomNativeFollow.transformPaths) : (opacity ? LoomNativeFollow.opacityPaths : LoomNativeFollow.none)
            var appearing: Element?
            if document == nil || (opacity && LoomView.drawsAppear(e)) {
                var x: Element? = e
                while let y = x, appearing == nil {
                    if y.style.transition.contains("|") { appearing = y }
                    x = y.parent
                }
            }
            var stop: ObjectIdentifier?
            if let container = document?.superview as? LoomMediaScrollContainer {
                var x = e.parent
                while let y = x {
                    if mediaContainers[ObjectIdentifier(y)] === container {
                        stop = ObjectIdentifier(y)
                        break
                    }
                    x = y.parent
                }
                guard let stop, let scroll = x else { continue }
                let want = (transforms ? 1 : 0) | (opacity ? 2 : 0)
                let seen = processed[stop] ?? 0
                if seen & want != want, let containerLayer = container.layer, let space = containerLayer.superlayer ?? container.superview?.layer {
                    let union = seen | want
                    processed[stop] = union
                    let unionTransforms = union & 1 != 0, unionOpacity = union & 2 != 0
                    let unionPaths = unionTransforms ? (unionOpacity ? LoomNativeFollow.layerPaths : LoomNativeFollow.transformPaths) : (unionOpacity ? LoomNativeFollow.opacityPaths : LoomNativeFollow.none)
                    let outer = followedMotion(from: scroll, until: nil, target: containerLayer, space: space, own: nil, appearing: nil, ownContent: scroll, paths: unionPaths, transforms: unionTransforms, opacity: unionOpacity)
                    LoomNativeFollow.apply(outer.animations, to: containerLayer, tracked: followedTargets)
                    if unionOpacity {
                        var previous = container.followedOpacity
                        applyFollowedOpacity(outer.opacity, to: containerLayer, previous: &previous)
                        container.followedOpacity = previous
                    }
                }
            }
            if control.view.layer == nil { control.view.wantsLayer = true }
            guard let layer = control.view.layer, let space = layer.superlayer ?? superview.layer else { continue }
            let followed = followedMotion(from: e, until: stop, target: layer, space: space, own: e, appearing: appearing, ownContent: nil, paths: pressed ? LoomNativeFollow.none : paths, transforms: transforms, opacity: opacity)
            LoomNativeFollow.apply(followed.animations, to: layer, tracked: followedTargets)
            if let owners = clipOwners[id], !owners.isEmpty {
                let motionPaths = pressed || !transforms ? LoomNativeFollow.none : LoomNativeFollow.transformPaths
                var inner: [String: CAAnimation] = [:]
                var mask = layer.mask
                for owner in owners {
                    guard let current = mask, current.name == LoomNativeFollow.clipMaskName else { break }
                    let below = followedMotion(from: e, until: owner, target: layer, space: space, own: e, appearing: appearing, ownContent: nil, paths: motionPaths, transforms: transforms, opacity: false).animations
                    let added = below.filter { inner[$0.key] == nil }
                    LoomNativeFollow.apply(LoomNativeFollow.counterTranslations(added, flipped: layer.isGeometryFlipped), to: current, tracked: followedTargets)
                    inner = below
                    mask = current.mask
                }
            }
            if opacity {
                var previous = followedOpacity.object(forKey: control.view)?.floatValue
                applyFollowedOpacity(followed.opacity, to: layer, previous: &previous)
                storeFollowedOpacity(previous, on: control.view)
            }
        }
        if !renderer.raised.isEmpty { syncRaisedMotion(dirty: dirty) }
    }

    private func syncRaisedMotion(dirty: Set<ObjectIdentifier>) {
        for anchor in renderer.raised.values {
            guard let e = anchor.element, e.rendered, let parent = e.parent else { continue }
            let space: CALayer
            var stop: ObjectIdentifier?
            if anchor.inScroll {
                guard let scrollSpace = anchor.space else { continue }
                space = scrollSpace
                var x: Element? = parent
                while let y = x {
                    if let scroll = y.renderObject as? ScrollLayer, scroll.content === scrollSpace {
                        stop = ObjectIdentifier(y)
                        break
                    }
                    x = y.parent
                }
                guard stop != nil else { continue }
            } else {
                space = renderer.root
            }
            guard followedTargets.contains(anchor.layer) || touches(parent, dirty) else { continue }
            let followed = followedMotion(from: parent, until: stop, target: anchor.layer, space: space, own: nil, appearing: nil, ownContent: nil,
                                          paths: LoomNativeFollow.transformPaths, transforms: true, opacity: false)
            LoomNativeFollow.apply(followed.animations, to: anchor.layer, tracked: followedTargets)
        }
    }

    private func skipsAppear(_ key: String, _ element: Element, _ own: Element?, _ appearing: Element?) -> Bool {
        (key == "appear" || key == "appearOpacity") && (element === own || element === appearing)
    }

    private func followedMotion(from start: Element, until stop: ObjectIdentifier?, target: CALayer, space: CALayer, own: Element?, appearing: Element?, ownContent: Element?, paths: Set<String>, transforms: Bool, opacity: Bool) -> (animations: [String: CAAnimation], opacity: Float) {
        var staticOpacity: Float = 1
        var animatedOpacity: Float = 1
        var animatedLayer: ObjectIdentifier?
        var hasStamps = false
        var x: Element? = start
        while let element = x {
            if let stop, ObjectIdentifier(element) == stop { break }
            x = element.parent
            let level = opacity ? Float(element.style.opacity) : 1
            guard let source = element.renderObject as? LoomLayer else {
                staticOpacity *= level
                continue
            }
            if !source.followStamps.isEmpty { hasStamps = true }
            if let scroll = source as? ScrollLayer, scroll.mirror == nil, scroll.contentStamp.serial != 0 { hasStamps = true }
            if opacity, animatedLayer == nil, !source.followStamps.isEmpty, animatesOpacity(source, element, own, appearing) {
                animatedLayer = ObjectIdentifier(source)
                animatedOpacity = level
            } else {
                staticOpacity *= level
            }
        }
        guard hasStamps, !paths.isEmpty else { return ([:], staticOpacity * animatedOpacity) }
        var desired: [String: CAAnimation] = [:]
        x = start
        while let element = x {
            if let stop, ObjectIdentifier(element) == stop { break }
            x = element.parent
            guard let source = element.renderObject as? LoomLayer else { continue }
            var tag: String?
            for (key, stamp) in source.followStamps where !skipsAppear(key, element, own, appearing) {
                guard let animation = source.animation(forKey: key) else { continue }
                if LoomNativeFollow.animatesOpacity(animation), animatedLayer != ObjectIdentifier(source) { continue }
                let mirrors = LoomNativeFollow.mirrors(of: animation, from: source, to: target, space: space, stamp: stamp, paths: paths, opacityFactor: staticOpacity)
                guard !mirrors.isEmpty else { continue }
                let name = tag ?? String(UInt(bitPattern: ObjectIdentifier(source).hashValue), radix: 36)
                tag = name
                let prefix = "\(LoomNativeFollow.keyPrefix)\(name).\(key).\(stamp.serial)"
                for (suffix, mirror) in mirrors { desired[prefix + suffix] = mirror }
            }
            guard transforms, let scroll = source as? ScrollLayer, scroll.mirror == nil, element !== ownContent else { continue }
            for key in scroll.content.animationKeys() ?? [] where key.hasPrefix(LoomView.revealKey) {
                guard let animation = scroll.content.animation(forKey: key) else { continue }
                let name = tag ?? String(UInt(bitPattern: ObjectIdentifier(source).hashValue), radix: 36)
                tag = name
                let prefix = "\(LoomNativeFollow.keyPrefix)\(name).content.\(key).\(scroll.contentStamp.serial)"
                for (suffix, mirror) in LoomNativeFollow.mirrors(of: animation, from: scroll.content, to: target, space: space, stamp: scroll.contentStamp, paths: LoomNativeFollow.contentPaths, opacityFactor: staticOpacity) {
                    desired[prefix + suffix] = mirror
                }
            }
        }
        return (desired, staticOpacity * animatedOpacity)
    }

    private func animatesOpacity(_ source: LoomLayer, _ element: Element, _ own: Element?, _ appearing: Element?) -> Bool {
        for (key, _) in source.followStamps where !skipsAppear(key, element, own, appearing) {
            if let animation = source.animation(forKey: key), LoomNativeFollow.animatesOpacity(animation) { return true }
        }
        return false
    }
}

extension LoomView {
    func hasStaticScale(from start: Element) -> Bool {
        var x: Element? = start
        while let element = x {
            let style = element.style
            if style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 { return true }
            x = element.parent
        }
        return false
    }

    func mediaContainerFrame(_ scroll: Element) -> CGRect {
        if nativesFollowAncestorScale, hasStaticScale(from: scroll) { return unposedFrameInRoot(scroll) }
        return renderer.layerFrame(scroll, in: renderer.root) ?? .zero
    }

    func applyContainerScale(_ container: LoomMediaScrollContainer, scroll: Element) {
        guard nativesFollowAncestorScale, let layer = container.layer else { return }
        setStaticScale(hasStaticScale(from: scroll) ? staticScale(from: scroll, target: layer) : CATransform3DIdentity, on: layer)
    }

    func staticScale(from start: Element, target: CALayer) -> CATransform3D {
        var result = CATransform3DIdentity
        guard let space = target.superlayer else { return result }
        var x: Element? = start
        while let element = x {
            x = element.parent
            let style = element.style
            let sx = style.scale * style.scaleX, sy = style.scale * style.scaleY
            guard sx != 1 || sy != 1, let source = element.renderObject as? LoomLayer, let geometry = LoomNativeFollow.Geometry(source: source, target: target, space: space) else { continue }
            result = CATransform3DConcat(result, geometry.relative(CATransform3DMakeScale(sx, sy, 1)))
        }
        return result
    }

    func setStaticScale(_ transform: CATransform3D, on layer: CALayer) {
        guard !CATransform3DEqualToTransform(layer.transform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }
}
