import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class LayerScrollPhysicsTests: XCTestCase {
    private var ignoredOcclusion = false
    private let frame = 1.0 / 120
    private var clock = 1000.0

    override func setUp() {
        super.setUp()
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
        clock = 1000
    }

    override func tearDown() {
        LoomView.framesIgnoreOcclusion = ignoredOcclusion
        super.tearDown()
    }

    private func make(rows: Int = 300, height: CGFloat = 400, modifier: String = "") throws -> (LoomView, NSWindow, Element, ScrollLayer) {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                for i in range(\(rows)) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }
        }\(modifier)
        """
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: height))
        view.hostedViewsFollowScroll = true
        window.contentView = view
        view.updateNow()
        view.layerScrollMotion.glide.now = { [unowned self] in self.clock }
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        return (view, window, scroll, layer)
    }

    private func event(_ dy: CGFloat, phase: Int64, momentum: Int64 = 0, scrollCount: Int64 = 0, at time: Double) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy.rounded()), wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        cg.setIntegerValueField(.scrollWheelEventScrollCount, value: scrollCount)
        cg.timestamp = CGEventTimestamp(time * 1e9)
        var e = try XCTUnwrap(NSEvent(cgEvent: cg))
        if abs(e.timestamp - time) > 0.001 {
            var info = mach_timebase_info()
            mach_timebase_info(&info)
            cg.timestamp = CGEventTimestamp(time * 1e9 * Double(info.denom) / Double(info.numer))
            e = try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        return e
    }

    private func send(_ view: LoomView, _ dy: CGFloat, phase: Int64 = 0, momentum: Int64 = 0, scrollCount: Int64 = 0) throws {
        let e = try event(dy, phase: phase, momentum: momentum, scrollCount: scrollCount, at: clock)
        XCTAssertEqual(e.momentumPhase.rawValue, UInt(momentum == 3 ? 8 : momentum == 2 ? 4 : momentum == 1 ? 1 : 0))
        view.scrollWheel(with: e, at: CGPoint(x: 100, y: 100))
    }

    private func advance(_ view: LoomView, frames: Int = 1) {
        for _ in 0..<frames {
            clock += frame
            view.layerScrollMotion.tick(frame)
        }
    }

    private func flick(_ view: LoomView, speed: CGFloat, events: Int = 10, restBeforeLift: Double = 0, scrollCount: Int64 = 0) throws {
        try send(view, 0, phase: 128)
        clock += frame
        let step = -speed * CGFloat(frame)
        try send(view, step, phase: 1, scrollCount: scrollCount)
        view.layerScrollMotion.tick(frame)
        for _ in 1..<events {
            clock += frame
            try send(view, step, phase: 2, scrollCount: scrollCount)
            view.layerScrollMotion.tick(frame)
        }
        clock += frame + restBeforeLift
        try send(view, 0, phase: 4, scrollCount: scrollCount)
    }

    private func reference(from origin: CGFloat, velocity: CGFloat, maxY: CGFloat, clip: CGFloat = 400, scale: CGFloat = 2) -> LoomScrollMomentum {
        LoomScrollMomentum(initialOrigin: Double(origin), velocity: Double(velocity), documentHeight: Double(maxY + clip), clipHeight: Double(clip), constrainedMinOrigin: 0, tolerance: Double(1 / scale))
    }

    func testThePlanIsTheCatesMomentumInScrollSpace() {
        let cases: [(x0: CGFloat, v: CGFloat, maxY: CGFloat)] = [
            (1000, 3000, 20000), (1000, -3000, 20000), (9500, 4000, 10000), (2000, 2500, 100000),
            (-80, 0, 5000), (5080, 1500, 5000), (300, -400, 5000), (0, -2000, 5000), (-21, -600, 1600), (1609, 0, 1600),
        ]
        for c in cases {
            let plan = LoomGlidePlan(at: 10, from: c.x0, velocity: c.v, maxY: c.maxY, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
            let model = reference(from: c.x0, velocity: c.v, maxY: c.maxY)
            let label = "x0=\(c.x0) v=\(c.v)"
            XCTAssertEqual(plan.finish, 10 + model.durationUntilStop, accuracy: 1e-12, label)
            XCTAssertEqual(Double(plan.rest), model.destinationOrigin, accuracy: 1e-9, label)
            for i in 0...Int(model.durationUntilStop * 1000) + 5 {
                let t = Double(i) / 1000
                XCTAssertEqual(Double(plan.offset(at: 10 + t)), model.position(at: t), accuracy: 1e-9, "\(label) t=\(t)")
            }
        }
    }

    func testTranslatingThePlanByWholePointsKeepsItsStartTimeAndDestination() {
        let plan = LoomGlidePlan(at: 10, from: 1000.25, velocity: 2800, maxY: 20000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        let moved = plan.translated(by: 37, maxY: 20037)
        XCTAssertEqual(moved.anchorTime, plan.anchorTime)
        XCTAssertEqual(moved.finish, plan.finish, accuracy: 1e-12)
        XCTAssertEqual(moved.rest, plan.rest + 37)
        for t in stride(from: 10.0, through: plan.finish, by: 0.0173) {
            XCTAssertEqual(moved.offset(at: t), plan.offset(at: t) + 37)
        }
    }

    func testTranslatingThePlanResynchronizesTheMomentumLikeAppKit() {
        let cases: [(x0: CGFloat, v: CGFloat, maxY: CGFloat, moved: CGFloat, newMaxY: CGFloat)] = [
            (1000.25, 2800, 20000, 37.4, 20037.4), (1000, 2800, 20000, 0, 1600), (9000, 4000, 9500, 120.5, 9620.5),
            (2000, -3000, 20000, -44.5, 20000), (500, 40000, 200000, 12.25, 200012.25), (300, -900, 5000, 0, 9000),
        ]
        for c in cases {
            let plan = LoomGlidePlan(at: 10, from: c.x0, velocity: c.v, maxY: c.maxY, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
            let moved = plan.translated(by: c.moved, maxY: c.newMaxY)
            let resynchronized = LoomScrollMomentum(
                initialOrigin: plan.momentum.initialOrigin + Double(c.moved),
                velocity: plan.momentum.initialVelocity,
                documentHeight: Double(c.newMaxY) + 400,
                clipHeight: 400,
                constrainedMinOrigin: 0,
                tolerance: 0.5,
                decelerationRate: plan.momentum.decelerationRate
            )
            let label = "x0=\(c.x0) v=\(c.v) moved=\(c.moved) maxY=\(c.newMaxY)"
            XCTAssertEqual(moved.anchorTime, plan.anchorTime, label)
            XCTAssertEqual(moved.finish, 10 + resynchronized.durationUntilStop, accuracy: 1e-12, label)
            XCTAssertEqual(Double(moved.rest), resynchronized.destinationOrigin, label)
            for i in 0...Int(resynchronized.durationUntilStop * 1000) + 5 {
                let t = Double(i) / 1000
                XCTAssertEqual(Double(moved.offset(at: 10 + t)), resynchronized.position(at: t), "\(label) t=\(t)")
            }
        }
    }

    func testAStretchedReleaseTowardTheFarEdgeTeleportsAsAppKitDoes() {
        let plan = LoomGlidePlan(at: 3, from: -10, velocity: 900, maxY: 100, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        XCTAssertGreaterThan(plan.finish, 3, "the release is not dropped")
        XCTAssertEqual(plan.rest, 100)
        XCTAssertEqual(plan.offset(at: 3), 90, "AppKit's elastic term uses the near edge's stretch with the far edge's bound and jumps from -10 to 90 at t = 0")
        XCTAssertEqual(plan.samples(from: 3).offsets.first, 90)
    }

    func testAStiffEdgeStopsTheGlideWhereItArrives() {
        let plan = LoomGlidePlan(at: 0, from: 1500, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: false, scale: 2)
        XCTAssertEqual(plan.rest, 1600)
        XCTAssertNil(plan.bounceTime)
        XCTAssertLessThan(plan.finish, LoomScrollMomentum(initialOrigin: 1500, velocity: 3000, documentHeight: 1e9, clipHeight: 400, constrainedMinOrigin: 0).durationUntilStop)
        for t in stride(from: 0.0, through: plan.finish + 0.5, by: 0.01) {
            XCTAssertLessThanOrEqual(plan.offset(at: t), 1600)
        }
        XCTAssertEqual(plan.offset(at: plan.finish), 1600)
        XCTAssertEqual(plan.offset(at: plan.finish - 0.0001), 1600, accuracy: 1)
        let atTheEdge = LoomGlidePlan(at: 0, from: 1600, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: false, scale: 2)
        XCTAssertEqual(atTheEdge.finish, 0)
    }

    func testTheRenderServerShowsWholePointsAndTheExactDestination() {
        let plan = LoomGlidePlan(at: 0, from: 800, velocity: 2000, maxY: 100000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        let track = plan.samples(from: 0)
        XCTAssertEqual(track.times.count, track.offsets.count)
        XCTAssertEqual(track.times.first, 0)
        XCTAssertEqual(track.times.last, plan.finish)
        XCTAssertEqual(track.offsets.last, plan.rest)
        XCTAssertTrue(track.offsets.allSatisfy { $0 == $0.rounded() }, "every keyframe is a whole point")
        XCTAssertTrue(zip(track.offsets.dropLast(), track.offsets.dropFirst().dropLast()).allSatisfy { $0 < $1 }, "a keyframe exists only where the shown point changes")
        XCTAssertLessThanOrEqual(track.times.count, Int(plan.finish * 120) + 2, "at most one keyframe per display frame")
        let lazy = plan.samples(from: 0.1, until: 0.35)
        XCTAssertEqual(lazy.times.first, 0.1)
        XCTAssertEqual(lazy.times.last, 0.35)
        XCTAssertEqual(lazy.offsets.last, plan.offset(at: 0.35))
    }

    private func shown(_ track: (times: [CFTimeInterval], offsets: [CGFloat]), at t: CFTimeInterval) -> CGFloat {
        LoomGlideTrack(times: track.times, offsets: track.offsets, position: 0).offset(at: t)
    }

    func testEveryDisplayFrameShowsThePositionAppKitComputesForIt() {
        for rate in [60.0, 120.0] {
            for v: CGFloat in [400, 3000, 12000, 40000, -3000] {
                let frames = LoomGlideFrames(phase: 5.0031, period: 1 / rate)
                let plan = LoomGlidePlan(at: 5, from: 100000, velocity: v, maxY: 400000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2, frames: frames)
                let track = plan.samples(from: 5)
                XCTAssertLessThanOrEqual(track.times.count, Int((plan.finish - 5) * rate) + 3, "rate=\(rate) v=\(v)")
                var k = 0.0
                while frames.frame(k) < plan.finish + 0.1 {
                    let t = frames.frame(k)
                    for jitter in [-0.45, 0, 0.45] {
                        XCTAssertEqual(shown(track, at: t + jitter / rate), plan.offset(at: t), "rate=\(rate) v=\(v) frame \(k) jitter \(jitter)")
                    }
                    k += 1
                }
            }
        }
    }

    func testABounceIsSampledAtTheDisplayFramesToo() {
        let frames = LoomGlideFrames(phase: 0, period: 1.0 / 60)
        let plan = LoomGlidePlan(at: 0, from: 1500, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2, frames: frames)
        XCTAssertNotNil(plan.bounceTime)
        let track = plan.samples(from: 0)
        for k in 0...Int(plan.finish * 60) + 6 {
            let t = Double(k) / 60
            XCTAssertEqual(shown(track, at: t), plan.offset(at: t), "frame \(k)")
        }
        XCTAssertEqual(shown(track, at: plan.finish + 1), 1600)
    }

    func testTheKeyframesHoldEachFramesPointUntilTheNextFrame() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        try flick(view, speed: 3000)
        let motion = view.layerScrollMotion
        let plan = try XCTUnwrap(motion.glide.plan)
        let track = try XCTUnwrap(layer.glideTrack)
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomLayerScrolling.glideKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.calculationMode, .discrete)
        XCTAssertEqual(animation.keyTimes?.count, (animation.values?.count ?? 0) + 1)
        XCTAssertEqual(animation.keyTimes?.last, 1)
        XCTAssertLessThanOrEqual(animation.values?.count ?? 0, Int((plan.finish - plan.anchorTime) * 120) + 2)
        var k = 0.0
        while plan.anchorTime + k / 120 < plan.finish + 0.05 {
            let t = plan.anchorTime + k / 120
            XCTAssertEqual(track.offset(at: layer.content.convertTime(t, from: nil)), plan.offset(at: t), "frame \(k)")
            k += 1
        }
    }

    func testAFlickGlidesOnTheRenderServerWithAppKitsMomentum() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        XCTAssertTrue(motion.glide.owned, "the release starts Loom's own deceleration")
        XCTAssertNotNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey), "the deceleration is one Core Animation animation")
        let plan = try XCTUnwrap(motion.glide.plan)
        let seed = try XCTUnwrap(motion.trackpad?.releaseVelocity)
        XCTAssertEqual(seed, 3000, accuracy: 1, "the release velocity is the filtered drag velocity, with no threshold or boost")
        let model = reference(from: plan.anchor, velocity: CGFloat(seed), maxY: scroll.maxScrollOffset)
        XCTAssertEqual(Double(plan.rest), model.destinationOrigin, accuracy: 1e-9)
        XCTAssertEqual(model.destinationOrigin - Double(plan.anchor), 1000 * pow(3000.0 / 4000, 4.0 / 3), accuracy: 1, "AppKit's quartic travel of a 3000 pt/s release")
        var offsets: [CGFloat] = [scroll.scrollOffset.y]
        for _ in 0..<400 {
            advance(view)
            offsets.append(scroll.scrollOffset.y)
            if !motion.glide.owned { break }
        }
        for _ in 0..<60 { advance(view) }
        XCTAssertFalse(motion.glide.owned)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        XCTAssertEqual(scroll.scrollOffset.y, plan.rest)
        let steps = zip(offsets, offsets.dropFirst()).map { $1 - $0 }
        XCTAssertFalse(steps.contains { $0 < 0 }, "no frame moves against the fling")
    }

    func testSystemMomentumDeltasNeverMoveTheContent() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let plan = try XCTUnwrap(motion.glide.plan)
        try send(view, 0, momentum: 1)
        for _ in 0..<20 {
            try send(view, -40, momentum: 2)
            advance(view)
            XCTAssertEqual(scroll.scrollOffset.y, plan.offset(at: clock), "the glide alone decides where the content is")
        }
        XCTAssertTrue(motion.glide.owned)
    }

    func testTheSystemMomentumEndFreezesTheGlideWhereItIsShown() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let plan = try XCTUnwrap(motion.glide.plan)
        try send(view, 0, momentum: 1)
        advance(view, frames: 20)
        XCTAssertTrue(motion.glide.owned)
        clock += 0.002
        let shown = plan.offset(at: clock)
        try send(view, 0, momentum: 3)
        XCTAssertFalse(motion.glide.owned, "a plain flick's system momentum ends before AppKit's glide does, and the glide stops with it")
        XCTAssertEqual(scroll.scrollOffset.y, shown, accuracy: 12)
        let stopped = scroll.scrollOffset.y
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, stopped)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
    }

    func testTheSystemMomentumEndOfAnAcceleratedScrollNeedsSeventyPointsPerSecond() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000, scrollCount: 3)
        XCTAssertTrue(motion.glide.owned)
        try send(view, 0, momentum: 1)
        advance(view, frames: 40)
        XCTAssertTrue(motion.glide.owned)
        try send(view, 0, momentum: 3)
        XCTAssertTrue(motion.glide.owned, "the averaged momentum velocity is below 70 pt/s, so an accelerated scroll's system end does not cut the glide")
    }

    func testTheSystemMomentumEndAveragesTheMomentumDeltasOfTheGlide() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000, scrollCount: 3)
        XCTAssertTrue(motion.glide.owned)
        try send(view, -20, momentum: 1)
        for _ in 0..<40 {
            advance(view)
            try send(view, -20, momentum: 2)
        }
        advance(view)
        XCTAssertTrue(motion.glide.owned)
        try send(view, 0, momentum: 3)
        XCTAssertFalse(motion.glide.owned, "the momentum deltas keep the averaged velocity at 2400 pt/s, above the 70 pt/s an accelerated scroll needs, although the finger left 0.35 s ago")
    }

    func testADragPastTheEdgeSwitchesToTheUnacceleratedDeltaOnceStretched() throws {
        let (view, _, scroll, layer) = try make()
        layer.contentsScale = 2
        let probe = try event(10, phase: 2, scrollCount: 50, at: clock)
        XCTAssertEqual(probe.scrollingDeltaY, 15, "a scroll count of 50 accelerates the 10 pt point delta by half")
        let geometry = ScrollRubberBandModel.Geometry(minimumOffset: 0, maximumOffset: Double(scroll.maxScrollOffset), clipHeight: Double(scroll.frame.height))
        try send(view, 0, phase: 128)
        clock += frame
        try send(view, 10, phase: 1, scrollCount: 50)
        view.layerScrollMotion.tick(frame)
        var reference = ScrollTrackpadGestureModel(origin: 0, geometry: geometry, initialDeltaX: 0, initialDeltaY: 10, timestamp: clock, pointsPerPixel: 0.5)
        reference.synchronize()
        XCTAssertEqual(Double(scroll.scrollOffset.y), reference.canonicalOrigin)
        var sawStretch = false
        for i in 0..<30 {
            clock += frame
            try send(view, 10, phase: 2, scrollCount: 50)
            view.layerScrollMotion.tick(frame)
            reference.receive(ScrollGestureVelocityModel.Event(acceleratedDeltaX: 0, acceleratedDeltaY: 15, unacceleratedDeltaX: 0, unacceleratedDeltaY: 10, timestamp: clock, phase: .changed, scrollCount: 50))
            reference.synchronize()
            sawStretch = sawStretch || reference.isStretched
            XCTAssertEqual(Double(scroll.scrollOffset.y), reference.canonicalOrigin, "event \(i)")
        }
        XCTAssertTrue(sawStretch)
        XCTAssertLessThan(scroll.scrollOffset.y, -10)
        var accelerated = ScrollTrackpadGestureModel(origin: 0, geometry: geometry, initialDeltaX: 0, initialDeltaY: 10, timestamp: 0, pointsPerPixel: 0.5)
        accelerated.synchronize()
        for i in 0..<30 {
            accelerated.receive(ScrollGestureVelocityModel.Event(acceleratedDeltaX: 0, acceleratedDeltaY: 15, unacceleratedDeltaX: 0, unacceleratedDeltaY: 15, timestamp: Double(i + 1) * frame, phase: .changed, scrollCount: 50))
            accelerated.synchronize()
        }
        XCTAssertNotEqual(accelerated.canonicalOrigin, reference.canonicalOrigin, "the accelerated delta would stretch further")
    }

    func testTheSystemMomentumEndLeavesAStretchedGlideAlone() throws {
        let (view, _, scroll, _) = try make()
        let maxY = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: maxY - 400, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let plan = try XCTUnwrap(motion.glide.plan)
        let bounce = try XCTUnwrap(plan.bounceTime)
        while clock < bounce + 0.05 { advance(view) }
        XCTAssertGreaterThan(scroll.scrollOffset.y, maxY)
        try send(view, 0, momentum: 3)
        XCTAssertTrue(motion.glide.owned, "a stretched view ignores the system momentum end")
    }

    func testATouchCatchesTheGlideWhereItIsShown() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3600)
        advance(view, frames: 30)
        XCTAssertTrue(motion.glide.owned)
        XCTAssertNotNil(layer.glideTrack)
        clock += 0.002
        let shown = try XCTUnwrap(motion.glide.plan).offset(at: clock)
        try send(view, 0, phase: 128)
        XCTAssertFalse(motion.glide.owned, "a finger on the trackpad stops the glide")
        XCTAssertEqual(scroll.scrollOffset.y, shown, accuracy: 12, "it stops where the content is")
        let stopped = scroll.scrollOffset.y
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, stopped, "and stays there")
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
    }

    func testATouchThatLiftsWithoutScrollingLeavesTheCaughtGlideStill() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3600)
        try send(view, -30, momentum: 1)
        for _ in 0..<20 {
            advance(view)
            try send(view, -30, momentum: 2)
        }
        XCTAssertTrue(motion.glide.owned)
        clock += 0.002
        try send(view, 0, phase: 128)
        XCTAssertFalse(motion.glide.owned)
        let caught = scroll.scrollOffset.y
        advance(view, frames: 3)
        try send(view, 0, phase: 8)
        XCTAssertFalse(motion.glide.owned, "AppKit drops the caught velocity and the momentum deltas on the touch, so lifting the fingers does not fling again")
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, caught)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
    }

    func testRestingBeforeTheLiftReleasesWithoutAGlide() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        try flick(view, speed: 3000, restBeforeLift: 0.25)
        let lifted = scroll.scrollOffset.y
        XCTAssertFalse(view.layerScrollMotion.glide.owned, "an ended event 0.2 s after the last delta releases at zero velocity")
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, lifted)
    }

    func testAShortRestBeforeTheLiftStillFlings() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        try flick(view, speed: 3000, restBeforeLift: 0.1)
        XCTAssertTrue(view.layerScrollMotion.glide.owned, "AppKit has no resting timeout shorter than 0.2 s")
    }

    func testAFlickIntoTheBottomBouncesOnTheElasticCurve() throws {
        let (view, _, scroll, _) = try make()
        let maxY = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: maxY - 400, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let plan = try XCTUnwrap(motion.glide.plan)
        let bounce = try XCTUnwrap(plan.bounceTime)
        var peak: CGFloat = 0
        var worst: CGFloat = 0
        for _ in 0..<400 {
            advance(view)
            peak = max(peak, scroll.scrollOffset.y - maxY)
            if motion.glide.owned, clock > bounce { worst = max(worst, abs(scroll.scrollOffset.y - plan.offset(at: clock))) }
        }
        XCTAssertGreaterThan(peak, 5, "the content stretches past the end")
        XCTAssertEqual(worst, 0, "the stretch follows the Cates curve")
        XCTAssertEqual(scroll.scrollOffset.y, maxY)
        XCTAssertFalse(motion.glide.owned)
    }

    func testAPullPastTheTopSpringsBackOnTheRenderServer() throws {
        let (view, _, scroll, layer) = try make()
        let motion = view.layerScrollMotion
        try send(view, 0, phase: 128)
        clock += frame
        try send(view, 5, phase: 1)
        advance(view)
        for _ in 0..<39 {
            try send(view, 5, phase: 2)
            advance(view)
        }
        clock += 0.3
        let pulled = scroll.scrollOffset.y
        XCTAssertEqual(pulled, -floor(400 * (1 - 1 / (1 + 0.075 * 200 / 400))), "AppKit's whole-point hyperbolic stretch of a 200 pt pull")
        try send(view, 0, phase: 4)
        XCTAssertTrue(motion.glide.owned, "the return is a render-server animation")
        XCTAssertNotNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        let plan = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(plan.anchor, pulled)
        XCTAssertEqual(plan.momentum.initialVelocity, 0)
        var worst: CGFloat = 0
        for _ in 0..<200 {
            advance(view)
            guard motion.glide.owned else { break }
            worst = max(worst, abs(scroll.scrollOffset.y - plan.offset(at: clock)))
        }
        for _ in 0..<60 { advance(view) }
        XCTAssertEqual(worst, 0)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testFlicksInARowTravelTheSameDistance() throws {
        let (view, _, scroll, _) = try make(rows: 3000)
        view.scroll(scroll, toOffset: 1000, animated: false)
        let motion = view.layerScrollMotion
        var distances: [CGFloat] = []
        for _ in 0..<4 {
            try flick(view, speed: 3000, events: 12)
            let plan = try XCTUnwrap(motion.glide.plan)
            distances.append(plan.rest - plan.anchor)
            advance(view, frames: 20)
        }
        for d in distances.dropFirst() { XCTAssertEqual(d, distances[0], accuracy: 1, "AppKit has no streak multiplier") }
    }

    func testAProgrammaticScrollOrAWheelStopsTheGlide() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        advance(view, frames: 10)
        view.scroll(scroll, toOffset: 500, animated: false)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        XCTAssertEqual(scroll.scrollOffset.y, 500)

        try flick(view, speed: 3000)
        advance(view, frames: 10)
        XCTAssertTrue(motion.glide.owned)
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)), at: CGPoint(x: 100, y: 100))
        XCTAssertFalse(motion.glide.owned, "a mouse wheel notch takes over")
    }

    func testAGlideFrozenByTheHostEndsTheLiveScroll() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        var live: [Bool] = []
        view.addLiveScrollObserver { _, started in live.append(started) }
        try flick(view, speed: 3000)
        advance(view, frames: 10)
        XCTAssertTrue(motion.glide.owned)
        XCTAssertEqual(live, [true])
        view.scrollByUser(scroll, by: 0)
        XCTAssertNil(layer.glideTrack, "the host froze the content where it was shown")
        advance(view, frames: 2)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertFalse(LoomView.glideActive)
        XCTAssertEqual(live, [true, false], "the gesture is over, so the live scroll ends; a history that stays in its tracking state places every later message without motion")
    }

    func testAProgrammaticScrollDuringTheBounceEndsTheGlideAtTheTarget() throws {
        let (view, _, scroll, layer) = try make()
        let maxY = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: maxY - 400, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let bounce = try XCTUnwrap(motion.glide.plan?.bounceTime)
        while clock < bounce + 0.05 { advance(view) }
        XCTAssertGreaterThan(scroll.scrollOffset.y, maxY)
        view.scroll(scroll, toOffset: 500, animated: false)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, 500)
    }

    func testContentShiftedUnderTheGlideCarriesItsDestination() throws {
        let (view, _, scroll, layer) = try make(rows: 600)
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        advance(view, frames: 10)
        let before = try XCTUnwrap(motion.glide.plan).rest
        scroll.scrollOffset.y += 400
        motion.rebaseGlide(scroll, layer)
        let after = try XCTUnwrap(motion.glide.plan).rest
        XCTAssertEqual(after - before, 400, accuracy: 0.5)
        for _ in 0..<400 { advance(view) }
        XCTAssertEqual(scroll.scrollOffset.y, after, accuracy: 0.5)
    }

    func testAnInelasticEdgeStopsTheDragAndTheFling() throws {
        let (view, _, scroll, _) = try make(modifier: ".elastic(\"none\")")
        let motion = view.layerScrollMotion
        try send(view, 0, phase: 128)
        clock += frame
        try send(view, 20, phase: 1)
        for _ in 0..<10 {
            clock += frame
            try send(view, 20, phase: 2)
            view.layerScrollMotion.tick(frame)
        }
        XCTAssertEqual(scroll.scrollOffset.y, 0, "a stiff top edge does not stretch")
        clock += frame
        try send(view, 0, phase: 4)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }
}
