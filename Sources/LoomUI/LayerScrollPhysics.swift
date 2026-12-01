import AppKit
import LoomCore

extension LoomLayerScrollMotion {
    func physicsWheel(_ event: NSEvent) -> Bool {
        let phase = event.phase, momentum = event.momentumPhase
        if phase.isEmpty, !momentum.isEmpty {
            if LoomLayerScrolling.logsMomentum {
                NSLog("loom.momentum t=%.5f dy=%.3f momentum=%lu glide=%d", event.timestamp, Double(-event.scrollingDeltaY), momentum.rawValue, glide.owned ? 1 : 0)
            }
            return true
        }
        let touches = phase.contains(.mayBegin) || (phase.contains(.began) && !physicsTouching)
        if touches, event.hasPreciseScrollingDeltas {
            let now = glide.now?() ?? CACurrentMediaTime()
            let decelerating = glide.owned && (glide.plan.map { now < $0.decelerationEnd } ?? false)
            if !decelerating { physicsRelease.resetStreakAfterDeceleration() }
            physicsRelease.beginTouchTracking(at: event.timestamp)
            physicsTracker.begin(at: phase.contains(.mayBegin) ? event.timestamp : nil)
            physicsTouching = true
        }
        if glide.owned {
            stopGlide(touching: !phase.isEmpty, reason: phase.isEmpty ? "wheel" : "gesture phase=\(phase.rawValue)")
        }
        if phase.contains(.ended) || phase.contains(.cancelled) { physicsTouching = false }
        return false
    }

    func trackPhysicsGesture(_ event: NSEvent) {
        let phase = event.phase
        guard event.hasPreciseScrollingDeltas, phase.contains(.began) || phase.contains(.changed) else { return }
        if phase.contains(.began) { physicsRelease.beginGesture() }
        physicsTracker.move(by: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY), at: event.timestamp)
        physicsRelease.note(recognizerVelocity: physicsTracker.velocity, translation: physicsTracker.translation)
    }

    func releaseVelocity(at t: TimeInterval) -> CGPoint {
        guard let moved = physicsTracker.lastMoveTime, t - moved <= LoomScrollPhysics.restingFingerTimeout else { return .zero }
        return physicsTracker.velocity
    }

    func releasePhysics(_ e: Element, _ s: State, at t: TimeInterval) {
        let outcome = physicsRelease.release(recognizerVelocity: releaseVelocity(at: t), at: t)
        physicsTouching = false
        var velocity: CGFloat = 0
        var vScale: CGFloat = 1
        if case let .decelerate(v, scale) = outcome {
            velocity = v.y
            vScale = scale
        }
        if velocity != 0 || s.visual != 0 || e.overscrollY != 0, startPhysicsGlide(e, s, velocity: velocity, vScale: vScale) { return }
        if s.visual != 0 {
            beginSpring(s, velocity: velocity)
        }
        scheduleLiveEnd(s, e)
    }

    @discardableResult
    func startPhysicsGlide(_ e: Element, _ s: State, velocity v: CGFloat, vScale: CGFloat) -> Bool {
        guard let view, e.rendered, let layer = e.renderObject as? ScrollLayer, !layer.horizontal else { return false }
        if glide.owned { stopGlide(touching: true, reason: "release") }
        let t = glide.now?() ?? CACurrentMediaTime()
        let model = e.scrollOffset.y
        let plan = glidePlan(e, layer, at: t, from: model, velocity: v, vScale: vScale)
        guard plan.finish > t else { return false }
        glide.release()
        glide.element = e
        glide.owned = true
        glide.projectsLazyRows = view.runtime.lazyForEaches.contains { view.verticalListTop($0)?.scroll === e }
        glide.reachFraction = glide.projectsLazyRows ? LoomLayerScrolling.glideRampStart : 1
        reportGlidePath(of: layer, e)
        glide.lastModel = model
        glide.lastMaxY = e.maxScrollOffset
        glide.issued = false
        glide.plan = plan
        glide.reason = "release"
        LoomTraceClock.glideActive = true
        s.springing = false
        s.raw = 0
        gliding = true
        lastInput = CACurrentMediaTime()
        if LoomGlideTrace.enabled {
            LoomGlideTrace.log("physics v=\(String(format: "%.3f", Double(v))) vScale=\(String(format: "%.2f", Double(vScale))) model=\(LoomGlideTrace.f(model)) rest=\(LoomGlideTrace.f(plan.rest)) impact=\(plan.impact.map { LoomGlideTrace.f($0.edge) } ?? "-") finish=\(String(format: "%.3f", plan.finish - t))")
        }
        LoomFrameCommit.frame(bracket: true) { _ = tickGlide() }
        startFrames()
        return true
    }
}
