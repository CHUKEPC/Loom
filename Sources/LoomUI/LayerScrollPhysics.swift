import AppKit
import LoomCore

extension NSEvent {
    var loomTrackpadSample: ScrollGestureVelocityModel.Event {
        let source = cgEvent
        let unacceleratedX = source.map { Double($0.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) } ?? Double(scrollingDeltaX)
        let unacceleratedY = source.map { Double($0.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) } ?? Double(scrollingDeltaY)
        let count = source.map { Int($0.getIntegerValueField(.scrollWheelEventScrollCount)) } ?? 0
        return ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(scrollingDeltaX),
            acceleratedDeltaY: Double(scrollingDeltaY),
            unacceleratedDeltaX: unacceleratedX,
            unacceleratedDeltaY: unacceleratedY,
            timestamp: timestamp,
            phase: ScrollGestureVelocityModel.Phase(rawValue: phase.rawValue),
            momentumPhase: ScrollGestureVelocityModel.Phase(rawValue: momentumPhase.rawValue),
            scrollCount: count
        )
    }
}

extension LoomLayerScrollMotion {
    func absorbSystemMomentum(_ event: NSEvent) -> Bool {
        let momentum = event.momentumPhase
        guard event.phase.isEmpty, !momentum.isEmpty else { return false }
        if LoomLayerScrolling.logsMomentum {
            NSLog("loom.momentum t=%.5f dy=%.3f momentum=%lu glide=%d", event.timestamp, Double(-event.scrollingDeltaY), momentum.rawValue, glide.owned ? 1 : 0)
        }
        guard glide.owned, trackpad != nil else { return true }
        trackpad?.receive(event.loomTrackpadSample)
        guard momentum.contains(.ended) || momentum.contains(.cancelled), let e = glide.element, let model = trackpad else { return true }
        var shown = e.scrollOffset.y
        if let layer = e.renderObject as? ScrollLayer, let track = layer.glideTrack {
            shown = track.offset(at: layer.content.convertTime(glide.now?() ?? CACurrentMediaTime(), from: nil))
        }
        if model.systemMomentumEndFreezesGlide(atShownOrigin: Double(shown)) {
            stopGlide(touching: true, reason: "system-momentum-end")
        }
        return true
    }

    func trackpadGeometry(_ e: Element) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomLayerScrolling.unboundedEdge)
        let maxY = Double(e.maxScrollOffset)
        return ScrollRubberBandModel.Geometry(
            minimumOffset: bounces(e, top: true) ? 0 : -far,
            maximumOffset: bounces(e, top: false) ? maxY : maxY + far,
            clipHeight: Double(e.frame.height)
        )
    }

    func beginTrackpad(_ e: Element, _ sample: ScrollGestureVelocityModel.Event) {
        let scale = max(1, (e.renderObject as? CALayer)?.contentsScale ?? 2)
        trackpad = ScrollTrackpadGestureModel(
            origin: Double(e.scrollOffset.y),
            geometry: trackpadGeometry(e),
            initialDeltaX: sample.unacceleratedDeltaX,
            initialDeltaY: sample.unacceleratedDeltaY,
            timestamp: sample.timestamp,
            pointsPerPixel: Double(1 / scale)
        )
        trackpadElement = e
    }

    func synchronizeDeferredTrackpad() {
        guard trackpadDirty else { return }
        trackpadDirty = false
        guard let e = trackpadElement, e.rendered else { return }
        synchronizeTrackpad(e)
    }

    private func alignTrackpad(with e: Element) {
        trackpad?.geometry = trackpadGeometry(e)
        let shown = Double(e.scrollOffset.y)
        if let origin = trackpad?.canonicalOrigin, abs(origin - shown) > 1e-6 {
            trackpad?.moveCanonicalOrigin(to: shown)
        }
    }

    private func clampedToStiffEdges(_ e: Element, _ y: CGFloat) -> CGFloat {
        let lower: CGFloat = bounces(e, top: true) ? -.infinity : 0
        let upper: CGFloat = bounces(e, top: false) ? .infinity : e.maxScrollOffset
        return min(max(y, lower), upper)
    }

    func synchronizeTrackpad(_ e: Element) {
        trackpadDirty = false
        guard trackpad != nil else { return }
        alignTrackpad(with: e)
        guard let tick = trackpad?.synchronize() else { return }
        let origin = CGFloat(tick.canonicalOrigin)
        let clamped = clampedToStiffEdges(e, origin)
        if clamped != origin { trackpad?.moveCanonicalOrigin(to: Double(clamped)) }
        move(e, to: clamped)
    }

    private func move(_ e: Element, to y: CGFloat) {
        guard let view else { return }
        let before = e.scrollOffset.y
        guard y != before else { return }
        let maxY = e.maxScrollOffset
        if before >= 0, before <= maxY, y >= 0, y <= maxY {
            view.scrollByUser(e, by: y - before)
        } else {
            place(e, y)
        }
        (e.renderObject as? ScrollLayer)?.flashIndicator()
    }

    func releaseTrackpad(_ e: Element, _ s: State) {
        guard trackpad != nil else {
            scheduleLiveEnd(s, e)
            return
        }
        alignTrackpad(with: e)
        guard let lift = trackpad?.lift() else { return }
        move(e, to: clampedToStiffEdges(e, CGFloat(lift.origin)))
        let seed = CGFloat(lift.velocity)
        let outOfBounds = e.overscrollY != 0
        if seed != 0 || outOfBounds, startPhysicsGlide(e, velocity: seed) { return }
        if outOfBounds { place(e, min(max(0, e.scrollOffset.y), e.maxScrollOffset), force: true) }
        scheduleLiveEnd(s, e)
    }

    @discardableResult
    func startPhysicsGlide(_ e: Element, velocity v: CGFloat) -> Bool {
        guard let view, e.rendered, let layer = e.renderObject as? ScrollLayer, !layer.horizontal else { return false }
        if glide.owned { stopGlide(touching: true, reason: "release") }
        let t = glide.now?() ?? CACurrentMediaTime()
        let model = e.scrollOffset.y
        let plan = glidePlan(e, layer, at: t, from: model, velocity: v)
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
        gliding = true
        lastInput = CACurrentMediaTime()
        if LoomGlideTrace.enabled {
            LoomGlideTrace.log("physics v=\(String(format: "%.1f", Double(v))) model=\(LoomGlideTrace.f(model)) rest=\(LoomGlideTrace.f(plan.rest)) bounce=\(plan.bounceTime.map { String(format: "%.3f", $0 - t) } ?? "-") finish=\(String(format: "%.3f", plan.finish - t))")
        }
        LoomFrameCommit.frame(bracket: true) { _ = tickGlide() }
        startFrames()
        return true
    }
}
