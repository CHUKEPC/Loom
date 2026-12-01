import AppKit
import LoomCore

extension LoomLayerScrolling {
    static let logsMomentum = ProcessInfo.processInfo.environment["LOOM_MOMENTUM_LOG"] == "1"
    static let glideKey = ScrollLayer.residualPrefix + "glide"
    static let glidePinKey = ScrollLayer.pinPrefix + ScrollLayer.residualPrefix + "glide.pin"
    public static var glideLookahead: CGFloat = 0.25
    static var projectionInterval: CFTimeInterval { max(1.0 / 60, glideLookahead.isFinite ? glideLookahead : 0.25) }
    static let glideRampStart: Double = 0.1
    static let glideRampStep: Double = 0.1
    static let trackingBlendKey = "loom.tracking.blend"
}

struct LoomGlideFrames: Equatable {
    static let fallbackPeriod: CFTimeInterval = 1.0 / 60

    let phase: CFTimeInterval
    let period: CFTimeInterval

    init(phase: CFTimeInterval, period: CFTimeInterval) {
        self.phase = phase
        self.period = period.isFinite && period > 0 ? period : Self.fallbackPeriod
    }

    func frame(_ index: Double) -> CFTimeInterval {
        phase + index * period
    }

    func nearestIndex(to t: CFTimeInterval) -> Double {
        ((t - phase) / period).rounded()
    }
}

struct LoomGlidePlan {
    static let hold: CFTimeInterval = 1.0 / 240
    static let replayFramePeriod: CFTimeInterval = 1.0 / 120

    let anchorTime: CFTimeInterval
    let maxY: CGFloat
    let clipHeight: CGFloat
    let bounceTop: Bool
    let bounceBottom: Bool
    let scale: CGFloat
    let frames: LoomGlideFrames
    let momentum: LoomScrollMomentum
    let finish: CFTimeInterval
    let rest: CGFloat
    let bounceTime: CFTimeInterval?
    private let lower: Double?
    private let upper: Double?

    init(at time: CFTimeInterval, from anchor: CGFloat, velocity v: CGFloat, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames? = nil) {
        let scale = max(1, scale)
        let geometry = Self.geometry(maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let momentum = LoomScrollMomentum(
            initialOrigin: Double(anchor),
            velocity: Double(v),
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: Double(1 / scale),
            roundsToPoints: true
        )
        self.init(at: time, momentum: momentum, maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                  frames: frames ?? LoomGlideFrames(phase: time, period: Self.replayFramePeriod))
    }

    private init(at time: CFTimeInterval, momentum: LoomScrollMomentum, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames) {
        anchorTime = time
        self.maxY = maxY
        self.clipHeight = clipHeight
        self.bounceTop = bounceTop
        self.bounceBottom = bounceBottom
        self.scale = scale
        self.frames = frames
        self.momentum = momentum
        let high = Double(max(0, maxY))
        lower = bounceTop ? nil : 0
        upper = bounceBottom ? nil : high
        var duration = momentum.durationUntilStop
        if let hit = Self.stiffEdgeHit(momentum, lower: lower, upper: upper) { duration = min(duration, hit) }
        finish = time + duration
        let edge = min(max(momentum.destinationOrigin, lower ?? -.infinity), upper ?? .infinity)
        rest = min(max(CGFloat(edge), 0), CGFloat(high))
        bounceTime = momentum.durationUntilRubberBand >= 0 ? time + momentum.durationUntilRubberBand : nil
    }

    private static func geometry(maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomLayerScrolling.unboundedEdge)
        let high = Double(max(0, maxY))
        return ScrollRubberBandModel.Geometry(
            minimumOffset: bounceTop ? 0 : -far,
            maximumOffset: bounceBottom ? high : high + far,
            clipHeight: Double(clipHeight)
        )
    }

    private static func stiffEdgeHit(_ momentum: LoomScrollMomentum, lower: Double?, upper: Double?) -> Double? {
        let origin = momentum.initialOrigin
        let destination = momentum.destinationOrigin
        let edge: Double
        if let upper, destination > upper {
            edge = upper
        } else if let lower, destination < lower {
            edge = lower
        } else {
            return nil
        }
        let direction: Double = destination >= origin ? 1 : -1
        let distance = (edge - origin) * direction
        guard distance > 0 else { return 0 }
        let displacement = momentum.freeFlightDisplacement
        guard displacement > distance else { return momentum.freeFlightDuration }
        let remaining = (displacement - max(distance - 0.5, 0)) / momentum.momentumConstant
        return momentum.freeFlightDuration - pow(remaining, 0.25)
    }

    var anchor: CGFloat { CGFloat(momentum.initialOrigin) }

    func translated(by moved: CGFloat, maxY newMaxY: CGFloat) -> LoomGlidePlan {
        let geometry = Self.geometry(maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let resynchronized = LoomScrollMomentum(
            initialOrigin: momentum.initialOrigin + Double(moved),
            velocity: momentum.initialVelocity,
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: momentum.tolerance,
            decelerationRate: momentum.decelerationRate,
            roundsToPoints: momentum.roundsToPoints
        )
        return LoomGlidePlan(at: anchorTime, momentum: resynchronized, maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames)
    }

    func isBouncing(at t: CFTimeInterval) -> Bool {
        guard let bounceTime else { return false }
        return t >= bounceTime
    }

    func speed(at t: CFTimeInterval) -> CGFloat {
        guard t < finish else { return 0 }
        return CGFloat(abs(momentum.speed(at: max(0, t - anchorTime))))
    }

    func offset(at t: CFTimeInterval) -> CGFloat {
        if t >= finish { return rest }
        var position = momentum.position(at: max(0, t - anchorTime))
        if let lower, position < lower { position = lower }
        if let upper, position > upper { position = upper }
        return CGFloat(position)
    }

    func samples(from start: CFTimeInterval, until limit: CFTimeInterval? = nil) -> (times: [CFTimeInterval], offsets: [CGFloat]) {
        let done = max(min(finish, limit ?? finish), start)
        let half = frames.period / 2
        var index = frames.nearestIndex(to: start)
        var value = offset(at: frames.frame(index))
        var times: [CFTimeInterval] = [start]
        var offsets: [CGFloat] = [value]
        while true {
            index += 1
            let frame = frames.frame(index)
            let key = frame - half
            guard key < done else { break }
            let y = offset(at: frame)
            guard y != value else { continue }
            value = y
            if key <= start {
                offsets[0] = y
                continue
            }
            times.append(key)
            offsets.append(y)
        }
        times.append(done)
        offsets.append(done >= finish ? rest : offset(at: frames.frame(frames.nearestIndex(to: done))))
        return (times, offsets)
    }
}

public struct LoomGlidePath {
    public let times: [CFTimeInterval]
    public let offsets: [CGFloat]
    public let content: CALayer
}

struct LoomTrackingBlend {
    let from: CGFloat
    let begin: CFTimeInterval
    let duration: CFTimeInterval

    var end: CFTimeInterval { begin + duration }

    func remaining(at t: CFTimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return from * CGFloat(1 - min(max((t - begin) / duration, 0), 1))
    }
}

struct LoomGlideTrack {
    var times: [CFTimeInterval]
    var offsets: [CGFloat]
    var position: CGFloat
    var translation: CGFloat = 0

    func offset(at t: CFTimeInterval) -> CGFloat {
        guard let first = times.first, let last = offsets.last else { return -position }
        if t < first { return offsets[0] + translation }
        if t >= times[times.count - 1] { return last + translation }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        return translation + offsets[lo]
    }

    func residualPositionY(at t: CFTimeInterval, lead: CGFloat) -> CGFloat {
        lead - offset(at: t) - position
    }
}

extension ScrollLayer {
    func issueGlide(_ track: LoomGlideTrack) {
        guard let first = track.times.first, let last = track.times.last else { return }
        let span = max(last - first, 0) + LoomGlidePlan.hold
        let a = CAKeyframeAnimation(keyPath: "position")
        a.values = track.offsets.map { NSValue(point: CGPoint(x: 0, y: -$0 - track.position)) }
        a.keyTimes = track.times.map { NSNumber(value: ($0 - first) / span) } + [1]
        a.calculationMode = .discrete
        a.beginTime = first
        a.duration = span
        a.isAdditive = true
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *), let range = LoomFrameClock.fastRange(screenRate: Float(NSScreen.main?.loomMaximumFramesPerSecond ?? 60), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) { a.preferredFrameRateRange = range }
        dropTrackingBlend()
        let key = LoomLayerScrolling.glideKey
        content.add(a, forKey: key)
        mirror?.add(a, forKey: key)
        if !counterKeys.contains(key) {
            if counterKeys.count > 32 { counterKeys = counterKeys.filter { content.animation(forKey: $0) != nil } }
            counterKeys.insert(key)
        }
        glidePins = (content.sublayers ?? []).filter { $0.zPosition == 1 }
        for sub in glidePins { ScrollLayer.counter(a, key: key, on: sub) }
        glideTrack = track
        glideChanged?()
    }

    func holdGlidePins(model: CGFloat) {
        guard !glidePins.isEmpty else { return }
        let hold = -model - content.position.y
        let b = CABasicAnimation(keyPath: "position")
        b.fromValue = NSValue(point: CGPoint(x: 0, y: hold))
        b.toValue = NSValue(point: CGPoint(x: 0, y: hold))
        b.beginTime = 0
        b.duration = 3600
        b.isAdditive = true
        b.fillMode = .both
        b.isRemovedOnCompletion = false
        for sub in glidePins where sub.superlayer === content && sub.zPosition == 1 { sub.add(b, forKey: LoomLayerScrolling.glidePinKey) }
    }

    func blendTracking(by moved: CGFloat, from begin: CFTimeInterval, duration: CFTimeInterval) {
        let start = content.convertTime(begin, from: nil)
        let from = moved + (trackingBlend?.remaining(at: start) ?? 0)
        let a = CABasicAnimation(keyPath: "position")
        a.fromValue = NSValue(point: CGPoint(x: 0, y: from))
        a.toValue = NSValue(point: .zero)
        a.isAdditive = true
        a.beginTime = start
        a.duration = duration
        a.fillMode = .backwards
        let key = LoomLayerScrolling.trackingBlendKey
        content.add(a, forKey: key)
        mirror?.add(a, forKey: key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { ScrollLayer.counter(a, key: key, on: sub) }
        LoomGlideTrace.log("blend moved=\(LoomGlideTrace.f(moved)) from=\(LoomGlideTrace.f(from)) begin=\(String(format: "%.4f", start - LoomTraceClock.origin)) duration=\(String(format: "%.4f", duration)) now=\(String(format: "%.4f", CACurrentMediaTime() - LoomTraceClock.origin))")
        trackingBlend = LoomTrackingBlend(from: from, begin: start, duration: duration)
        glideChanged?()
    }

    func dropTrackingBlend() {
        guard trackingBlend != nil else { return }
        trackingBlend = nil
        let key = LoomLayerScrolling.trackingBlendKey
        content.removeAnimation(forKey: key)
        mirror?.removeAnimation(forKey: key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { sub.removeAnimation(forKey: ScrollLayer.pinPrefix + key) }
    }

    func dropGlide() {
        guard glideTrack != nil else { return }
        glideTrack = nil
        glidePins = []
        glideReach = 0
        glideBehind = 0
        let key = LoomLayerScrolling.glideKey
        content.removeAnimation(forKey: key)
        mirror?.removeAnimation(forKey: key)
        counterKeys.remove(key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 {
            sub.removeAnimation(forKey: ScrollLayer.pinPrefix + key)
            sub.removeAnimation(forKey: LoomLayerScrolling.glidePinKey)
        }
        clearGlideLead()
        glideChanged?()
    }
}

final class LoomLayerGlide {
    weak var element: Element?
    var owned = false
    var settingModel = false
    var based = false
    var plan: LoomGlidePlan?
    var base: CGFloat = 0
    var lastModel: CGFloat = 0
    var lastMaxY: CGFloat = 0
    var issued = false
    var reason = "release"
    var projectsLazyRows = false
    var reachFraction: Double = 1
    var projectedUntil: CFTimeInterval?
    var releaseAfterImpact = false
    var issuedEnd: CGFloat?
    var now: (() -> CFTimeInterval)?
    private(set) var issues = 0
    private(set) var shifted: CGFloat = 0

    var wantsFrame: Bool { owned }

    func noteIssue() { issues += 1 }

    func noteShift(_ d: CGFloat) { shifted += d }

    func release() {
        owned = false
        based = false
        plan = nil
        issued = false
        issuedEnd = nil
        projectedUntil = nil
        reachFraction = 1
        releaseAfterImpact = false
        LoomTraceClock.glideActive = false
    }
}

extension LoomLayerScrollMotion {
    var glideTime: CFTimeInterval {
        if let now = glide.now { return now() }
        let now = CACurrentMediaTime()
        guard let clock = view?.frameClock, clock.frameTarget > 0 else { return now }
        let period = clock.framePeriod > 0 ? clock.framePeriod : 1.0 / 60
        var t = clock.frameTarget
        if t < now { t += ceil((now - t) / period) * period }
        return t
    }

    func reportGlidePath(of layer: ScrollLayer, _ e: Element) {
        guard layer.glideChanged == nil else { return }
        layer.glideChanged = { [weak view = view, weak e] in
            guard let view, let e else { return }
            view.onGlidePath?(e)
        }
    }

    func blendPacedStep(_ e: Element, from before: CGFloat, by dy: CGFloat?) {
        guard !glide.owned, let view, let clock = view.frameClock, clock.rateDivisor > 1, clock.framePeriod > 0,
              let layer = e.renderObject as? ScrollLayer, layer.glideTrack == nil, e.overscrollY == 0 else { return }
        let moved = e.scrollOffset.y - before
        guard abs(moved) > 0.5, dy.map({ abs(moved - $0) < 0.5 }) ?? true else { return }
        let native = clock.framePeriod / Double(clock.rateDivisor)
        let now = CACurrentMediaTime()
        var target = clock.frameTarget
        if target < now { target += ceil((now - target) / clock.framePeriod) * clock.framePeriod }
        reportGlidePath(of: layer, e)
        layer.blendTracking(by: moved, from: max(target - native, now), duration: clock.framePeriod)
    }

    func glidePlan(_ e: Element, _ layer: ScrollLayer, at t: CFTimeInterval, from y: CGFloat, velocity v: CGFloat) -> LoomGlidePlan {
        LoomGlidePlan(at: t, from: y, velocity: v, maxY: e.maxScrollOffset, clipHeight: e.frame.height,
                      bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false), scale: layer.contentsScale,
                      frames: glideFrames(at: t))
    }

    func glideFrames(at t: CFTimeInterval) -> LoomGlideFrames {
        if glide.now != nil { return LoomGlideFrames(phase: t, period: LoomGlidePlan.replayFramePeriod) }
        let rate = view?.window?.screen?.loomMaximumFramesPerSecond ?? NSScreen.main?.loomMaximumFramesPerSecond ?? 60
        let period = 1 / Double(max(1, rate))
        guard let clock = view?.frameClock, clock.frameTarget > 0 else { return LoomGlideFrames(phase: t, period: period) }
        return LoomGlideFrames(phase: clock.frameTarget, period: period)
    }

    func tickGlide() -> Bool {
        guard glide.owned else { return false }
        guard let e = glide.element, e.rendered, let layer = e.renderObject as? ScrollLayer else {
            LoomGlideTrace.log("stop reason=element-gone")
            if let layer = glide.element?.renderObject as? ScrollLayer { layer.dropGlide() }
            finishGlideStream()
            return false
        }
        let t = glideTime
        if glide.issued, layer.glideTrack == nil {
            if LoomGlideTrace.enabled, let view { LoomGlideTrace.log("stop reason=dropped-by-residual-freeze model=\(LoomGlideTrace.f(e.scrollOffset.y)) shown=\(LoomGlideTrace.f(view.glideShown(e).shown))") }
            finishGlideStream()
            return false
        }
        let maxY = e.maxScrollOffset
        let moved = e.scrollOffset.y - glide.lastModel
        rebaseGlide(e, layer, by: moved)
        if glide.releaseAfterImpact {
            stopGlide(touching: false, reason: "edge-moved-during-impact")
            return true
        }
        if let until = glide.projectedUntil, layer.glideTrack != nil, t + LoomLayerScrolling.projectionInterval * glide.reachFraction / 2 >= until {
            glide.issued = false
            glide.reason = "lookahead"
        }
        if glide.reachFraction < 1, layer.glideTrack != nil {
            glide.reachFraction = min(1, glide.reachFraction + LoomLayerScrolling.glideRampStep)
            glide.issued = false
            glide.reason = "ramp"
        }
        guard let plan = glide.plan else {
            finishGlideStream()
            return false
        }
        lastInput = CACurrentMediaTime()
        if t >= plan.finish {
            glide.based = false
            LoomGlideTrace.log("finish rest=\(LoomGlideTrace.f(plan.rest)) model=\(LoomGlideTrace.f(e.scrollOffset.y))")
            layer.dropGlide()
            glide.issued = false
            _ = setGlideModel(e, plan.rest, maxY: maxY)
            glide.lastModel = e.scrollOffset.y
            glide.plan = nil
            finishGlideStream()
            return true
        }
        let y = plan.offset(at: t)
        if glide.based { layer.glideLead = y - glide.base }
        updateLookahead(layer, plan, at: t, model: y)
        glide.settingModel = true
        let inner = setGlideModel(e, y, maxY: maxY, prepare: !glide.based)
        glide.settingModel = false
        rebaseGlide(e, layer, by: inner)
        glide.lastModel = e.scrollOffset.y
        guard let current = glide.plan else { return true }
        if !glide.issued || layer.glideTrack == nil {
            issueGlide(current, on: e, layer, at: min(t, glide.now?() ?? CACurrentMediaTime()))
        }
        layer.holdGlidePins(model: e.scrollOffset.y)
        if LoomGlideTrace.enabled, let view {
            let o = view.glideShown(e)
            let readAt = CACurrentMediaTime()
            let frameOffset = layer.glideTrack.map {
                $0.offset(at: layer.content.convertTime(t, from: nil)) + $0.position - layer.content.position.y
            } ?? o.model
            LoomGlideTrace.log("tick t=\(String(format: "%.4f", t - LoomTraceClock.origin)) readAt=\(String(format: "%.4f", readAt - LoomTraceClock.origin)) frameOffset=\(LoomGlideTrace.f(frameOffset)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) track=\(LoomGlideTrace.f(o.track)) lead=\(LoomGlideTrace.f(o.lead)) v=\(LoomGlideTrace.f(current.speed(at: t))) end=\(LoomGlideTrace.f(current.rest)) reach=\(LoomGlideTrace.f(layer.glideReach)) content=\(LoomGlideTrace.f(e.contentSize.height)) \(view.glideRowStats(e, shown: frameOffset))")
        }
        return true
    }

    private func issueGlide(_ plan: LoomGlidePlan, on e: Element, _ layer: ScrollLayer, at time: CFTimeInterval) {
        let horizon = time + LoomLayerScrolling.projectionInterval * glide.reachFraction
        glide.projectedUntil = glide.projectsLazyRows && plan.finish > horizon && abs(plan.offset(at: horizon) - plan.rest) > 0.5 ? horizon : nil
        let join = min(max(time, plan.anchorTime), glide.projectedUntil ?? plan.finish)
        let old = layer.glideTrack
        let start = old == nil ? time : max(time, join)
        let sampled = plan.samples(from: start, until: glide.projectedUntil)
        var times = sampled.times.map { layer.content.convertTime($0, from: nil) }
        var offsets = sampled.offsets
        if let old, start > time, let end = times.first {
            let begin = layer.content.convertTime(time, from: nil)
            let prefix = [begin] + old.times.filter { $0 > begin && $0 < end }
            times = prefix + times
            offsets = prefix.map { old.offset(at: $0) + old.position - layer.content.position.y } + offsets
        }
        glide.base = e.scrollOffset.y - layer.glideLead
        glide.based = true
        layer.issueGlide(LoomGlideTrack(times: times, offsets: offsets, position: layer.content.position.y))
        if LoomGlideTrace.enabled, let view {
            LoomGlideTrace.log("issue reason=\(glide.reason) oldEnd=\(glide.issuedEnd.map { LoomGlideTrace.f($0) } ?? "-") newEnd=\(LoomGlideTrace.f(plan.rest)) shown=\(LoomGlideTrace.f(view.glideShown(e).shown)) model=\(LoomGlideTrace.f(e.scrollOffset.y)) position=\(LoomGlideTrace.f(layer.content.position.y)) samples=\(times.count) span=\(String(format: "%.3f", (times.last ?? 0) - (times.first ?? 0)))")
        }
        glide.issued = true
        glide.issuedEnd = plan.rest
        glide.noteIssue()
    }

    private func updateLookahead(_ layer: ScrollLayer, _ plan: LoomGlidePlan, at t: CFTimeInterval, model y: CGFloat) {
        let interval = LoomLayerScrolling.projectionInterval * glide.reachFraction
        let travel = abs(plan.offset(at: t + interval) - y)
        let reach = min(max(travel, plan.speed(at: t) * interval), abs(plan.rest - y))
        layer.glideReach = reach > 1 ? reach * (plan.rest >= y ? 1 : -1) : 0
        let now = min(t, glide.now?() ?? CACurrentMediaTime())
        layer.glideBehind = plan.offset(at: now) - y
    }

    func rebaseGlide(_ e: Element, _ layer: ScrollLayer, by delta: CGFloat? = nil) {
        guard glide.owned, glide.element === e, !glide.settingModel else { return }
        let moved = delta ?? (e.scrollOffset.y - glide.lastModel)
        let maxY = e.maxScrollOffset
        guard abs(moved) > 0.000001 || maxY != glide.lastMaxY else { return }
        glide.base += moved
        glide.lastModel = e.scrollOffset.y
        glide.lastMaxY = maxY
        glide.noteShift(moved)
        guard let plan = glide.plan else { return }
        let shifted = plan.translated(by: moved, maxY: maxY)
        glide.plan = shifted
        if layer.glideTrack != nil {
            layer.glideTrack?.translation += moved
            layer.glideTrack?.position -= moved
            let now = glide.now?() ?? CACurrentMediaTime()
            let bounceMoved = (shifted.bounceTime == nil) != (plan.bounceTime == nil) || abs((shifted.bounceTime ?? 0) - (plan.bounceTime ?? 0)) > 1e-9
            if bounceMoved || abs(shifted.rest - (plan.rest + moved)) > 0.001 {
                if plan.isBouncing(at: now) {
                    glide.releaseAfterImpact = true
                } else if let hit = shifted.bounceTime, hit < (plan.bounceTime ?? .infinity) {
                    glide.reason = "edge"
                    issueGlide(shifted, on: e, layer, at: now)
                } else {
                    glide.reason = "edge"
                    glide.issued = false
                }
            } else if !glide.projectsLazyRows, moved != moved.rounded(), !plan.isBouncing(at: now) {
                glide.reason = "rebase"
                glide.issued = false
            }
        }
    }

    private func setGlideModel(_ e: Element, _ y: CGFloat, maxY: CGFloat, prepare: Bool = false) -> CGFloat {
        let clamped = min(max(0, y), maxY)
        var inner: CGFloat = 0
        if y == clamped {
            if prepare || e.scrollOffset.y != y || e.overscrollY != 0 {
                e.scrollOffset.y = y
                place(e, y, force: true)
                inner = e.scrollOffset.y - y
            }
        } else {
            place(e, y)
        }
        (e.renderObject as? ScrollLayer)?.flashIndicator()
        return inner
    }

    func stopGlide(touching: Bool, reason: @autoclosure () -> String = "") {
        guard glide.owned else { return }
        if LoomGlideTrace.enabled, let e = glide.element, let view {
            let o = view.glideShown(e)
            LoomGlideTrace.log("stop reason=\(reason()) touching=\(touching) at=\(LoomGlideTrace.f(glide.plan?.offset(at: glideTime) ?? e.scrollOffset.y)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown))")
        }
        let element = glide.element
        let shift = (element?.scrollOffset.y ?? 0) - glide.lastModel
        glide.release()
        guard let e = element, e.rendered, let layer = e.renderObject as? ScrollLayer else { return }
        let s = state(e)
        let now = glide.now?() ?? CACurrentMediaTime()
        let y = layer.glideTrack?.offset(at: layer.content.convertTime(now, from: nil)) ?? e.scrollOffset.y
        let maxY = e.maxScrollOffset
        LoomFrameCommit.frame(bracket: true) {
            layer.dropGlide()
            _ = setGlideModel(e, y + shift, maxY: maxY)
        }
        latched = nil
        endLive(s, e)
        if e.overscrollY != 0, !touching, !startPhysicsGlide(e, velocity: 0) {
            place(e, min(max(0, e.scrollOffset.y), e.maxScrollOffset), force: true)
        }
    }

    private func finishGlideStream() {
        LoomGlideTrace.log("stream.end model=\(glide.element.map { LoomGlideTrace.f($0.scrollOffset.y) } ?? "-")")
        guard let e = glide.element else {
            glide.release()
            return
        }
        let s = state(e)
        glide.release()
        latched = nil
        endLive(s, e)
    }

    func resetGlide(_ e: Element) {
        guard glide.element === e else { return }
        stopGlide(touching: true, reason: "programmatic-scroll")
    }
}

extension LoomView {
    @_spi(LoomBench) public func setGlideReplayClock(_ clock: (() -> CFTimeInterval)?) {
        layerScrollMotion.glide.now = clock
    }

    @_spi(LoomBench) public func stepGlideReplay(_ interval: CFTimeInterval) {
        layerScrollMotion.tick(interval)
    }

    public static var glideActive: Bool { LoomTraceClock.glideActive }
    public static var glideAnimationKey: String { LoomLayerScrolling.glideKey }

    public func glidePath(of e: Element) -> LoomGlidePath? {
        guard let layer = e.renderObject as? ScrollLayer else { return nil }
        if let track = layer.glideTrack, !track.times.isEmpty {
            let base = track.position - layer.glideLead
            return LoomGlidePath(times: track.times, offsets: track.times.map { track.offset(at: $0) + base }, content: layer.content)
        }
        guard let blend = layer.trackingBlend, layer.content.convertTime(CACurrentMediaTime(), from: nil) < blend.end else { return nil }
        return LoomGlidePath(times: [blend.begin, blend.end], offsets: [-layer.glideLead - blend.from, -layer.glideLead], content: layer.content)
    }
    public var glideIssues: Int { layerScroll?.glide.issues ?? 0 }
    public var glideShifted: CGFloat { layerScroll?.glide.shifted ?? 0 }
}

enum LoomGlideTrace {
    #if DEBUG || LOOM_BENCH
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["LOOM_GLIDE_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()

    static let enabled: Bool = {
        _ = LoomTraceClock.origin
        return file != nil
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard enabled, let file else { return }
        let line = String(format: "%9.3f %@ glide.", CACurrentMediaTime() - LoomTraceClock.origin, Thread.isMainThread ? "M" : "q") + message() + "\n"
        file.write(Data(line.utf8))
    }

    static func f(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    static func f(_ v: CGFloat) -> String { "" }
    #endif
}

extension LoomView {
    func glideShown(_ e: Element) -> (model: CGFloat, shown: CGFloat, track: CGFloat, lead: CGFloat) {
        guard let layer = e.renderObject as? ScrollLayer else { return (e.scrollOffset.y, e.scrollOffset.y, e.scrollOffset.y, 0) }
        let shown = -(layer.content.presentation()?.position.y ?? layer.content.position.y)
        return (e.scrollOffset.y, shown, e.scrollOffset.y + layer.residualOffsetY(), layer.glideLead)
    }

    func glideRowStats(_ scroll: Element, shown: CGFloat) -> String {
        var rows = 0, unrealized = 0, noLayer = 0, unpaintedFlatRows = 0
        func hasRowContent(_ layer: CALayer) -> Bool {
            guard !layer.isHidden, layer.opacity > 0 else { return false }
            guard layer is FlatLayer, layer.contents == nil, (layer.backgroundColor?.alpha ?? 0) == 0 else { return true }
            return layer.sublayers?.contains(where: hasRowContent) == true
        }
        for fe in runtime.lazyForEaches {
            guard let (s, top) = verticalListTop(fe), s === scroll, fe.rowOffsets.count == fe.rowCount, fe.rowHeightList.count == fe.rowCount else { continue }
            let lo = shown - top, hi = lo + scroll.frame.height
            let offsets = fe.rowOffsets, heights = fe.rowHeightList
            var a = 0, b = offsets.count
            while a < b {
                let m = (a + b) / 2
                if offsets[m] + heights[m] <= lo { a = m + 1 } else { b = m }
            }
            var i = a
            while i < offsets.count, offsets[i] < hi {
                rows += 1
                if let slots = fe.lazyRows, i < slots.count, let row = slots[i] {
                    let layers = Renderer.topLayers(row).filter { $0.superlayer != nil && !$0.isHidden }
                    if layers.isEmpty { noLayer += 1 } else if !layers.contains(where: hasRowContent) { unpaintedFlatRows += 1 }
                } else {
                    unrealized += 1
                }
                i += 1
            }
        }
        return "rows=\(rows) unrealized=\(unrealized) nolayer=\(noLayer) unpainted=\(unpaintedFlatRows) empty=\(rows == unrealized + noLayer + unpaintedFlatRows ? 1 : 0)"
    }

    func traceGlideShift(_ s: Element, _ d: CGFloat, source: @autoclosure () -> String) {
        guard LoomGlideTrace.enabled, d != 0, let l = s.renderObject as? ScrollLayer, l.glideTrack != nil else { return }
        let o = glideShown(s)
        LoomGlideTrace.log("shift source=\(source()) d=\(LoomGlideTrace.f(d)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) lead=\(LoomGlideTrace.f(o.lead)) content=\(LoomGlideTrace.f(s.contentSize.height))")
    }

    func traceGlideUpdate(_ phase: @autoclosure () -> String) {
        guard LoomGlideTrace.enabled, let m = layerScroll, m.glide.owned, let e = m.glide.element, let layer = e.renderObject as? ScrollLayer else { return }
        let o = glideShown(e)
        LoomGlideTrace.log("update.\(phase()) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) track=\(LoomGlideTrace.f(o.track)) lead=\(LoomGlideTrace.f(o.lead)) position=\(LoomGlideTrace.f(layer.content.position.y)) content=\(LoomGlideTrace.f(e.contentSize.height)) maxY=\(LoomGlideTrace.f(e.maxScrollOffset)) residuals=\(layer.hasResiduals) navigation=\(layer.activeNavigation != nil)")
    }
}
