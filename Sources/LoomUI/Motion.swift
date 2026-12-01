import AppKit
import LoomCore

extension LoomCurve {
    static let standard = LoomCurve.spring(response: 0.5, bounce: 0)

    func timingFunction(_ name: String) -> CAMediaTimingFunction {
        switch name {
        case "linear": return CAMediaTimingFunction(name: .linear)
        case "easeIn": return CAMediaTimingFunction(name: .easeIn)
        case "easeOut": return CAMediaTimingFunction(name: .easeOut)
        case "easeInOut": return CAMediaTimingFunction(name: .easeInEaseOut)
        default: return CAMediaTimingFunction(name: .default)
        }
    }

    static func timingFunction(_ t: LoomTiming) -> CAMediaTimingFunction {
        switch t {
        case let .named(n): return LoomCurve.standard.timingFunction(n)
        case let .bezier(a, b, c, d): return CAMediaTimingFunction(controlPoints: Float(a), Float(b), Float(c), Float(d))
        }
    }

    func animation(keyPath: String, from: Any?, to: Any? = nil, additive: Bool = false) -> CAAnimation {
        let a: CABasicAnimation
        switch kind {
        case let .spring(mass, stiffness, damping, springDuration):
            let s = CASpringAnimation(keyPath: keyPath)
            s.mass = CGFloat(mass)
            s.stiffness = CGFloat(stiffness)
            s.damping = CGFloat(damping)
            if springDuration > 0 {
                s.duration = springDuration
                s.speed = Float(springDuration / duration)
                s.timingFunction = timingFunction("linear")
            } else {
                s.duration = s.settlingDuration
            }
            a = s
        case let .timing(name):
            a = CABasicAnimation(keyPath: keyPath)
            a.duration = duration
            a.timingFunction = timingFunction(name)
        case let .bezier(x1, y1, x2, y2):
            a = CABasicAnimation(keyPath: keyPath)
            a.duration = duration
            a.timingFunction = CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
        }
        a.fromValue = from
        if let to = to { a.toValue = to }
        if additive { a.isAdditive = true }
        return delay > 0 ? LoomCurve.afterCommit(a, delay: delay) : a
    }

    static func afterCommit(_ a: CAAnimation, delay: Double) -> CAAnimation {
        let total = delay + a.duration * (a.autoreverses ? 2 : 1) * Double(max(1, a.repeatCount)) / Double(a.speed)
        guard total.isFinite, total < 86_400 else {
            a.beginTime = CACurrentMediaTime() + delay
            a.fillMode = .backwards
            return a
        }
        a.beginTime = delay
        a.fillMode = .backwards
        let group = CAAnimationGroup()
        group.animations = [a]
        group.duration = total
        return group
    }
}

extension LoomLayer {
    static let animatableKeys: Set<String> = ["position", "bounds", "opacity", "transform", "backgroundColor", "cornerRadius", "borderWidth", "borderColor", "shadowOpacity", "shadowRadius", "shadowOffset"]

    static let colorKeys: Set<String> = ["backgroundColor", "borderColor"]

    static var actionShift: CGFloat = 0

    func curvedAction(forKey event: String, curve: LoomCurve) -> CAAction? {
        guard LoomLayer.animatableKeys.contains(event) else { return NSNull() }
        var from = (animatesFromModel ? self : presentation() ?? self).value(forKey: event)
        if event == "position", LoomLayer.actionShift != 0, let p = (from as? NSValue)?.pointValue {
            from = NSValue(point: CGPoint(x: p.x, y: p.y + LoomLayer.actionShift))
        }
        if event == "transform", let a = (from as? NSValue)?.caTransform3DValue {
            return LoomTransformAction(curve: curve, from: a)
        }
        let animation = curve.animation(keyPath: event, from: from)
        if event == "position" || event == "bounds",
           let recording = Renderer.glassMotionRecording, recording.layer == ObjectIdentifier(self) {
            LoomGlassPlacementMotion.recordInstallation(of: animation, at: recording.clock())
        }
        if event == "bounds", animatedImageMask != nil { return LoomBoundsAction(animation) }
        return animation
    }

    static func scaleAxis(_ a: CATransform3D, _ b: CATransform3D) -> (path: String, from: CGFloat)? {
        func plain(_ t: CATransform3D) -> Bool {
            t.m12 == 0 && t.m13 == 0 && t.m14 == 0 && t.m21 == 0 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 && t.m44 == 1
        }
        guard plain(a), plain(b), a.m41 == b.m41, a.m42 == b.m42, a.m43 == b.m43 else { return nil }
        if a.m22 == b.m22, a.m11 != b.m11 { return ("transform.scale.x", a.m11) }
        if a.m11 == b.m11, a.m22 != b.m22 { return ("transform.scale.y", a.m22) }
        return nil
    }
}

private final class LoomBoundsAction: NSObject, CAAction {
    let animation: CAAnimation

    init(_ animation: CAAnimation) { self.animation = animation }

    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        (object as? LoomLayer)?.add(animation, forKey: event)
    }
}

final class LoomTransformAction: NSObject, CAAction {
    let curve: LoomCurve
    let from: CATransform3D

    init(curve: LoomCurve, from: CATransform3D) {
        self.curve = curve
        self.from = from
    }

    func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable: Any]?) {
        guard let layer = anObject as? CALayer else { return }
        if let axis = LoomLayer.scaleAxis(from, layer.transform) {
            layer.add(curve.animation(keyPath: axis.path, from: NSNumber(value: Double(axis.from))), forKey: event)
        } else {
            layer.add(curve.animation(keyPath: event, from: NSValue(caTransform3D: from)), forKey: event)
        }
    }
}

extension Renderer {
    var structuralCurve: LoomCurve { flushCurve ?? LoomCurve(kind: .timing("easeOut"), duration: animation, delay: 0) }

    static let keyframePaths: [String: String] = ["opacity": "opacity", "scale": "transform.scale", "rotation": "transform.rotation.z", "x": "transform.translation.x", "y": "transform.translation.y", "width": "bounds.size.width", "height": "bounds.size.height", "scaleX": "transform.scale.x", "scaleY": "transform.scale.y", "shadowOpacity": "shadowOpacity", "blur": LoomBlur.keyPath]
    static let keyframeKeys: [String] = LoomKeyframes.tracks.map { "loom.kf." + $0 } + LoomKeyframes.colorTracks.map { "loom.kf." + $0 } + ["loom.kf.width.edge", "loom.kf.height.edge"]

    func applyKeyframes(_ e: Element, _ l: LoomLayer) {
        let frames = e.style.keyframes
        guard l.keyframes != frames else { return }
        if l.keyframes != nil {
            for key in Renderer.keyframeKeys { l.removeAnimation(forKey: key) }
            for sub in l.sublayers ?? [] where sub is LoomPathLayer { sub.removeAnimation(forKey: "loom.kf.foreground") }
            if l.keyframes?.values["reveal"] != nil, l.mask is LoomRevealMask { l.mask = nil }
            if let old = l.keyframes, old.values.keys.contains(where: LoomKeyframes.shapeTracks.contains) {
                for shape in Renderer.strokeShapes(l) {
                    for track in LoomKeyframes.shapeTracks { shape.removeAnimation(forKey: "loom.kf." + track) }
                }
            }
            if let old = l.keyframes, !old.lists.isEmpty || old.values["startAngle"] != nil {
                for target in Renderer.listTargets(l) {
                    for key in Renderer.listKeys { target.removeAnimation(forKey: key) }
                }
            }
            if l.hasFilters, e.style.blur == 0, l.animation(forKey: LoomBlur.animationKey) == nil { LoomBlur.remove(l) }
        }
        l.keyframes = frames
        guard let k = frames else { return }
        let limits = self.limits
        let scrubbed = e.style.scrub != nil
        let begin = scrubbed ? 1e-6 : 0
        let delay = scrubbed ? 0 : min(k.delay, limits.duration)
        let duration = min(k.duration, limits.duration)
        let main = LoomCurve.timingFunction(k.timing)
        let segments = k.curves.map { $0.map(LoomCurve.timingFunction) }
        func make(_ path: String, _ values: [Any], additive: Bool = false, track: String? = nil, sampled: [Double]? = nil) -> CAAnimation {
            let a = CAKeyframeAnimation(keyPath: path)
            a.values = values
            if let times = k.times, times.count == values.count { a.keyTimes = times.map { NSNumber(value: $0) } }
            let n = max(1, values.count - 1)
            if let sampled, sampled.count == values.count {
                a.keyTimes = sampled.map { NSNumber(value: $0) }
                a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .linear), count: n)
            } else if let track, let own = k.trackCurves[track] {
                a.timingFunctions = Array(repeating: LoomCurve.timingFunction(own), count: n)
            } else if let segments = segments, !segments.isEmpty {
                a.timingFunctions = (0..<n).map { segments[min($0, segments.count - 1)] }
            } else {
                a.timingFunctions = Array(repeating: main, count: n)
            }
            a.isAdditive = additive
            a.duration = duration
            a.repeatCount = scrubbed ? 0 : min(k.repeatCount, limits.repeats)
            a.autoreverses = k.autoreverse && !scrubbed
            if a.repeatCount == .infinity { a.isRemovedOnCompletion = false }
            if scrubbed {
                a.isRemovedOnCompletion = false
                a.fillMode = .both
            }
            if begin > 0 { a.beginTime = begin }
            if let since = k.since, !scrubbed {
                a.beginTime = l.convertTime(since, from: nil) + delay
                a.fillMode = .backwards
                return a
            }
            return delay > 0 ? LoomCurve.afterCommit(a, delay: delay) : a
        }
        let anchored = e.style.anchor != .null
        var shapes: [CAShapeLayer]?
        for (track, values) in k.values {
            if track == "reveal" {
                if let text = l as? TextLayer, let box = text.box, l.mask == nil || l.mask is LoomRevealMask {
                    let total = box.string.length
                    let from = max(0, min(total, Int((values.first ?? 0).rounded()))), to = max(0, min(total, Int((values.last ?? 0).rounded())))
                    let origin = TextLayer.origin(box, bounds: l.bounds, inset: text.inset, align: text.align)
                    let step = max(1, abs(to - from) / 256)
                    var counts = Array(stride(from: from, to: to, by: from <= to ? step : -step))
                    counts.append(to)
                    let paths = counts.map { box.revealPath($0, origin: origin, bounds: l.bounds) }
                    let mask = (l.mask as? LoomRevealMask) ?? LoomRevealMask()
                    mask.frame = l.bounds
                    mask.fillColor = LoomTheme.rgb(0)
                    mask.path = paths.last
                    if l.mask !== mask { l.mask = mask }
                    if paths.count > 1 { mask.add(LoomRevealMask.discrete(make("path", paths, track: track)), forKey: "loom.kf.reveal") }
                }
                continue
            }
            if LoomKeyframes.shapeTracks.contains(track) {
                if shapes == nil { shapes = Renderer.strokeShapes(l) }
                let numbers = values.map { NSNumber(value: track == "lineDashPhase" ? $0 : (track == "lineWidth" ? max(0, $0) : min(1, max(0, $0)))) }
                for shape in shapes ?? [] { shape.add(make(track, numbers, track: track), forKey: "loom.kf." + track) }
                continue
            }
            if track == "startAngle" {
                for gradient in Renderer.gradientLayers(l) where Renderer.isConic(gradient) {
                    let segment: (Int) -> CAMediaTimingFunction = { i in
                        if let own = k.trackCurves[track] { return LoomCurve.timingFunction(own) }
                        if let segments, !segments.isEmpty { return segments[min(i, segments.count - 1)] }
                        return main
                    }
                    let (points, times) = Renderer.conicSamples(values, times: k.times, center: gradient.startPoint, curve: segment)
                    gradient.add(make("endPoint", points, track: track, sampled: times), forKey: "loom.kf.startAngle")
                }
                continue
            }
            guard let path = Renderer.keyframePaths[track] else { continue }
            if track == "blur" {
                if !l.hasFilters { LoomBlur.install(l, radius: 0) }
                LoomBlur.animate(l, make(path, values.map { NSNumber(value: min(Double(limits.blur), max(0, $0))) }, track: track), key: LoomBlur.keyframeKey)
                continue
            }
            l.add(make(path, values.map { NSNumber(value: track == "rotation" ? $0 * .pi / 180 : $0) }, track: track), forKey: "loom.kf." + track)
            if !anchored, track == "width" || track == "height" {
                let horizontal = track == "width"
                let size = horizontal ? l.bounds.width : l.bounds.height
                let anchor = horizontal ? l.anchorPoint.x : l.anchorPoint.y
                l.add(make(horizontal ? "position.x" : "position.y", values.map { NSNumber(value: ($0 - Double(size)) * Double(anchor)) }, additive: true, track: track), forKey: "loom.kf.\(track).edge")
            }
        }
        for (track, values) in k.colors {
            let colors = values.map { ColorRef($0).map { theme.color($0, default: "text") } ?? CGColor.clear }
            if track == "foreground", let shape = l.sublayers?.first(where: { $0 is LoomPathLayer }) {
                shape.add(make("fillColor", colors, track: track), forKey: "loom.kf.foreground")
            } else if track == "background" || e.kind == .rect || e.kind == .circle || e.kind == .divider {
                l.add(make("backgroundColor", colors, track: track), forKey: "loom.kf." + track)
            }
        }
        for (track, values) in k.lists {
            switch track {
            case "gradientColors":
                let frames = values.compactMap { $0.asList }.map { list -> [CGColor] in
                    let c = list.map { theme.color(ColorRef($0), default: "clear") }
                    return c.count == 1 ? [c[0], c[0]] : c
                }
                guard let first = frames.first, frames.allSatisfy({ $0.count == first.count }) else { continue }
                for gradient in Renderer.gradientLayers(l) where gradient.colors?.count == first.count {
                    gradient.add(make("colors", frames, track: track), forKey: "loom.kf.gradientColors")
                }
            case "gradientStops":
                let frames = values.compactMap { $0.asList }.map { $0.map { NSNumber(value: $0.asDouble ?? 0) } }
                guard let first = frames.first, frames.allSatisfy({ $0.count == first.count }) else { continue }
                for gradient in Renderer.gradientLayers(l) where gradient.colors?.count == first.count {
                    gradient.add(make("locations", frames, track: track), forKey: "loom.kf.gradientStops")
                }
            case "path":
                var paths = values.compactMap { $0.asString.flatMap(LoomEffects.path) }
                guard paths.count == values.count else { continue }
                let target: CAShapeLayer
                if let mask = Renderer.pathMask(l) {
                    target = mask
                } else if let shape = Renderer.pathLayers(l).first, let own = LoomEffects.path(e.style.pathData) {
                    var t = LoomEffects.fit(own.boundingBoxOfPath, in: l.bounds)
                    paths = paths.compactMap { $0.copy(using: &t) }
                    target = shape
                } else {
                    continue
                }
                let count = LoomSurfaceValues.elementCount(paths[0])
                let a = make("path", paths, track: track)
                target.add(paths.allSatisfy({ LoomSurfaceValues.elementCount($0) == count }) ? a : LoomRevealMask.discrete(a), forKey: "loom.kf.path")
            default:
                continue
            }
        }
    }

    static func isConic(_ g: CAGradientLayer) -> Bool {
        if #available(macOS 10.14, *) { return g.type == .conic }
        return false
    }

    static let listKeys = ["loom.kf.path", "loom.kf.gradientColors", "loom.kf.gradientStops", "loom.kf.startAngle"]

    static func pathMask(_ l: CALayer) -> LoomPathMask? {
        (l.mask as? LoomPathMask) ?? (l.mask?.mask as? LoomPathMask)
    }

    static func gradientLayers(_ l: LoomLayer) -> [LoomGradientLayer] {
        let hosts: [CALayer] = l.paintHost !== l ? [l, l.paintHost] : [l]
        return hosts.flatMap { ($0.sublayers ?? []).compactMap { $0 as? LoomGradientLayer } }
    }

    static func listTargets(_ l: LoomLayer) -> [CALayer] {
        var out: [CALayer] = gradientLayers(l) as [CALayer]
        if let mask = pathMask(l) { out.append(mask) }
        out += pathLayers(l) as [CALayer]
        return out
    }

    static func pathLayers(_ l: LoomLayer) -> [LoomPathLayer] {
        let hosts: [CALayer] = l.paintHost !== l ? [l, l.paintHost] : [l]
        return hosts.flatMap { ($0.sublayers ?? []).compactMap { $0 as? LoomPathLayer } }
    }

    static func conicSamples(_ angles: [Double], times: [Double]?, center: CGPoint, curve: (Int) -> CAMediaTimingFunction) -> ([NSValue], [Double]) {
        let count = angles.count
        let keys = times.flatMap { $0.count == count ? $0 : nil } ?? (0..<count).map { Double($0) / Double(max(1, count - 1)) }
        func point(_ a: Double) -> NSValue { NSValue(point: LoomEffects.conicEnd(center, angle: CGFloat(a))) }
        var points = [point(angles[0])]
        var out = [keys[0]]
        for i in 0..<(count - 1) {
            let f = curve(i)
            var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
            f.getControlPoint(at: 1, values: &c1)
            f.getControlPoint(at: 2, values: &c2)
            let linear = c1 == [0, 0] && c2 == [1, 1]
            let delta = angles[i + 1] - angles[i]
            let n = min(48, max(linear ? 1 : 8, Int((abs(delta) / (.pi / 12) - 1e-9).rounded(.up))))
            for j in 1...n {
                let u = Double(j) / Double(n)
                let eased = linear ? u : LoomTransformComposer.bezier(Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1]), u)
                points.append(point(angles[i] + delta * eased))
                out.append(keys[i] + (keys[i + 1] - keys[i]) * u)
            }
        }
        return (points, out)
    }

    static func strokeShapes(_ l: LoomLayer) -> [CAShapeLayer] {
        var out: [CAShapeLayer] = []
        var hosts: [CALayer] = [l]
        if l.paintHost !== l { hosts.append(l.paintHost) }
        for host in hosts {
            for sub in host.sublayers ?? [] {
                if let shape = sub as? LoomPathLayer, !out.contains(where: { $0 === shape }) {
                    out.append(shape)
                } else if let border = sub as? LoomBorderLayer, border.strokeColor != nil {
                    out.append(border)
                } else if let vector = sub as? LoomVectorLayer {
                    out.append(contentsOf: vector.strokeLayers)
                }
            }
        }
        if let mask = pathMask(l), mask.strokeColor != nil { out.append(mask) }
        return out
    }

    func collectMatched(_ removed: [Element], retiring: Bool, exitsRetire: Bool = false) {
        var found: [String: (CGRect, LoomLayer?)] = [:]
        swap(&found, &matched)
        found.removeAll(keepingCapacity: true)
        func visit(_ e: Element, _ retiring: Bool) {
            if !e.style.matchedGeometry.isEmpty, let l = e.renderObject as? LoomLayer, l.superlayer != nil {
                let p = l.presentation() ?? l
                let frame = (p.superlayer ?? l.superlayer!).convert(p.frame, to: root)
                found[e.style.matchedGeometry] = (frame, retiring ? l : nil)
            }
            for child in e.children { visit(child, retiring) }
        }
        for root in removed {
            visit(root, retiring || exitsRetire && (Renderer.hasExit(root) || Renderer.ownFade(root) != nil))
        }
        swap(&found, &matched)
    }

    func moveMatched(_ e: Element, _ l: LoomLayer, host: CALayer) -> Bool {
        let id = e.style.matchedGeometry
        guard !id.isEmpty, !matched.isEmpty else { return false }
        var all: [String: (CGRect, LoomLayer?)] = [:]
        swap(&all, &matched)
        let taken = all.removeValue(forKey: id)
        swap(&all, &matched)
        guard let (from, old) = taken else { return false }
        if let old = old {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            old.removeAllAnimations()
            old.isHidden = true
            CATransaction.commit()
        }
        let start = host.convert(from, from: root)
        let curve = e.style.animationCurve ?? (animation > 0 && e.style.animation == 0 ? LoomCurve(kind: .timing("default"), duration: animation, delay: 0) : LoomCurve.standard)
        let position = curve.animation(keyPath: "position", from: NSValue(point: CGPoint(x: start.midX, y: start.midY)))
        let size = curve.animation(keyPath: "bounds.size", from: NSValue(size: start.size))
        if blendingGlassGroupCount > 0 {
            let now = glassPlacementClock()
            LoomGlassPlacementMotion.recordInstallation(of: position, at: now)
            LoomGlassPlacementMotion.recordInstallation(of: size, at: now)
        }
        l.add(position, forKey: "loom.matched.position")
        l.add(size, forKey: "loom.matched.size")
        if !revealShifts.isEmpty { followReveal(e, l) }
        return true
    }

    func springReveal(_ s: ScrollLayer, from: CGFloat, to: CGFloat, pager: Element? = nil, shift: CGFloat = 0) {
        let scale = max(1, s.contentsScale)
        var start = (-from * scale).rounded() / scale
        if s.content.animation(forKey: LoomView.revealKey) != nil, let p = s.content.presentation() { start = p.position.x - shift }
        let from = -start
        s.cancelReveal()
        let a = LoomView.revealSpring("position.x")
        a.speed = Float(a.duration / (pager == nil ? LoomView.revealDuration : LoomPaging.settleDuration))
        a.fromValue = start
        a.toValue = s.content.position.x
        a.isRemovedOnCompletion = true
        a.delegate = LoomRevealDelegate { [weak s, weak pager, weak self] finished in
            guard let s, s.revealFrom != nil, s.content.animation(forKey: LoomView.revealKey) == nil else { return }
            s.revealFrom = nil
            if finished, let pager { self?.onPagerSettled?(pager) }
        }
        s.content.add(a, forKey: LoomView.revealKey)
        s.noteContentMotion()
        s.revealFrom = CGPoint(x: from, y: 0)
        s.revealTarget = to
        revealShifts[ObjectIdentifier(s)] = from - to
    }

    private func followReveal(_ e: Element, _ l: LoomLayer) {
        var p = e.parent
        while let x = p {
            if x.kind == .hscroll, let s = x.renderObject as? ScrollLayer, let shift = revealShifts[ObjectIdentifier(s)] {
                let a = LoomView.revealSpring("position.x")
                a.speed = Float(a.duration / LoomView.revealDuration)
                a.fromValue = shift
                a.toValue = 0
                a.isAdditive = true
                l.add(a, forKey: "loom.matched.reveal")
                return
            }
            p = x.parent
        }
    }
}

extension LoomLayer {
    func pixelStepAction(forKey event: String, curve: LoomCurve) -> CAAction? {
        if case .spring = curve.kind { return nil }
        return LoomPixelStepAction(curve: curve, from: (presentation() ?? self).value(forKey: event))
    }
}

final class LoomPixelStepAction: NSObject, CAAction {
    let curve: LoomCurve
    let from: Any?

    init(curve: LoomCurve, from: Any?) {
        self.curve = curve
        self.from = from
    }

    static func controlPoints(_ curve: LoomCurve) -> (Double, Double, Double, Double) {
        let f: CAMediaTimingFunction
        switch curve.kind {
        case let .timing(name): f = LoomCurve.standard.timingFunction(name)
        case let .bezier(a, b, c, d): return (a, b, c, d)
        case .spring: f = CAMediaTimingFunction(name: .linear)
        }
        var p1: [Float] = [0, 0], p2: [Float] = [0, 0]
        f.getControlPoint(at: 1, values: &p1)
        f.getControlPoint(at: 2, values: &p2)
        return (Double(p1[0]), Double(p1[1]), Double(p2[0]), Double(p2[1]))
    }

    static func time(forProgress y: Double, _ c: (Double, Double, Double, Double)) -> Double {
        func bez(_ u: Double, _ a: Double, _ b: Double) -> Double { 3 * a * u * (1 - u) * (1 - u) + 3 * b * u * u * (1 - u) + u * u * u }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let u = (lo + hi) / 2
            if bez(u, c.1, c.3) < y { lo = u } else { hi = u }
        }
        return bez((lo + hi) / 2, c.0, c.2)
    }

    struct TrackKey: Hashable {
        let keyPath: String
        let from: Double
        let to: Double
        let scale: CGFloat
        let curve: LoomCurve
    }

    static var tracks: [TrackKey: CAAnimation] = [:]

    static func track(keyPath: String, from: Double, to: Double, scale: CGFloat, curve: LoomCurve) -> CAAnimation? {
        let key = TrackKey(keyPath: keyPath, from: from, to: to, scale: scale, curve: curve)
        if let cached = tracks[key] { return cached }
        let made = makeTrack(keyPath: keyPath, from: from, to: to, scale: scale, curve: curve)
        if let made = made {
            if tracks.count >= 64 { tracks.removeAll(keepingCapacity: true) }
            tracks[key] = made
        }
        return made
    }

    static func makeTrack(keyPath: String, from: Double, to: Double, scale: CGFloat, curve: LoomCurve) -> CAAnimation? {
        let s = Double(max(1, scale))
        let a0 = (from * s).rounded() / s, a1 = (to * s).rounded() / s
        guard a0 != a1, to != from else { return nil }
        let c = controlPoints(curve)
        let step = (a1 > a0 ? 1 : -1) / s
        let count = Int(((a1 - a0) / step).rounded())
        guard count > 0, count <= 4096 else { return nil }
        var values: [NSNumber] = [NSNumber(value: a0)]
        var times: [NSNumber] = [0]
        for k in 1...count {
            let mid = a0 + step * (Double(k) - 0.5)
            let y = min(1, max(0, (mid - from) / (to - from)))
            times.append(NSNumber(value: time(forProgress: y, c)))
            values.append(NSNumber(value: a0 + step * Double(k)))
        }
        times.append(1)
        let k = CAKeyframeAnimation(keyPath: keyPath)
        k.calculationMode = .discrete
        k.values = values
        k.keyTimes = times
        k.duration = curve.duration
        return curve.delay > 0 ? LoomCurve.afterCommit(k, delay: curve.delay) : k
    }

    func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable: Any]?) {
        guard let layer = anObject as? CALayer else { return }
        let scale = layer.contentsScale
        if event == "transform", let a = (from as? NSValue)?.caTransform3DValue {
            let b = layer.transform
            var t = a
            t.m41 = b.m41
            t.m42 = b.m42
            guard CATransform3DEqualToTransform(t, b) else {
                layer.add(curve.animation(keyPath: event, from: NSValue(caTransform3D: a)), forKey: event)
                return
            }
            if let x = LoomPixelStepAction.track(keyPath: "transform.translation.x", from: Double(a.m41), to: Double(b.m41), scale: scale, curve: curve) { layer.add(x, forKey: "transform.x") }
            if let y = LoomPixelStepAction.track(keyPath: "transform.translation.y", from: Double(a.m42), to: Double(b.m42), scale: scale, curve: curve) { layer.add(y, forKey: "transform.y") }
        } else if event == "position", let a = (from as? NSValue)?.pointValue {
            let b = layer.position
            if let x = LoomPixelStepAction.track(keyPath: "position.x", from: Double(a.x), to: Double(b.x), scale: scale, curve: curve) { layer.add(x, forKey: "position.x") }
            if let y = LoomPixelStepAction.track(keyPath: "position.y", from: Double(a.y), to: Double(b.y), scale: scale, curve: curve) { layer.add(y, forKey: "position.y") }
        }
    }
}
