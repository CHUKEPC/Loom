import AppKit
import LoomCore

public enum LoomLayerScrolling {
    static var rubberCoefficient: CGFloat { LoomScrollPhysics.rubberBandCoefficient }
    static let lineScroll: CGFloat = 24
    static let liveEndDelay: Double = 0.05
    static let scrollSettle: Double = 9.23

    static func rubber(_ x: CGFloat, dimension d: CGFloat) -> CGFloat {
        guard d > 0, x != 0 else { return 0 }
        let v = (1 - 1 / (abs(x) * rubberCoefficient / d + 1)) * d
        return x < 0 ? -v : v
    }

    static func unrubber(_ v: CGFloat, dimension d: CGFloat) -> CGFloat {
        guard d > 0, v != 0 else { return 0 }
        let a = min(abs(v), d * 0.999)
        let x = (1 / (1 - a / d) - 1) * d / rubberCoefficient
        return v < 0 ? -x : x
    }

    static func scrollAnimation(duration: Double) -> CASpringAnimation {
        let w = scrollSettle / max(0.05, duration)
        let a = CASpringAnimation(keyPath: "position")
        a.mass = 1
        a.stiffness = CGFloat(w * w)
        a.damping = CGFloat(2 * w)
        a.initialVelocity = 0
        a.duration = duration
        return a
    }

}

extension Element {
    var overscrollY: CGFloat {
        let y = scrollOffset.y
        if y < 0 { return y }
        let maxY = maxScrollOffset
        return y > maxY ? y - maxY : 0
    }
}

final class LoomLayerScrollMotion {
    final class State {
        weak var element: Element?
        var raw: CGFloat = 0
        var visual: CGFloat = 0
        var springFrom: CGFloat = 0
        var springVelocity: CGFloat = 0
        var springTime: CGFloat = 0
        var springing = false
        var tracking = false
        var live = false
        var liveEnd: DispatchWorkItem?
        init(_ e: Element) { element = e }
    }

    struct Pending {
        weak var element: Element?
        var dy: CGFloat
        let bounce: Bool
    }

    static let idleHold: CFTimeInterval = 0.1
    static let gestureHold: CFTimeInterval = 0.5

    private(set) weak var view: LoomView?
    private var states: [ObjectIdentifier: State] = [:]
    private var stopFrames: (() -> Void)?
    private var framesPrimed = false
    private var lastDirectStep: CFTimeInterval = 0
    weak var latched: Element?
    private var knobDrag: (element: Element, startY: CGFloat, startOffset: CGFloat)?
    private weak var hovered: ScrollLayer?
    var pending: Pending?
    private var tracking = false
    var gliding = false
    var lastInput: CFTimeInterval = 0
    let glide = LoomLayerGlide()
    var physicsRelease = LoomScrollRelease()
    var physicsTracker = LoomScrollVelocityTracker()
    var physicsTouching = false
    var scheduleLiveEndWork: (Double, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }

    init(view: LoomView) {
        self.view = view
    }

    deinit {
        stopFrames?()
        for s in states.values { s.liveEnd?.cancel() }
    }

    var isMoving: Bool { stopFrames != nil }

    func state(_ e: Element) -> State {
        let id = ObjectIdentifier(e)
        if let s = states[id], s.element === e { return s }
        let s = State(e)
        states[id] = s
        return s
    }

    private func bounces(_ e: Element) -> Bool {
        guard let view else { return false }
        return view.scrollElasticity != .none && e.style.elastic != .none
    }

    func bounces(_ e: Element, top: Bool) -> Bool {
        guard bounces(e) else { return false }
        return top ? e.style.elastic.top : e.style.elastic.bottom
    }

    private func movedElsewhere(_ s: State, _ e: Element) -> Bool {
        let side = s.visual != 0 ? s.visual : s.springing ? s.springVelocity : 0
        if side < 0 { return abs(e.scrollOffset.y - s.visual) > 0.5 }
        if side > 0 { return abs(e.scrollOffset.y - e.maxScrollOffset - s.visual) > 0.5 }
        return abs(e.overscrollY - s.visual) > 0.5
    }

    private func reconcile(_ s: State, _ e: Element) {
        let actual = e.overscrollY
        guard movedElsewhere(s, e) else {
            if abs(e.overscrollY - s.visual) > 0.5 { apply(s, e, s.visual, force: true) }
            return
        }
        s.springing = false
        s.visual = actual
        s.raw = LoomLayerScrolling.unrubber(actual, dimension: e.frame.height)
    }

    func wheel(_ event: NSEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        if physicsWheel(event) { return true }
        trackPhysicsGesture(event)
        if deferredToFrames(event) { return wheelStep(event, at: p, scrolling: target) }
        var handled = false
        let clock = view?.frameClock
        let started = clock?.paces == true ? CACurrentMediaTime() : 0
        LoomFrameCommit.frame(bracket: event.scrollingDeltaY != 0) { handled = wheelStep(event, at: p, scrolling: target) }
        if started > 0 { clock?.noteWork(CACurrentMediaTime() - started) }
        return handled
    }

    private func deferredToFrames(_ event: NSEvent) -> Bool {
        guard let view else { return false }
        let gesture = !event.phase.isEmpty
        let steady = !gesture || event.phase == .changed
        return steady && view.canDeferToFrames
    }

    private func wheelStep(_ event: NSEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        guard let view else { return false }
        let phase = event.phase
        let precise = event.hasPreciseScrollingDeltas
        let gesture = !phase.isEmpty
        let bouncing = precise && gesture && view.scrollElasticity != .none
        if phase.contains(.began) || phase.contains(.mayBegin) || !gesture {
            latched = target ?? view.layerScrollTarget(at: p, bouncing: bouncing)
        }
        guard let e = latched ?? target ?? view.layerScrollTarget(at: p, bouncing: bouncing), e.rendered else { return false }
        let s = state(e)
        reconcile(s, e)
        let dy = -(precise ? event.scrollingDeltaY : event.scrollingDeltaY * LoomLayerScrolling.lineScroll)
        let canBounce = bouncing && bounces(e)
        lastInput = CACurrentMediaTime()
        if phase.contains(.began) {
            tracking = true
            lastDirectStep = CACurrentMediaTime()
        }
        let lifted = phase.contains(.ended) || phase.contains(.cancelled)
        if lifted { tracking = false }

        let steady = !gesture || phase == .changed
        if steady, view.canDeferToFrames, !stepsDirectly(gesture: gesture) {
            if let p = pending, p.element === e, p.bounce == canBounce {
                var queued = p.dy
                if (queued < 0 && dy > 0) || (queued > 0 && dy < 0) {
                    let maximum = e.maxScrollOffset
                    let residual = (e.renderObject as? ScrollLayer)?.residualOffsetY() ?? 0
                    let offset = min(max(0, e.scrollOffset.y + residual), maximum) + s.raw
                    if !canBounce || !e.style.elastic.top {
                        queued = max(queued, -offset)
                    }
                    if !canBounce || !e.style.elastic.bottom {
                        queued = min(queued, maximum - offset)
                    }
                }
                pending?.dy = queued + dy
            } else {
                flush()
                pending = Pending(element: e, dy: dy, bounce: canBounce)
            }
            startFrames()
            return true
        }
        if lifted, precise { flush() } else { flushBlended() }

        if phase.contains(.mayBegin) || phase.contains(.began) {
            s.tracking = true
            if s.springing {
                s.springing = false
                s.raw = LoomLayerScrolling.unrubber(s.visual, dimension: e.frame.height)
            }
            if phase.contains(.began) { beginLive(s, e) }
        }
        if dy != 0 { consume(dy, on: e, state: s, bounce: canBounce) }
        if lifted {
            s.tracking = false
            if precise {
                releasePhysics(e, s, at: event.timestamp)
            } else {
                if s.visual != 0 { beginSpring(s) }
                scheduleLiveEnd(s, e)
            }
        }
        if tracking || gliding, view.canDeferToFrames { startFrames() }
        return true
    }

    private func stepsDirectly(gesture: Bool) -> Bool {
        guard gesture, !framesPrimed, pending == nil, let clock = view?.frameClock else { return false }
        let native = clock.framePeriod > 0 ? clock.framePeriod / Double(max(1, clock.rateDivisor)) : 1.0 / 120
        let now = CACurrentMediaTime()
        guard now - lastDirectStep >= native * 0.75 else { return false }
        lastDirectStep = now
        return true
    }

    private var pendingStep: (element: Element, offset: CGFloat, dy: CGFloat)? {
        pending.flatMap { p in p.element.map { (element: $0, offset: $0.scrollOffset.y, dy: p.dy) } }
    }

    private func flushBlended() {
        let paced = pendingStep
        flush()
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
    }

    func flush() {
        guard let p = pending else { return }
        pending = nil
        guard let e = p.element, e.rendered else { return }
        let s = state(e)
        if p.dy != 0 { consume(p.dy, on: e, state: s, bounce: p.bounce) }
    }

    private func consume(_ dy: CGFloat, on e: Element, state s: State, bounce: Bool) {
        guard let view else { return }
        let stretch: CGFloat = 1
        var rest = dy
        if s.raw != 0 {
            let back = s.raw > 0 ? max(-s.raw, min(0, rest)) : min(-s.raw, max(0, rest))
            s.raw += back
            rest -= back
            if abs(s.raw) < 0.01 { s.raw = 0 }
            if (s.raw > 0 && rest > 0) || (s.raw < 0 && rest < 0) {
                s.raw += rest * stretch
                rest = 0
            }
        }
        var restored = false
        if rest != 0 {
            if e.overscrollY != 0 {
                e.scrollOffset.y = min(max(0, e.scrollOffset.y), e.maxScrollOffset)
                restored = true
            }
            let before = e.scrollOffset.y
            let maxY = e.maxScrollOffset
            let target = before + rest
            view.scrollByUser(e, by: rest)
            if e.scrollOffset.y != before { restored = false }
            (e.renderObject as? ScrollLayer)?.flashIndicator()
            if bounce {
                if target < 0, e.scrollOffset.y <= 0.5, bounces(e, top: true) { s.raw += target * stretch }
                else if target > maxY, e.scrollOffset.y >= maxY - 0.5, bounces(e, top: false) { s.raw += (target - maxY) * stretch }
            }
        }
        if !bounce { s.raw = 0 }
        apply(s, e, LoomLayerScrolling.rubber(s.raw, dimension: e.frame.height), force: restored)
    }

    func apply(_ s: State, _ e: Element, _ v: CGFloat, force: Bool = false) {
        guard let view else { return }
        let scale = max(1, (e.renderObject as? CALayer)?.contentsScale ?? 2)
        let v = (v * scale).rounded() / scale
        s.visual = v
        let maxY = e.maxScrollOffset
        let y = v < 0 ? v : v > 0 ? maxY + v : min(max(0, e.scrollOffset.y), maxY)
        if v != 0, !e.elasticOffsets { e.elasticOffsets = true }
        guard y != e.scrollOffset.y || force else { return }
        view.releaseHeldPositionForNavigation(e)
        e.scrollOffset.y = y
        e.sticksToBottom = y >= maxY - 0.5
        view.scrollMotionStep = true
        view.applyScroll(e)
        view.scrollMotionStep = false
    }

    func beginSpring(_ s: State, velocity: CGFloat = 0) {
        s.springing = true
        s.springFrom = s.visual
        s.springVelocity = velocity
        s.springTime = 0
        s.raw = 0
        startFrames()
    }

    func startFrames() {
        guard stopFrames == nil, let view else { return }
        framesPrimed = false
        stopFrames = view.loomScrollFrames { [weak self] dt in self?.tick(dt) }
    }

    func tick(_ dt: Double) {
        framesPrimed = true
        let active = pending != nil || glide.wantsFrame || states.values.contains { $0.springing }
        LoomFrameCommit.tick(active: active) { tickStep(dt) }
    }

    private func tickStep(_ dt: Double) {
        let paced = pendingStep
        let traced = LoomGlideTrace.enabled
        let began = traced ? CACurrentMediaTime() : 0
        flush()
        let flushed = traced ? CACurrentMediaTime() : 0
        var active = false
        for (id, s) in states {
            guard let e = s.element else {
                s.liveEnd?.cancel()
                states[id] = nil
                continue
            }
            guard s.springing else { continue }
            if movedElsewhere(s, e) {
                s.springing = false
                s.visual = e.overscrollY
                if s.visual != 0, !s.tracking {
                    beginSpring(s)
                    active = true
                }
                continue
            }
            s.springTime += CGFloat(min(dt, 1.0 / 30))
            let spring = LoomScrollPhysics.spring(from: s.springFrom, velocity: s.springVelocity, ms: s.springTime * 1000)
            if abs(spring.velocity) < LoomScrollPhysics.velocityFloor, abs(spring.offset) <= LoomScrollPhysics.settleTolerance {
                s.springing = false
                apply(s, e, 0)
            } else {
                apply(s, e, spring.offset)
                active = true
            }
        }
        let springs = traced ? CACurrentMediaTime() : 0
        if tickGlide() { active = true }
        let glided = traced ? CACurrentMediaTime() : 0
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
        if traced, CACurrentMediaTime() - began > 0.004 {
            LoomGlideTrace.log("scroll.tick total=\(String(format: "%.2f", (CACurrentMediaTime() - began) * 1000)) flush=\(String(format: "%.2f", (flushed - began) * 1000)) springs=\(String(format: "%.2f", (springs - flushed) * 1000)) glide=\(String(format: "%.2f", (glided - springs) * 1000)) blend=\(String(format: "%.2f", (CACurrentMediaTime() - glided) * 1000))")
        }
        let hold = tracking || gliding ? LoomLayerScrollMotion.gestureHold : LoomLayerScrollMotion.idleHold
        if !active, pending == nil, CACurrentMediaTime() - lastInput > hold {
            tracking = false
            gliding = false
            stopFrames?()
            stopFrames = nil
        }
    }

    private func beginLive(_ s: State, _ e: Element) {
        s.liveEnd?.cancel()
        s.liveEnd = nil
        guard !s.live else { return }
        s.live = true
        view?.notifyLiveScroll(e, started: true)
    }

    func endLive(_ s: State, _ e: Element) {
        s.liveEnd?.cancel()
        s.liveEnd = nil
        guard s.live else { return }
        s.live = false
        view?.notifyLiveScroll(e, started: false)
    }

    func scheduleLiveEnd(_ s: State, _ e: Element) {
        guard s.live else { return }
        s.liveEnd?.cancel()
        let work = DispatchWorkItem { [weak self, weak s, weak e] in
            guard let self, let s, let e else { return }
            self.endLive(s, e)
        }
        s.liveEnd = work
        scheduleLiveEndWork(LoomLayerScrolling.liveEndDelay, work)
    }

    func reset(_ e: Element) {
        resetGlide(e)
        if pending?.element === e { pending = nil }
        guard let s = states[ObjectIdentifier(e)] else { return }
        s.raw = 0
        s.springing = false
        s.visual = 0
    }

    private func scrollerTarget(at p: CGPoint) -> (Element, ScrollLayer, CGRect)? {
        guard let view, let e = view.layerScrollTarget(at: p), let l = e.renderObject as? ScrollLayer, l.indicatorScrollable else { return nil }
        let r = view.rect(of: e)
        guard p.x >= r.maxX - ScrollLayer.scrollerHitWidth, r.contains(p) else { return nil }
        return (e, l, r)
    }

    func hover(at p: CGPoint?) {
        guard knobDrag == nil else { return }
        let target = p.flatMap { scrollerTarget(at: $0)?.1 }
        guard hovered !== target else { return }
        hovered?.setIndicatorExpanded(false)
        target?.setIndicatorExpanded(true)
        hovered = target
    }

    func scrollerMouseDown(at p: CGPoint) -> Bool {
        guard let view, let (e, l, r) = scrollerTarget(at: p) else { return false }
        if hovered !== l {
            hovered?.setIndicatorExpanded(false)
            hovered = l
        }
        l.setIndicatorExpanded(true)
        let knob = l.knobRect(offset: e.scrollOffset.y, contentSize: e.contentSize).offsetBy(dx: r.minX, dy: r.minY)
        if p.y >= knob.minY && p.y <= knob.maxY {
            knobDrag = (e, p.y, e.scrollOffset.y)
            return true
        }
        if NSEvent.modifierFlags.contains(.option) {
            let h = r.height - l.scrollerInsets.top - l.scrollerInsets.bottom, travel = max(1, h - knob.height)
            let fraction = max(0, min(1, (p.y - r.minY - l.scrollerInsets.top - knob.height / 2) / travel))
            view.scroll(e, toOffset: fraction * e.maxScrollOffset, animated: false)
            knobDrag = (e, p.y, e.scrollOffset.y)
        } else {
            let page = max(1, r.height - 24)
            view.scroll(e, toOffset: e.scrollOffset.y + (p.y < knob.minY ? -page : page), animated: true)
        }
        return true
    }

    func scrollerMouseDragged(at p: CGPoint) -> Bool {
        guard let view, let drag = knobDrag else { return false }
        let e = drag.element
        guard let l = e.renderObject as? ScrollLayer else { knobDrag = nil; return false }
        let h = e.frame.height - l.scrollerInsets.top - l.scrollerInsets.bottom
        let knob = l.knobRect(offset: e.scrollOffset.y, contentSize: e.contentSize)
        let travel = max(1, h - knob.height)
        let y = drag.startOffset + (p.y - drag.startY) * e.maxScrollOffset / travel
        view.scroll(e, toOffset: y, animated: false)
        l.showIndicator()
        return true
    }

    func scrollerMouseUp(at p: CGPoint) -> Bool {
        guard let drag = knobDrag else { return false }
        knobDrag = nil
        (drag.element.renderObject as? ScrollLayer)?.flashIndicator()
        hover(at: p)
        return true
    }

    func keyDown(_ event: NSEvent) -> Bool {
        guard let view, let e = view.layerScrollTarget(at: nil), e.maxScrollOffset > 0 else { return false }
        let page = max(1, e.frame.height - 24)
        let y = e.scrollOffset.y
        let target: CGFloat
        switch event.keyCode {
        case 116: target = y - page
        case 121: target = y + page
        case 115: target = 0
        case 119: target = e.maxScrollOffset
        case 49: target = event.modifierFlags.contains(.shift) ? y - page : y + page
        default: return false
        }
        view.scroll(e, toOffset: target, animated: !event.isARepeat)
        (e.renderObject as? ScrollLayer)?.flashIndicator()
        return true
    }
}

extension LoomView {
    var layerScrollMotion: LoomLayerScrollMotion {
        if let m = layerScroll { return m }
        let m = LoomLayerScrollMotion(view: self)
        layerScroll = m
        return m
    }

    func layerScrollTarget(at p: CGPoint?, bouncing: Bool = false) -> Element? {
        if let p {
            if let e = hit(runtime.root, p, { $0.kind == .scroll && $0.contentSize.height > $0.frame.height })?.0 { return e }
            guard bouncing else { return nil }
            return hit(runtime.root, p, { $0.kind == .scroll && $0.style.elastic != .none })?.0
        }
        guard let e = firstScroll(), e.rendered, !e.style.hidden else { return nil }
        return e
    }

    @discardableResult
    public func addLiveScrollObserver(_ observer: @escaping (Element, Bool) -> Void) -> Int {
        nextScrollObserver += 1
        liveScrollObservers.append((nextScrollObserver, observer))
        return nextScrollObserver
    }

    public func removeLiveScrollObserver(_ id: Int) {
        liveScrollObservers.removeAll { $0.id == id }
    }

    public func autoscroll(_ e: Element, with event: NSEvent) {
        guard e.rendered, e.maxScrollOffset > 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let r = rect(of: e)
        let dy = p.y < r.minY ? p.y - r.minY : p.y > r.maxY ? p.y - r.maxY : 0
        guard dy != 0 else { return }
        let before = e.scrollOffset.y
        scrollByUser(e, by: dy)
        if e.scrollOffset.y != before { (e.renderObject as? ScrollLayer)?.flashIndicator() }
    }

    func notifyLiveScroll(_ e: Element, started: Bool) {
        for (_, observer) in liveScrollObservers { observer(e, started) }
    }

    public func overscroll(of e: Element) -> CGFloat {
        e.overscrollY
    }
}
