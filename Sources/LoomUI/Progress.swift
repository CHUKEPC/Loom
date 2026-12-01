import AppKit
import LoomCore

enum ProgressCurve: Equatable {
    case linear, easeOut, easeInOut
    case hermite(CGFloat, CGFloat)

    func callAsFunction(_ t: CGFloat) -> CGFloat {
        switch self {
        case .linear: return t
        case .easeOut: return 1 - pow(1 - t, 3)
        case .easeInOut: return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        case let .hermite(a, b):
            let t2 = t * t, t3 = t2 * t
            return (t3 - 2 * t2 + t) * a + (-2 * t3 + 3 * t2) + (t3 - t2) * b
        }
    }
}

struct ProgressTrack: Equatable {
    var from: CGFloat
    var to: CGFloat
    var start: CFTimeInterval
    var delay: Double
    var duration: Double
    var curve: ProgressCurve

    func value(at time: CFTimeInterval) -> CGFloat {
        let t = duration <= 0 ? 1 : min(1, max(0, CGFloat((time - start - delay) / duration)))
        return from + (to - from) * curve(t)
    }

    func isFinished(at time: CFTimeInterval) -> Bool { time >= end }
    var end: CFTimeInterval { start + delay + duration }
}

struct RadialSegment: Equatable {
    var from: CGPoint
    var to: CGPoint

    func interpolated(to o: RadialSegment, _ t: CGFloat) -> RadialSegment {
        RadialSegment(from: CGPoint(x: from.x + (o.from.x - from.x) * t, y: from.y + (o.from.y - from.y) * t), to: CGPoint(x: to.x + (o.to.x - to.x) * t, y: to.y + (o.to.y - to.y) * t))
    }

    var length: CGFloat { hypot(to.x - from.x, to.y - from.y) }
}

struct RadialGlyphGeometry {
    let stem: RadialSegment
    let first: RadialSegment
    let second: RadialSegment
    let lineWidth: CGFloat

    static func arrow(_ d: CGFloat) -> RadialGlyphGeometry {
        let f = d / 50
        let head = 15 * f, length = 18 * f, offset = 1 * f
        let tip = CGPoint(x: d / 2, y: d / 2 + length / 2 + offset)
        return RadialGlyphGeometry(
            stem: RadialSegment(from: CGPoint(x: d / 2, y: d / 2 - length / 2 + offset), to: CGPoint(x: d / 2, y: d / 2 + length / 2 - 1 + offset)),
            first: RadialSegment(from: CGPoint(x: d / 2 - head / 2, y: d / 2 + length / 2 - head / 2 + offset), to: tip),
            second: RadialSegment(from: CGPoint(x: d / 2 + head / 2, y: d / 2 + length / 2 - head / 2 + offset), to: tip),
            lineWidth: d < 24 ? 1.3 : 2)
    }

    static func ringPathDiameter(_ d: CGFloat, lineWidth: CGFloat, twist: Bool) -> CGFloat {
        twist ? d - lineWidth - lineWidth * lineWidth : d - lineWidth
    }

    static func ringInnerRadius(_ d: CGFloat, lineWidth: CGFloat, twist: Bool) -> CGFloat {
        ringPathDiameter(d, lineWidth: lineWidth, twist: twist) / 2 - lineWidth / 2
    }

    static func cross(_ d: CGFloat, innerRadius: CGFloat) -> RadialGlyphGeometry {
        let size = min(d < 40 ? 9 : 14, max(0, innerRadius - 1 - 1) * sqrt(2))
        let c = CGPoint(x: d / 2, y: d / 2)
        return RadialGlyphGeometry(
            stem: RadialSegment(from: c, to: c),
            first: RadialSegment(from: CGPoint(x: c.x - size / 2, y: c.y - size / 2), to: CGPoint(x: c.x + size / 2, y: c.y + size / 2)),
            second: RadialSegment(from: CGPoint(x: c.x + size / 2, y: c.y - size / 2), to: CGPoint(x: c.x - size / 2, y: c.y + size / 2)),
            lineWidth: 2)
    }

    static func morph(_ d: CGFloat, innerRadius: CGFloat, value: CGFloat) -> RadialGlyphGeometry {
        let a = arrow(d), x = cross(d, innerRadius: innerRadius)
        return RadialGlyphGeometry(stem: a.stem.interpolated(to: x.stem, value), first: a.first.interpolated(to: x.first, value), second: a.second.interpolated(to: x.second, value), lineWidth: a.lineWidth + (x.lineWidth - a.lineWidth) * value)
    }

}

struct RadialFlowPath {
    let points: [CGPoint]
    let distances: [CGFloat]
    let stemLength: CGFloat
    let entryDistance: CGFloat
    let entryAngle: CGFloat
    let radius: CGFloat
    let arrowLineWidth: CGFloat
    let diameter: CGFloat

    var handoffProgress: CGFloat { stemLength / (2 * .pi * radius) }
    var total: CGFloat { distances[distances.count - 1] }

    static func make(diameter d: CGFloat, center rc: CGPoint, radius: CGFloat) -> RadialFlowPath {
        let f = d / 50
        let c = CGPoint(x: d / 2, y: d / 2)
        let arrow = RadialGlyphGeometry.arrow(d)
        func design(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * f, y: c.y + y * f) }
        let tip = arrow.first.to
        let curveStart = design(-18.283, 11.771)
        var lastControl = design(-19.755, 9.240)
        var entry = design(-20.299, 7.769)
        let entryAngle = atan2(entry.y - rc.y, entry.x - rc.x)
        let projected = CGPoint(x: rc.x + cos(entryAngle) * radius, y: rc.y + sin(entryAngle) * radius)
        lastControl = CGPoint(x: lastControl.x + projected.x - entry.x, y: lastControl.y + projected.y - entry.y)
        entry = projected
        var points: [CGPoint] = [arrow.stem.from, arrow.stem.to, tip]
        func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) {
            for step in 1...48 {
                let t = CGFloat(step) / 48, u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, cc = 3 * u * t * t, dd = t * t * t
                points.append(CGPoint(x: a * p0.x + b * p1.x + cc * p2.x + dd * p3.x, y: a * p0.y + b * p1.y + cc * p2.y + dd * p3.y))
            }
        }
        cubic(tip, design(0, 21.719), design(-12.189, 21.021), curveStart)
        cubic(curveStart, design(-19.07, 10.577), lastControl, entry)
        let entryIndex = points.count - 1
        for step in 1...180 {
            let a = entryAngle + CGFloat(step) / 180 * 2 * .pi
            points.append(CGPoint(x: rc.x + cos(a) * radius, y: rc.y + sin(a) * radius))
        }
        var distances: [CGFloat] = [0]
        for i in 1..<points.count { distances.append(distances[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)) }
        return RadialFlowPath(points: points, distances: distances, stemLength: arrow.stem.length, entryDistance: distances[entryIndex], entryAngle: entryAngle, radius: radius, arrowLineWidth: arrow.lineWidth, diameter: d)
    }

    func point(at distance: CGFloat) -> CGPoint {
        let distance = min(max(0, distance), distances[distances.count - 1])
        var low = 0, high = distances.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if distances[middle] <= distance { low = middle } else { high = middle }
        }
        let span = distances[high] - distances[low]
        let t = span > 0 ? (distance - distances[low]) / span : 0
        let a = points[low], b = points[high]
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    func segment(from start: CGFloat, to end: CGFloat) -> [CGPoint] {
        var result = [point(at: start)]
        for i in distances.indices where distances[i] > start && distances[i] < end { result.append(points[i]) }
        result.append(point(at: end))
        return result
    }

    func travel(_ value: CGFloat) -> CGFloat { value * entryDistance }
}

enum RadialGlyph: Hashable {
    case none, remote, fetching, impossible, play, success, icon(String)

    init(_ s: String, icon: String) {
        switch s {
        case "remote", "download": self = .remote
        case "fetching", "loading", "cancel": self = .fetching
        case "impossible", "impossibleFetching": self = .impossible
        case "play": self = .play
        case "success", "done", "check": self = .success
        case "icon": self = icon.isEmpty ? .none : .icon(icon)
        default: self = .none
        }
    }

    var isFetching: Bool { self == .fetching || self == .impossible }
}

struct RadialState: Equatable {
    var glyph: RadialGlyph
    var progress: CGFloat
    var force: Bool
}

struct RadialProgressModel {
    var diameter: CGFloat = 40
    var lineWidth: CGFloat = 2
    var twist = true
    var clockwise = true
    var hasCancelIcon = false
    var scale: CGFloat = 2

    var state = RadialState(glyph: .none, progress: 0, force: false)
    var targetProgress: CGFloat = 0
    var displayedProgress: CGFloat = 0
    var progressTrack: ProgressTrack?
    var ringAlpha: CGFloat = 0
    var ringTrack: ProgressTrack?
    var morph: CGFloat = 0
    var morphTrack: ProgressTrack?
    var swapFrom: RadialGlyph?
    var swapFromMorph: CGFloat?
    var swapTrack: ProgressTrack?
    var flowValue: CGFloat = 0
    var flowTrack: ProgressTrack?
    var flow: RadialFlowPath?

    var rotating = false
    var rotationBegin: CFTimeInterval = 0
    var rotationFrom: CGFloat = 0
    var rotationPhase: CGFloat = 0
    var rotationStart: CFTimeInterval?

    static let morphDuration = 0.3, swapDuration = 0.22, ringDuration = 0.22, progressDuration = 0.2, flowDuration = 0.4
    static let rotationSpeed = CGFloat.pi

    var innerRadius: CGFloat { RadialGlyphGeometry.ringInnerRadius(diameter, lineWidth: lineWidth, twist: twist) }
    var ringCenter: CGPoint { CGPoint(x: diameter / 2, y: (diameter / 2 * scale).rounded(.down) / scale) }
    var ringRadius: CGFloat { RadialGlyphGeometry.ringPathDiameter(diameter, lineWidth: lineWidth, twist: twist) / 2 }

    mutating func flowPath() -> RadialFlowPath {
        if let f = flow, f.diameter == diameter, f.radius == ringRadius { return f }
        let f = RadialRaster.flowPath(diameter: diameter, center: ringCenter, radius: ringRadius)
        flow = f
        return f
    }

    func morphValue(_ g: RadialGlyph) -> CGFloat? {
        guard !hasCancelIcon else { return nil }
        switch g {
        case .remote: return 0
        case .fetching: return 1
        default: return nil
        }
    }

    var canFlow: Bool { diameter >= 24 && !hasCancelIcon && clockwise }
    var isFlowing: Bool { flowTrack != nil || flowValue > 0 }
    var isFlowingIn: Bool { (flowTrack?.to ?? 0) >= 1 }
    var isAnimating: Bool { progressTrack != nil || ringTrack != nil || morphTrack != nil || swapTrack != nil || flowTrack != nil }

    func sameKind(_ a: RadialGlyph, _ b: RadialGlyph) -> Bool { a == b }

    mutating func set(_ new: RadialState, animated requested: Bool, at time: CFTimeInterval, reduceMotion: Bool) {
        let previous = state.glyph
        state = new
        advance(to: time)
        let kindChanged = !sameKind(previous, new.glyph)
        let animated = requested && kindChanged
        let reduce = animated && reduceMotion
        let restingArrow = previous == .remote && morphTrack == nil && swapTrack == nil && morph == 0 && ringAlpha == 0
        if animated, !reduce, canFlow, new.glyph == .fetching, isFlowing || restingArrow {
            let remaining = 1 - flowValue
            let path = flowPath()
            let endSlope = RadialProgressModel.rotationSpeed * path.radius * CGFloat(RadialProgressModel.flowDuration) / max(1, path.entryDistance)
            let curve: ProgressCurve = flowValue == 0 ? .hermite(1.2, min(2, endSlope)) : .easeOut
            flowTrack = ProgressTrack(from: flowValue, to: 1, start: time, delay: 0, duration: RadialProgressModel.flowDuration * Double(max(0.35, remaining)), curve: curve)
        } else if animated, !reduce, isFlowing, new.glyph == .remote {
            flowTrack = ProgressTrack(from: flowValue, to: 0, start: time, delay: 0, duration: RadialProgressModel.flowDuration * Double(max(0.35, flowValue)), curve: .easeOut)
        } else if kindChanged {
            flowTrack = nil
            flowValue = 0
        }
        if animated, !reduce, swapTrack == nil, morphValue(previous) != nil, let to = morphValue(new.glyph) {
            morphTrack = ProgressTrack(from: morph, to: to, start: time, delay: 0, duration: RadialProgressModel.morphDuration * Double(max(0.35, abs(to - morph))), curve: .easeOut)
        } else if animated {
            swapFromMorph = morphValue(previous) != nil && swapTrack == nil ? morph : nil
            morphTrack = nil
            morph = morphValue(new.glyph) ?? (new.glyph.isFetching ? 1 : 0)
            swapFrom = previous
            swapTrack = ProgressTrack(from: 0, to: 1, start: time, delay: 0, duration: RadialProgressModel.swapDuration, curve: .easeOut)
        } else if kindChanged {
            morphTrack = nil
            swapFrom = nil
            swapFromMorph = nil
            swapTrack = nil
            morph = morphValue(new.glyph) ?? (new.glyph.isFetching ? 1 : 0)
        }
        if new.glyph.isFetching {
            let target = twist ? max(new.progress, 0.05) : new.progress
            if new.glyph == .fetching && isFlowingIn {
                targetProgress = target
            } else {
                let entering = !previous.isFetching
                if entering && !animated {
                    displayedProgress = 0
                    progressTrack = nil
                }
                if new.force {
                    displayedProgress = target
                    progressTrack = nil
                }
                let difference = target - displayedProgress
                if (clockwise && difference > 0) || (!clockwise && difference != 0) {
                    progressTrack = ProgressTrack(from: displayedProgress, to: target, start: time, delay: 0, duration: RadialProgressModel.progressDuration, curve: .linear)
                } else {
                    progressTrack = nil
                    displayedProgress = target
                }
                targetProgress = target
                if animated && ringAlpha < 1 {
                    ringTrack = ProgressTrack(from: ringAlpha, to: 1, start: time, delay: 0, duration: RadialProgressModel.ringDuration, curve: .easeOut)
                } else if let r = ringTrack, r.to >= 1 {
                    ringTrack = r
                } else {
                    ringTrack = nil
                    ringAlpha = 1
                }
                rotate(true, at: time)
            }
        } else {
            targetProgress = 0
            if animated && ringAlpha > 0 {
                if new.glyph == .remote {
                    progressTrack = ProgressTrack(from: displayedProgress, to: 0, start: time, delay: 0, duration: RadialProgressModel.morphDuration, curve: .easeOut)
                    ringTrack = ProgressTrack(from: ringAlpha, to: 0, start: time, delay: 0.08, duration: RadialProgressModel.ringDuration, curve: .easeInOut)
                } else {
                    progressTrack = ProgressTrack(from: displayedProgress, to: 1, start: time, delay: 0, duration: RadialProgressModel.progressDuration, curve: .easeOut)
                    ringTrack = ProgressTrack(from: ringAlpha, to: 0, start: time, delay: RadialProgressModel.progressDuration * 0.6, duration: RadialProgressModel.ringDuration, curve: .easeInOut)
                }
            } else {
                progressTrack = nil
                ringTrack = nil
                displayedProgress = 0
                ringAlpha = 0
                rotate(false, at: time)
            }
        }
    }

    mutating func rotate(_ on: Bool, at time: CFTimeInterval, explicit: Bool = false) {
        if on {
            if rotationStart == nil { rotationStart = time }
        } else {
            rotationStart = nil
            rotationPhase = 0
        }
        if on, twist {
            guard !rotating else { return }
            rotating = true
            rotationBegin = time
            rotationFrom = rotationPhase
        } else if !on {
            rotating = false
        }
    }

    mutating func completeFlow(at time: CFTimeInterval) {
        let path = flowPath()
        flowValue = 0
        ringTrack = nil
        ringAlpha = 1
        displayedProgress = path.handoffProgress
        if abs(targetProgress - path.handoffProgress) > 0.001 {
            progressTrack = ProgressTrack(from: path.handoffProgress, to: targetProgress, start: time, delay: 0, duration: 0.3, curve: .easeOut)
        } else {
            progressTrack = nil
            displayedProgress = targetProgress
        }
        rotate(false, at: time)
        rotationPhase = path.entryAngle + .pi / 2
        rotate(true, at: time)
    }

    mutating func advance(to time: CFTimeInterval) {
        if let a = flowTrack {
            flowValue = a.value(at: time)
            if a.isFinished(at: time) {
                flowTrack = nil
                if a.to >= 1, state.glyph == .fetching {
                    completeFlow(at: a.end)
                } else {
                    flowValue = 0
                }
            }
        }
        if let a = progressTrack {
            displayedProgress = a.value(at: time)
            if a.isFinished(at: time) { progressTrack = nil }
        }
        if let a = ringTrack {
            ringAlpha = a.value(at: time)
            if a.isFinished(at: time) {
                ringTrack = nil
                if ringAlpha <= 0 {
                    displayedProgress = 0
                    progressTrack = nil
                    rotate(false, at: a.end)
                }
            }
        }
        if let a = morphTrack {
            morph = a.value(at: time)
            if a.isFinished(at: time) { morphTrack = nil }
        }
        if let a = swapTrack, a.isFinished(at: time) {
            swapTrack = nil
            swapFrom = nil
            swapFromMorph = nil
        }
    }

    var horizon: CFTimeInterval {
        [progressTrack?.end, ringTrack?.end, morphTrack?.end, swapTrack?.end, flowTrack.map { $0.end + 0.3 }].compactMap { $0 }.max() ?? 0
    }
}

struct RadialFrame {
    enum Content: Hashable {
        case glyph(RadialGlyph)
        case morph(CGFloat, stem: Bool)
    }
    var ringAlpha: CGFloat
    var progress: CGFloat
    var content: Content
    var alpha: CGFloat = 1
    var scale: CGFloat = 1
    var old: Content?
    var oldAlpha: CGFloat = 0
    var oldScale: CGFloat = 1
    var flow: CGFloat?
    var rotating: Bool
    var rotationBegin: CFTimeInterval
    var rotationFrom: CGFloat
    var time: CFTimeInterval

    init(_ m: RadialProgressModel, at time: CFTimeInterval, reduceMotion: Bool) {
        self.time = time
        ringAlpha = m.ringAlpha
        progress = m.displayedProgress
        rotating = m.rotating
        rotationBegin = m.rotationBegin
        rotationFrom = m.rotationFrom
        if let from = m.swapFrom, let a = m.swapTrack {
            let t = a.value(at: time)
            old = m.swapFromMorph.map { .morph($0, stem: true) } ?? .glyph(from)
            oldAlpha = 1 - t
            oldScale = reduceMotion ? 1 : 1 - 0.4 * t
            content = .glyph(m.state.glyph)
            alpha = t
            scale = reduceMotion ? 1 : 0.6 + 0.4 * t
        } else if m.isFlowing {
            content = .morph(m.morph, stem: false)
            flow = m.flowValue
        } else if m.morphTrack != nil {
            content = .morph(m.morph, stem: true)
        } else {
            content = .glyph(m.state.glyph)
        }
    }

    var body: RadialBodyKey {
        if let o = old {
            if alpha <= 0.001 { return RadialBodyKey(content: o, alpha: oldAlpha, scale: oldScale, old: nil, oldAlpha: 0, oldScale: 1, flow: nil).resting }
            if oldAlpha <= 0.001 { return RadialBodyKey(content: content, alpha: alpha, scale: scale, old: nil, oldAlpha: 0, oldScale: 1, flow: nil).resting }
        }
        return RadialBodyKey(content: content, alpha: alpha, scale: scale, old: old, oldAlpha: oldAlpha, oldScale: oldScale, flow: flow)
    }
    var ring: RadialRingKey { RadialRingKey(alpha: ringAlpha > 0.001 ? min(1, ringAlpha) : 0, progress: ringAlpha > 0.001 ? progress : 0) }
}

struct RadialBodyKey: Hashable {
    var content: RadialFrame.Content
    var alpha: CGFloat
    var scale: CGFloat
    var old: RadialFrame.Content?
    var oldAlpha: CGFloat
    var oldScale: CGFloat
    var flow: CGFloat?

    var resting: RadialBodyKey {
        guard alpha < 1 || scale != 1 else { return RadialBodyKey(content: content, alpha: 1, scale: 1, old: nil, oldAlpha: 0, oldScale: 1, flow: nil) }
        return RadialBodyKey(content: .glyph(.none), alpha: 0, scale: 1, old: content, oldAlpha: alpha, oldScale: scale, flow: nil)
    }
}

struct RadialRingKey: Hashable {
    var alpha: CGFloat
    var progress: CGFloat
}

struct RadialPaint: Hashable {
    var diameter: CGFloat
    var scale: CGFloat
    var imageScale: CGFloat = 2
    var background: CGColor?
    var foreground: CGColor
    var lineWidth: CGFloat
    var twist: Bool
    var clockwise: Bool
    var cutout: Bool
    var cancelIcon: CGImage?
    var iconOffset: CGPoint
    var badge: CGRect?

    var blend: CGBlendMode { cutout ? .clear : .normal }

    func fading(_ alpha: CGFloat) -> CGBlendMode { alpha < 1 && cutout ? .destinationOut : blend }

    func focus(_ image: CGImage) -> CGRect {
        let factor = max(1, imageScale)
        let w = CGFloat(image.width) / factor, h = CGFloat(image.height) / factor
        return CGRect(x: ((diameter - w) / 2).rounded() + iconOffset.x, y: ((diameter - h) / 2).rounded() + iconOffset.y, width: w, height: h)
    }
}

enum RadialRaster {
    enum Part: Hashable { case body(RadialBodyKey, ObjectIdentifier?, ObjectIdentifier?), ring(RadialRingKey), cut(RadialRingKey) }
    struct Key: Hashable {
        let paint: RadialPaint
        let part: Part
    }

    static let cache = LoomImageCache<Key>(byteLimit: 4 << 20, countLimit: 256)

    static func make(_ p: RadialPaint, _ draw: (CGContext) -> Void) -> CGImage? {
        let d = p.diameter
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: d, height: d, scale: p.scale), let ctx = LoomRasterSpace.context(width: pw, height: ph) else { return nil }
        ctx.scaleBy(x: p.scale, y: p.scale)
        ctx.translateBy(x: 0, y: d)
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx)
        return ctx.makeImage()
    }

    static func isEmpty(_ p: RadialPaint, _ part: Part) -> Bool {
        if case let .ring(r) = part { return !((r.alpha > 0 && !p.cutout) || p.badge != nil) }
        return false
    }

    static func draw(_ ctx: CGContext, _ p: RadialPaint, _ part: Part, icon: (String) -> CGImage?) {
        switch part {
        case let .body(k, _, _):
            body(ctx, p, k, icon: icon)
        case let .ring(r):
            if r.alpha > 0 && !p.cutout { ring(ctx, p, alpha: r.alpha, progress: r.progress) }
            clearBadge(ctx, p)
        case let .cut(r):
            ctx.setFillColor(LoomTheme.rgb(0))
            ctx.fill(CGRect(x: 0, y: 0, width: p.diameter, height: p.diameter))
            if r.alpha > 0 { ring(ctx, p, alpha: r.alpha, progress: r.progress) }
        }
    }

    static func image(_ p: RadialPaint, _ part: Part, cached: Bool, icon: (String) -> CGImage?) -> CGImage? {
        let key = Key(paint: p, part: part)
        if cached, let hit = cache.get(key) { return hit }
        let made = isEmpty(p, part) ? nil : make(p) { draw($0, p, part, icon: icon) }
        if cached { cache.set(key, made) }
        return made
    }

    static func clearBadge(_ ctx: CGContext, _ p: RadialPaint) {
        guard let badge = p.badge else { return }
        ctx.saveGState()
        ctx.addPath(CGPath(ellipseIn: badge, transform: nil))
        ctx.clip()
        ctx.clear(badge)
        ctx.restoreGState()
    }

    static func ring(_ ctx: CGContext, _ p: RadialPaint, alpha: CGFloat, progress: CGFloat) {
        let alpha = min(1, alpha)
        let d = p.diameter
        ctx.saveGState()
        ctx.setBlendMode(p.fading(alpha))
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(p.foreground)
        let pathDiameter = RadialGlyphGeometry.ringPathDiameter(d, lineWidth: p.lineWidth, twist: p.twist)
        ctx.addArc(center: CGPoint(x: d / 2, y: floor(d / 2 * p.scale) / p.scale), radius: pathDiameter / 2, startAngle: 2 * .pi * progress - .pi / 2, endAngle: -.pi / 2, clockwise: p.clockwise)
        ctx.setLineWidth(p.lineWidth)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func body(_ ctx: CGContext, _ p: RadialPaint, _ k: RadialBodyKey, icon: (String) -> CGImage?) {
        let d = p.diameter
        if let back = p.background {
            ctx.setFillColor(back)
            ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: d, height: d))
        }
        if let old = k.old {
            content(ctx, p, old, alpha: k.oldAlpha, scale: k.oldScale, icon: icon)
            content(ctx, p, k.content, alpha: k.alpha, scale: k.scale, icon: icon)
        } else if let flow = k.flow, case let .morph(v, _) = k.content {
            morph(ctx, p, value: v, includeStem: false)
            flowArrow(ctx, p, value: flow)
        } else {
            content(ctx, p, k.content, alpha: 1, scale: 1, icon: icon)
        }
        clearBadge(ctx, p)
    }

    static func content(_ ctx: CGContext, _ p: RadialPaint, _ c: RadialFrame.Content, alpha: CGFloat, scale: CGFloat, icon: (String) -> CGImage?) {
        switch c {
        case let .morph(v, stem): morph(ctx, p, value: v, alpha: alpha, scale: scale, includeStem: stem)
        case let .glyph(g): glyph(ctx, p, g, alpha: alpha, scale: scale, icon: icon)
        }
    }

    static func around(_ ctx: CGContext, _ d: CGFloat, scale: CGFloat) {
        guard scale != 1 else { return }
        ctx.translateBy(x: d / 2, y: d / 2)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -d / 2, y: -d / 2)
    }

    static func morph(_ ctx: CGContext, _ p: RadialPaint, value: CGFloat, alpha: CGFloat = 1, scale: CGFloat = 1, includeStem: Bool = true) {
        guard alpha > 0.001 else { return }
        let d = p.diameter
        let g = RadialGlyphGeometry.morph(d, innerRadius: RadialGlyphGeometry.ringInnerRadius(d, lineWidth: p.lineWidth, twist: p.twist), value: value)
        ctx.saveGState()
        if alpha < 1 { ctx.setAlpha(alpha) }
        around(ctx, d, scale: scale)
        ctx.setBlendMode(p.fading(alpha))
        ctx.setStrokeColor(p.foreground)
        ctx.setLineWidth(g.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if includeStem, g.stem.length > 0.5 {
            ctx.move(to: g.stem.from)
            ctx.addLine(to: g.stem.to)
            ctx.strokePath()
        }
        ctx.move(to: g.first.from)
        ctx.addLine(to: g.first.to)
        ctx.move(to: g.second.to)
        ctx.addLine(to: g.second.from)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static var flowPaths: [[CGFloat]: RadialFlowPath] = [:]

    static func flowPath(_ p: RadialPaint) -> RadialFlowPath {
        flowPath(diameter: p.diameter, center: CGPoint(x: p.diameter / 2, y: floor(p.diameter / 2 * p.scale) / p.scale), radius: RadialGlyphGeometry.ringPathDiameter(p.diameter, lineWidth: p.lineWidth, twist: p.twist) / 2)
    }

    static func flowPath(diameter: CGFloat, center: CGPoint, radius: CGFloat) -> RadialFlowPath {
        let key = [diameter, center.y, radius]
        if let hit = flowPaths[key] { return hit }
        let made = RadialFlowPath.make(diameter: diameter, center: center, radius: radius)
        if flowPaths.count >= 8 { flowPaths.removeAll() }
        flowPaths[key] = made
        return made
    }

    static func flowArrow(_ ctx: CGContext, _ p: RadialPaint, value: CGFloat) {
        let path = flowPath(p)
        let back = path.travel(value)
        ctx.saveGState()
        ctx.setBlendMode(p.fading(1))
        ctx.setStrokeColor(p.foreground)
        ctx.setLineWidth(path.arrowLineWidth + (p.lineWidth - path.arrowLineWidth) * value)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addLines(between: path.segment(from: back, to: back + path.stemLength))
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func iconImage(_ ctx: CGContext, _ image: CGImage, in f: CGRect, blend: CGBlendMode) {
        if blend == .clear {
            ctx.clip(to: f, mask: image)
            ctx.clear(f)
        } else if blend == .destinationOut {
            ctx.clip(to: f, mask: image)
            ctx.setBlendMode(blend)
            ctx.setFillColor(LoomTheme.rgb(0))
            ctx.fill(f)
        } else {
            ctx.setBlendMode(blend)
            ctx.draw(image, in: f)
        }
    }

    static func glyph(_ ctx: CGContext, _ p: RadialPaint, _ g: RadialGlyph, alpha: CGFloat, scale: CGFloat, icon: (String) -> CGImage?) {
        guard alpha > 0.001 else { return }
        let d = p.diameter
        let blend = p.fading(alpha)
        ctx.saveGState()
        if alpha < 1 { ctx.setAlpha(alpha) }
        around(ctx, d, scale: scale)
        switch g {
        case .none, .impossible:
            break
        case .success:
            let lw: CGFloat = abs(d - 32) < 0.1 ? 2 : 2.5
            let c = CGPoint(x: d / 2, y: d / 2)
            ctx.setBlendMode(blend)
            ctx.setStrokeColor(p.foreground)
            ctx.setLineWidth(lw)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setMiterLimit(10)
            var s = CGPoint(x: c.x - 10, y: c.y + 1), p1 = CGPoint(x: 7, y: 7), p2 = CGPoint(x: 15, y: -16)
            if d < 36 {
                s = CGPoint(x: c.x - 7, y: c.y + 1)
                p1 = CGPoint(x: 4.5, y: 4.5)
                p2 = CGPoint(x: 10, y: -11)
            }
            let second: CGFloat = (1 - 0.33) * 1.5
            ctx.move(to: CGPoint(x: s.x + p1.x + p2.x * second, y: s.y + p1.y + p2.y * second))
            ctx.addLine(to: CGPoint(x: s.x + p1.x, y: s.y + p1.y))
            ctx.addLine(to: s)
            ctx.strokePath()
        case .fetching:
            if let image = p.cancelIcon {
                iconImage(ctx, image, in: p.focus(image), blend: blend)
            } else {
                ctx.setBlendMode(blend)
                let cross = RadialGlyphGeometry.cross(d, innerRadius: RadialGlyphGeometry.ringInnerRadius(d, lineWidth: p.lineWidth, twist: p.twist))
                ctx.setStrokeColor(p.foreground)
                ctx.setLineWidth(cross.lineWidth)
                ctx.setLineCap(.round)
                ctx.move(to: cross.first.from)
                ctx.addLine(to: cross.first.to)
                ctx.strokePath()
                ctx.move(to: cross.second.from)
                ctx.addLine(to: cross.second.to)
                ctx.strokePath()
            }
        case .remote:
            ctx.saveGState()
            ctx.setBlendMode(blend)
            ctx.setStrokeColor(p.foreground)
            ctx.setLineWidth(d < 24 ? 1.3 : 2)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            let f = d / 50
            let head = 15 * f, length = 18 * f, offset = 1 * f
            ctx.move(to: CGPoint(x: d / 2, y: d / 2 - length / 2 + offset))
            ctx.addLine(to: CGPoint(x: d / 2, y: d / 2 + length / 2 - 1 + offset))
            ctx.strokePath()
            ctx.move(to: CGPoint(x: d / 2 - head / 2, y: d / 2 + length / 2 - head / 2 + offset))
            ctx.addLine(to: CGPoint(x: d / 2, y: d / 2 + length / 2 + offset))
            ctx.addLine(to: CGPoint(x: d / 2 + head / 2, y: d / 2 + length / 2 - head / 2 + offset))
            ctx.strokePath()
            ctx.restoreGState()
        case .play:
            ctx.setFillColor(p.foreground)
            ctx.setBlendMode(blend)
            let f = d / 50
            let size = CGSize(width: 15, height: 18)
            ctx.translateBy(x: (d - size.width) / 2 + 1.5, y: (d - size.height) / 2)
            if d < 40 {
                ctx.translateBy(x: size.width / 2, y: size.height / 2)
                ctx.scaleBy(x: f, y: f)
                ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
            }
            ctx.move(to: CGPoint(x: 1.71891969, y: 0.209353049))
            ctx.addCurve(to: CGPoint(x: 0, y: 1.18800046), control1: CGPoint(x: 0.769586558, y: -0.350676705), control2: CGPoint(x: 0, y: 0.0908839327))
            ctx.addLine(to: CGPoint(x: 0, y: 16.8564753))
            ctx.addCurve(to: CGPoint(x: 1.67393713, y: 17.7519379), control1: CGPoint(x: 0, y: 17.9569971), control2: CGPoint(x: 0.750549162, y: 18.357187))
            ctx.addLine(to: CGPoint(x: 14.1073836, y: 9.60224049))
            ctx.addCurve(to: CGPoint(x: 14.062401, y: 7.49100858), control1: CGPoint(x: 15.0318735, y: 8.99626906), control2: CGPoint(x: 15.0094718, y: 8.04970371))
            ctx.addLine(to: CGPoint(x: 1.71891969, y: 0.209353049))
            ctx.fillPath()
        case let .icon(name):
            if let image = icon(name) { iconImage(ctx, image, in: p.focus(image), blend: blend) }
        }
        ctx.restoreGState()
    }
}

final class RadialPartLayer: CALayer {
    weak var owner: RadialProgressLayer?
    var part: RadialRaster.Part?
    var drawn = false

    override func draw(in ctx: CGContext) {
        guard let owner = owner, let p = owner.paint, let part = part else { return }
        RadialRaster.draw(ctx, p, part, icon: { [weak owner] in owner?.images?($0) })
    }
}

final class RadialTicker {
    private static var key = 0
    private let layers = NSHashTable<RadialProgressLayer>.weakObjects()
    private var cancel: (() -> Void)?

    static func ticker(for view: LoomView) -> RadialTicker? { objc_getAssociatedObject(view, &key) as? RadialTicker }

    static func add(_ layer: RadialProgressLayer, view: LoomView) -> RadialTicker {
        let ticker: RadialTicker
        if let t = RadialTicker.ticker(for: view) {
            ticker = t
        } else {
            ticker = RadialTicker()
            objc_setAssociatedObject(view, &key, ticker, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        ticker.layers.add(layer)
        if ticker.cancel == nil {
            ticker.cancel = view.loomFrames(maxFps: 0) { [weak ticker] _ in ticker?.tick() }
        }
        return ticker
    }

    func remove(_ layer: RadialProgressLayer) {
        layers.remove(layer)
        if layers.count == 0 {
            cancel?()
            cancel = nil
        }
    }

    private func tick() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers.allObjects { l.tick() }
        CATransaction.commit()
    }

    deinit { cancel?() }
}

final class RadialProgressLayer: LoomLayer {
    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "contents": NSNull(), "hidden": NSNull(), "frame": NSNull(), "anchorPoint": NSNull(), "sublayers": NSNull(), "mask": NSNull(), "contentsScale": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
    static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    let body = RadialPartLayer()
    let arc = RadialPartLayer()
    let cut = RadialPartLayer()
    var model = RadialProgressModel()
    var paint: RadialPaint?
    var configured = false
    var images: ((String) -> CGImage?)?
    var appliedRotation: (CFTimeInterval, CGFloat, Double)?
    var lastKey: [AnyHashable] = []
    var reduce = false
    var horizon: CFTimeInterval = 0
    var box = CGRect.zero
    private weak var ticker: RadialTicker?
    private weak var hostView: LoomView?
    private var retryPending = false
    private(set) var ticks = 0

    override func commonInit() {
        super.commonInit()
        for l in [body, arc, cut] {
            l.actions = RadialProgressLayer.noActions
            l.owner = self
        }
        addSublayer(body)
        addSublayer(arc)
    }

    deinit {
        ticker?.remove(self)
    }

    var isTicking: Bool { ticker != nil }

    func reset() {
        stopTicking()
        configured = false
        model = RadialProgressModel()
        paint = nil
        appliedRotation = nil
        lastKey = []
        horizon = 0
        box = .zero
        for l in [body, arc, cut] {
            l.removeAllAnimations()
            l.contents = nil
            l.part = nil
        }
        arc.opacity = 1
        body.mask = nil
        images = nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        images = theme.images
        let state = RadialState(glyph: RadialGlyph(s.text, icon: s.image), progress: CGFloat(max(0, min(1, s.progress ?? s.value))), force: s.force)
        let key: [AnyHashable] = [s.text, s.image, Double(state.progress), s.force]
        let next = makePaint(s, theme: theme, diameter: bounds.width)
        let paintChanged = next != paint
        if configured && key == lastKey && !paintChanged { return }
        model.lineWidth = next.lineWidth
        model.twist = next.twist
        model.clockwise = next.clockwise
        model.hasCancelIcon = next.cancelIcon != nil
        paint = next
        if configured && key == lastKey {
            update(model.state, animated: false, relayout: true)
            return
        }
        lastKey = key
        update(state, animated: configured && s.animated)
        configured = true
    }

    func makePaint(_ s: ElementStyle, theme: LoomTheme, diameter: CGFloat) -> RadialPaint {
        let scale = max(1, contentsScale)
        return RadialPaint(diameter: diameter, scale: scale, imageScale: theme.resolvedImageScale(fallback: scale), background: theme.colorOrNil(s.background), foreground: theme.color(s.foreground ?? s.tint, default: "white"), lineWidth: s.lineWidth ?? 2, twist: s.twist, clockwise: s.clockwise, cutout: s.cutout, cancelIcon: s.cancelIcon.isEmpty ? nil : theme.images?(s.cancelIcon), iconOffset: s.iconOffset, badge: s.badge)
    }

    override func layoutContent() {
        guard configured, var p = paint, p.diameter != bounds.width || p.scale != max(1, contentsScale) else { return }
        p.diameter = bounds.width
        p.scale = max(1, contentsScale)
        paint = p
        update(model.state, animated: false, relayout: true)
    }

    func now() -> CFTimeInterval { convertTime(CACurrentMediaTime(), from: nil) }

    func update(_ state: RadialState, animated: Bool, relayout: Bool = false) {
        guard let p = paint else { return }
        model.diameter = p.diameter
        model.scale = p.scale
        let time = now()
        if relayout {
            model.advance(to: time)
        } else {
            model.set(state, animated: animated, at: time, reduceMotion: animated && RadialProgressLayer.reduceMotion())
        }
        reduce = animated && RadialProgressLayer.reduceMotion()
        horizon = model.horizon
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = CGRect(x: 0, y: 0, width: p.diameter, height: p.diameter)
        if frame != box || relayout {
            box = frame
            for l in [body, arc, cut] {
                l.contentsScale = p.scale
                l.frame = frame
                l.part = nil
            }
        }
        let frames = events(from: time)
        if p.cutout {
            arc.contents = nil
            arc.part = nil
            if body.mask == nil, frames.contains(where: { $0.ring.alpha > 0 }) {
                let part = RadialRaster.Part.cut(frames[0].ring)
                cut.part = part
                cut.drawn = false
                cut.contents = RadialRaster.image(p, part, cached: true, icon: { _ in nil })
                body.mask = cut
            }
        } else if body.mask != nil {
            body.mask = nil
            cut.contents = nil
            cut.part = nil
        }
        applyRotation(frames, to: p.cutout ? cut : arc)
        let animating = horizon > time && !relayout
        if animating && body.part != nil {
            CATransaction.commit()
            startTicking()
            return
        }
        draw(at: time)
        CATransaction.commit()
        if horizon > time { startTicking() } else { stopTicking() }
    }

    func events(from time: CFTimeInterval) -> [RadialFrame] {
        let ends = [model.flowTrack?.end, model.progressTrack?.end, model.ringTrack?.end, model.morphTrack?.end, model.swapTrack?.end, horizon].compactMap { $0 }.filter { $0 > time }
        var m = model
        var out = [RadialFrame(m, at: time, reduceMotion: reduce)]
        for t in Set(ends).sorted() {
            m.advance(to: t)
            out.append(RadialFrame(m, at: t, reduceMotion: reduce))
        }
        return out
    }

    func iconID(_ c: RadialFrame.Content?) -> ObjectIdentifier? {
        guard case let .glyph(.icon(name)) = c, let image = images?(name) else { return nil }
        return ObjectIdentifier(image)
    }

    func draw(at time: CFTimeInterval) {
        guard let p = paint else { return }
        var m = model
        m.advance(to: time)
        let f = RadialFrame(m, at: time, reduceMotion: reduce)
        let resting = time >= horizon
        func show(_ layer: RadialPartLayer, _ part: RadialRaster.Part) {
            guard layer.part != part else { return }
            let first = layer.part == nil
            layer.part = part
            if resting || first || !layer.drawn {
                layer.drawn = !(resting || first)
                layer.contents = RadialRaster.image(p, part, cached: resting || first, icon: { [images] in images?($0) })
            } else {
                layer.setNeedsDisplay()
            }
        }
        show(body, .body(f.body, iconID(f.content), iconID(f.old)))
        if p.cutout {
            if resting && f.ring.alpha <= 0 {
                body.mask = nil
                cut.part = nil
                cut.contents = nil
            } else if f.ring.alpha > 0 || body.mask != nil {
                show(cut, .cut(f.ring))
                body.mask = cut
            }
        } else {
            let r = f.ring
            if r.alpha > 0 && r.alpha < 1 {
                show(arc, .ring(RadialRingKey(alpha: 1, progress: r.progress)))
                arc.opacity = Float(r.alpha)
            } else {
                show(arc, .ring(r))
                arc.opacity = 1
            }
        }
    }

    func tick(at time: CFTimeInterval? = nil) {
        ticks += 1
        let t = time ?? now()
        draw(at: min(t, horizon))
        if t >= horizon {
            stopTicking()
            if appliedRotation != nil, appliedRotation?.2.isFinite == true {
                arc.removeAnimation(forKey: "rotation")
                cut.removeAnimation(forKey: "rotation")
                appliedRotation = nil
            }
        }
    }

    func startTicking() {
        guard ticker == nil else { return }
        if let view = hostView, view.layer.map({ isInside($0) }) == true {
            ticker = RadialTicker.add(self, view: view)
            return
        }
        var host: CALayer? = superlayer
        while let l = host, !((l.delegate as AnyObject?) is LoomView) { host = l.superlayer }
        guard let view = (host?.delegate as AnyObject?) as? LoomView else {
            guard !retryPending else { return }
            retryPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.retryPending = false
                if self.horizon > self.now() { self.startTicking() } else { self.tick() }
            }
            return
        }
        hostView = view
        ticker = RadialTicker.add(self, view: view)
    }

    private func isInside(_ root: CALayer) -> Bool {
        var l: CALayer? = superlayer
        while let c = l {
            if c === root { return true }
            l = c.superlayer
        }
        return false
    }

    func stopTicking() {
        guard let t = ticker else { return }
        ticker = nil
        t.remove(self)
    }

    private func applyRotation(_ frames: [RadialFrame], to target: CALayer) {
        guard let last = frames.last else { return }
        var wanted: (CFTimeInterval, CGFloat, Double)?
        if last.rotating {
            wanted = (last.rotationBegin, last.rotationFrom, .infinity)
        } else if let i = frames.lastIndex(where: { $0.rotating }) {
            let on = frames[i]
            let stop = i + 1 < frames.count ? frames[i + 1].time : on.time
            wanted = (on.rotationBegin, on.rotationFrom, stop - on.rotationBegin)
        }
        let other = target === arc ? cut : arc
        other.removeAnimation(forKey: "rotation")
        if let w = wanted, let a = appliedRotation, a.0 == w.0, a.1 == w.1, a.2 == w.2, target.animation(forKey: "rotation") != nil { return }
        if wanted == nil, appliedRotation == nil { return }
        target.removeAnimation(forKey: "rotation")
        appliedRotation = wanted
        guard let w = wanted else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = w.1
        a.toValue = w.1 + 2 * .pi
        a.duration = Double(2 * CGFloat.pi / RadialProgressModel.rotationSpeed)
        a.beginTime = w.0
        if w.2.isFinite { a.repeatDuration = max(0, w.2) } else { a.repeatCount = .infinity }
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        target.add(a, forKey: "rotation")
    }
}

final class InfiniteProgressLayer: LoomLayer {
    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(), "transform": NSNull(), "strokeEnd": NSNull(), "strokeStart": NSNull(), "lineWidth": NSNull(), "strokeColor": NSNull(), "fillColor": NSNull(), "contentsScale": NSNull(), "hidden": NSNull(), "frame": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
    static let ease = CAMediaTimingFunction(name: .easeInEaseOut)
    let shape = CAShapeLayer()
    var progress: CGFloat?
    var started = false
    var lastKey: (Double, Double, Double)?
    var determinate: (from: CGFloat, to: CGFloat, begin: CFTimeInterval, duration: Double)?
    var lineWidthValue: CGFloat?
    var inset: CGFloat = 0

    override func commonInit() {
        super.commonInit()
        shape.fillColor = nil
        shape.lineCap = .round
        shape.strokeStart = 0
        shape.strokeEnd = 0
        shape.actions = InfiniteProgressLayer.noActions
        addSublayer(shape)
    }

    func revive() {
        guard started, shape.animation(forKey: "progressRotation") == nil else { return }
        startRotation()
        if progress == nil { updateProgress() }
    }

    func reset() {
        shape.removeAllAnimations()
        laidOut = nil
        started = false
        progress = nil
        lastKey = nil
        determinate = nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        let color = theme.color(s.foreground ?? s.tint, default: "accent")
        if shape.strokeColor != color { shape.strokeColor = color }
        let value = s.progress.map { CGFloat(max(0, min(1, $0))) }
        let key = (value.map { Double($0) } ?? -1, s.lineWidth.map { Double($0) } ?? -1, Double(s.inset))
        if let k = lastKey, k == key, started { return }
        let firstTime = !started
        lastKey = key
        progress = value
        if lineWidthValue != s.lineWidth || inset != s.inset || firstTime {
            lineWidthValue = s.lineWidth
            inset = s.inset
            layoutContent()
        }
        if firstTime {
            started = true
            startRotation()
        }
        updateProgress()
    }

    var laidOut: (CGSize, CGFloat?, CGFloat, CGFloat)?

    override func layoutContent() {
        let geometry = (bounds.size, lineWidthValue, inset, contentsScale)
        if let l = laidOut, l.0 == geometry.0, l.1 == geometry.1, l.2 == geometry.2, l.3 == geometry.3 { return }
        laidOut = geometry
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.contentsScale = max(1, contentsScale)
        shape.frame = bounds
        let size = bounds.size
        let factor = size.width / 50
        let lw = lineWidthValue ?? max(1.6, 2.25 * factor)
        let diameter = lineWidthValue != nil ? size.width - lw - inset : size.width - lw - 2.5 * 2 - inset
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: max(0, diameter / 2), startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi, clockwise: false)
        shape.lineWidth = lw
        shape.path = path
        CATransaction.commit()
    }

    private func startRotation() {
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.duration = 1.5
        a.fromValue = Float.pi + 0.58
        a.toValue = Float.pi + 0.58 + Float.pi * 2
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.beginTime = convertTime(CACurrentMediaTime(), from: nil)
        shape.add(a, forKey: "progressRotation")
    }

    private func updateProgress() {
        if let progress = progress {
            shape.removeAnimation(forKey: "progressIndefinite")
            let current = currentStrokeEnd()
            var duration = 0.2
            let delta = max(0, progress - current)
            if delta > 0.25 { duration += Double(min(0.45, 0.45 * ((delta - 0.25) * 5))) }
            shape.strokeStart = 0
            shape.strokeEnd = progress
            let a = CABasicAnimation(keyPath: "strokeEnd")
            a.fromValue = current
            a.toValue = progress
            a.duration = duration
            a.timingFunction = InfiniteProgressLayer.ease
            shape.add(a, forKey: "progressDeterminate")
            determinate = (current, progress, convertTime(CACurrentMediaTime(), from: nil), duration)
        } else {
            determinate = nil
            shape.removeAnimation(forKey: "progressDeterminate")
            guard shape.animation(forKey: "progressIndefinite") == nil else { return }
            shape.strokeStart = 0
            shape.strokeEnd = 0
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            grow.fromValue = 0
            grow.toValue = 1
            grow.beginTime = 0
            grow.duration = 1.25
            grow.fillMode = .forwards
            let shrink = CABasicAnimation(keyPath: "strokeStart")
            shrink.fromValue = 0
            shrink.toValue = 1
            shrink.beginTime = 1.25
            shrink.duration = 1.25
            shrink.fillMode = .backwards
            let group = CAAnimationGroup()
            group.animations = [grow, shrink]
            group.duration = 2.5
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.beginTime = convertTime(CACurrentMediaTime(), from: nil)
            shape.add(group, forKey: "progressIndefinite")
        }
    }

    private func currentStrokeEnd() -> CGFloat {
        guard shape.animation(forKey: "progressIndefinite") == nil else { return (shape.presentation() ?? shape).strokeEnd }
        guard let d = determinate, shape.animation(forKey: "progressDeterminate") != nil else { return shape.strokeEnd }
        let t = d.duration > 0 ? min(1, max(0, (convertTime(CACurrentMediaTime(), from: nil) - d.begin) / d.duration)) : 1
        return d.from + (d.to - d.from) * InfiniteProgressLayer.easeInEaseOut(CGFloat(t))
    }

    static func easeInEaseOut(_ x: CGFloat) -> CGFloat {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func bx(_ t: CGFloat) -> CGFloat { 3 * (1 - t) * (1 - t) * t * 0.42 + 3 * (1 - t) * t * t * 0.58 + t * t * t }
        func by(_ t: CGFloat) -> CGFloat { 3 * (1 - t) * t * t + t * t * t }
        var lo: CGFloat = 0, hi: CGFloat = 1, t = x
        for _ in 0..<24 {
            if bx(t) < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return by(t)
    }
}
