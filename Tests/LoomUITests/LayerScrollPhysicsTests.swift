import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private struct SteppedDeceleration {
    var offset: CGFloat
    var velocity: CGFloat
    let lo: CGFloat
    let hi: CGFloat
    let vScale: CGFloat
    let rate: CGFloat = 0.998

    mutating func step(_ dtMs: CGFloat) -> Bool {
        if offset >= lo, offset <= hi {
            guard velocity != 0 else { return settleIfNeeded() }
            let decay = pow(rate, dtMs)
            let proposed = offset + velocity * rate * (1 - decay) / (1 - rate) * vScale
            if proposed >= lo, proposed <= hi {
                offset = proposed
                velocity *= decay
                return settleIfNeeded()
            }
            let edge = proposed > hi ? hi : lo
            let timeToBound = dtMs * (edge - offset) / (proposed - offset)
            let decayEdge = pow(rate, timeToBound)
            offset += velocity * rate * (1 - decayEdge) / (1 - rate) * vScale
            velocity *= decayEdge
            spring(dtMs - timeToBound, toward: edge)
            return settleIfNeeded()
        }
        spring(dtMs, toward: offset < lo ? lo : hi)
        return settleIfNeeded()
    }

    private mutating func spring(_ dtMs: CGFloat, toward edge: CGFloat) {
        guard dtMs > 0 else { return }
        let k = exp(log(CGFloat(0.99)) * dtMs)
        let decay = pow(rate, dtMs)
        offset = edge + k * (offset - edge)
        offset += velocity * rate * k * (1 - decay) / (1 - rate)
        velocity *= decay * k
    }

    private mutating func settleIfNeeded() -> Bool {
        let slow = abs(velocity) < 0.01
        let inside = offset >= lo && offset <= hi
        let near = abs(offset - lo) <= 0.5 || abs(offset - hi) <= 0.5
        guard slow, inside || near else { return false }
        offset = min(max(offset, lo), hi)
        return true
    }
}

final class LayerScrollPhysicsTests: XCTestCase {
    private var ignoredOcclusion = false
    private var constantsWere: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
    private let frame = 1.0 / 120
    private var clock = 1000.0

    override func setUp() {
        super.setUp()
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
        constantsWere = (LoomScrollPhysics.decelerationRate, LoomScrollPhysics.velocityFloor, LoomScrollPhysics.rubberBandCoefficient)
        LoomScrollPhysics.decelerationRate = 0.998
        LoomScrollPhysics.velocityFloor = 0.01
        LoomScrollPhysics.rubberBandCoefficient = 0.55
        clock = 1000
    }

    override func tearDown() {
        LoomView.framesIgnoreOcclusion = ignoredOcclusion
        LoomScrollPhysics.decelerationRate = constantsWere.0
        LoomScrollPhysics.velocityFloor = constantsWere.1
        LoomScrollPhysics.rubberBandCoefficient = constantsWere.2
        super.tearDown()
    }

    private func make(rows: Int = 300, height: CGFloat = 400) throws -> (LoomView, NSWindow, Element, ScrollLayer) {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                for i in range(\(rows)) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }
        }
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

    private func event(_ dy: CGFloat, phase: Int64, momentum: Int64 = 0, at time: Double) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy.rounded()), wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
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

    private func send(_ view: LoomView, _ dy: CGFloat, phase: Int64 = 0, momentum: Int64 = 0) throws {
        view.scrollWheel(with: try event(dy, phase: phase, momentum: momentum, at: clock), at: CGPoint(x: 100, y: 100))
    }

    private func advance(_ view: LoomView, frames: Int = 1) {
        for _ in 0..<frames {
            clock += frame
            view.layerScrollMotion.tick(frame)
        }
    }

    private func flick(_ view: LoomView, speed: CGFloat, events: Int = 10, restBeforeLift: Double = 0) throws {
        try send(view, 0, phase: 128)
        clock += frame
        let step = -speed * CGFloat(frame)
        try send(view, step, phase: 1)
        view.layerScrollMotion.tick(frame)
        for _ in 1..<events {
            clock += frame
            try send(view, step, phase: 2)
            view.layerScrollMotion.tick(frame)
        }
        clock += frame + restBeforeLift
        try send(view, 0, phase: 4)
    }

    func testTheRubberBandIsUIKitsFormulaWithItsCoefficient() {
        let d: CGFloat = 900
        for x: CGFloat in [1, 10, 100, 500, 4000] {
            let uikit = d * (1 - 1 / (1 + LoomScrollPhysics.rubberBandCoefficient * x / d))
            XCTAssertEqual(LoomLayerScrolling.rubber(x, dimension: d), uikit, accuracy: 1e-9)
            XCTAssertEqual(LoomLayerScrolling.rubber(-x, dimension: d), -uikit, accuracy: 1e-9)
            XCTAssertEqual(LoomLayerScrolling.unrubber(uikit, dimension: d), x, accuracy: 1e-6)
        }
    }

    func testTheShippedDecayEndsASmallFlickWithinASecond() {
        LoomScrollPhysics.decelerationRate = constantsWere.0
        LoomScrollPhysics.velocityFloor = constantsWere.1
        let plan = LoomGlidePlan(at: 0, from: 1000, velocity: 0.5, vScale: 1, maxY: 100000, bounceTop: true, bounceBottom: true, scale: 2)
        let r = constantsWere.0
        XCTAssertLessThan(plan.finish, 1.0, "a 500 pt/s flick stops within a second")
        XCTAssertEqual(plan.rest - 1000, 0.5 * r / (1 - r) * (1 - constantsWere.1 / 0.5), accuracy: 1)
    }

    func testTheClosedFormFollowsUIKitsSteppedIntegrator() {
        let cases: [(x0: CGFloat, v: CGFloat, vScale: CGFloat, maxY: CGFloat)] = [
            (1000, 3.0, 1, 20000), (1000, -3.0, 1, 20000), (9500, 4.0, 1, 10000), (2000, 2.0, 2.5, 100000),
            (-80, 0, 1, 5000), (5080, 1.5, 1, 5000), (300, -0.4, 1, 5000), (0, -2.0, 1, 5000),
        ]
        for c in cases {
            let plan = LoomGlidePlan(at: 0, from: c.x0, velocity: c.v, vScale: c.vScale, maxY: c.maxY, bounceTop: true, bounceBottom: true, scale: 2)
            var stepped = SteppedDeceleration(offset: c.x0, velocity: c.v, lo: 0, hi: c.maxY, vScale: c.vScale)
            var worst: CGFloat = 0
            var k = 0
            var settled = false
            while !settled, k < 2000 {
                k += 1
                settled = stepped.step(1000.0 / 120)
                let t = Double(k) / 120
                worst = max(worst, abs(plan.offset(at: t) - stepped.offset))
            }
            let label = "x0=\(c.x0) v=\(c.v) vScale=\(c.vScale)"
            XCTAssertTrue(settled, label)
            XCTAssertLessThan(worst, 1.0, label)
            XCTAssertEqual(plan.rest, stepped.offset, accuracy: 0.75, label)
            XCTAssertEqual(plan.finish, Double(k) / 120, accuracy: 3.0 / 120, label)
        }
    }

    func testTheReleaseFollowsUIKitsThresholdsAndLowPass() {
        var release = LoomScrollRelease()
        release.beginTouchTracking(at: 0)
        release.beginGesture()
        release.note(recognizerVelocity: CGPoint(x: 0, y: -200), translation: CGPoint(x: 0, y: -2))
        release.note(recognizerVelocity: CGPoint(x: 0, y: -240), translation: CGPoint(x: 0, y: -6))
        XCTAssertEqual(release.release(recognizerVelocity: CGPoint(x: 0, y: -240), at: 1), .stop, "below 0.25 pt/ms there is no deceleration")

        release.beginTouchTracking(at: 2)
        release.beginGesture()
        release.note(recognizerVelocity: CGPoint(x: 0, y: -1000), translation: CGPoint(x: 0, y: -10))
        release.note(recognizerVelocity: CGPoint(x: 0, y: -2000), translation: CGPoint(x: 0, y: -40))
        guard case let .decelerate(v, vScale) = release.release(recognizerVelocity: CGPoint(x: 0, y: -2000), at: 2.1) else { return XCTFail("decelerates") }
        XCTAssertEqual(v.y, 0.75 * 1.0 + 0.25 * 2.0, accuracy: 1e-9, "0.75 previous + 0.25 latest")
        XCTAssertEqual(vScale, 1)

        release.beginTouchTracking(at: 3)
        release.beginGesture()
        release.note(recognizerVelocity: CGPoint(x: 0, y: -1500), translation: CGPoint(x: 0, y: -20))
        guard case let .decelerate(raw, _) = release.release(recognizerVelocity: CGPoint(x: 0, y: -1500), at: 3.05) else { return XCTFail("decelerates") }
        XCTAssertEqual(raw.y, 1.5, accuracy: 1e-9, "with no previous sample the raw velocity is released")
    }

    func testFourFastFlicksInARowGrowTheMultiplier() {
        var release = LoomScrollRelease()
        var scales: [CGFloat] = []
        for i in 0..<4 {
            let t = Double(i) * 0.3
            release.beginTouchTracking(at: t)
            release.beginGesture()
            release.note(recognizerVelocity: CGPoint(x: 0, y: -3000), translation: CGPoint(x: 0, y: -150))
            release.note(recognizerVelocity: CGPoint(x: 0, y: -3000), translation: CGPoint(x: 0, y: -300))
            guard case let .decelerate(_, vScale) = release.release(recognizerVelocity: CGPoint(x: 0, y: -3000), at: t + 0.05) else { return XCTFail("decelerates") }
            scales.append(vScale)
        }
        XCTAssertEqual(scales[0], 1)
        XCTAssertEqual(scales[2], 1)
        XCTAssertEqual(scales[3], 1.9, accuracy: 1e-6, "the fourth flick adds min(300 / 240, 0.9)")
        release.beginTouchTracking(at: 0.9 + 1.2)
        release.beginGesture()
        release.note(recognizerVelocity: CGPoint(x: 0, y: -3000), translation: CGPoint(x: 0, y: -300))
        guard case let .decelerate(_, late) = release.release(recognizerVelocity: CGPoint(x: 0, y: -3000), at: 2.2) else { return XCTFail("decelerates") }
        XCTAssertEqual(late, 1, "a touch more than a second after the last release starts a new streak")
    }

    func testTheVelocityTrackerReproducesTheRecognizerBlend() throws {
        for fixture in ScrollPhysicsFixtures.all {
            for gesture in fixture.gestures {
                let drag = gesture.drag
                guard drag.count >= 12 else { continue }
                var tracker = LoomScrollVelocityTracker()
                tracker.begin(at: nil)
                var previous: Double = 0
                var events = 0
                for i in stride(from: 0, to: drag.count, by: 3) {
                    let t = drag[i], translation = drag[i + 1], recorded = drag[i + 2]
                    guard translation != previous else { continue }
                    tracker.move(by: CGPoint(x: 0, y: translation - previous), at: t)
                    previous = translation
                    events += 1
                    let gap = i >= 3 ? t - drag[i - 3] : 0
                    guard events >= 4, gap < 0.02, abs(recorded) > 50 else { continue }
                    XCTAssertEqual(Double(tracker.velocity.y), recorded, accuracy: abs(recorded) * 0.05 + 25, "\(fixture.name) t=\(t)")
                }
            }
        }
    }

    func testReplaysUIKitsTrackpadRecordings() {
        var report: [String] = []
        for fixture in ScrollPhysicsFixtures.all {
            let maxY = CGFloat(fixture.content - fixture.viewport)
            var dragStart = CGFloat(fixture.start)
            var release = LoomScrollRelease()
            for (index, gesture) in fixture.gestures.enumerated() {
                let drag = gesture.drag
                guard !gesture.decel.isEmpty, drag.count >= 3 else { continue }
                release.beginTouchTracking(at: drag[0] - 0.01)
                release.beginGesture()
                var lastVelocity: CGFloat = 0
                var lastTranslation: CGFloat = 0
                for i in stride(from: 0, to: drag.count, by: 3) {
                    lastTranslation = CGFloat(drag[i + 1])
                    lastVelocity = CGFloat(drag[i + 2])
                    release.note(recognizerVelocity: CGPoint(x: 0, y: lastVelocity), translation: CGPoint(x: 0, y: lastTranslation))
                }
                let lastDrag = drag[drag.count - 3]
                let proposed = dragStart - lastTranslation
                let overscroll = proposed < 0 ? proposed : proposed > maxY ? proposed - maxY : 0
                let banded = LoomScrollPhysics.rubberBand(overscroll, dimension: CGFloat(fixture.viewport), coefficient: 0.715)
                let x0 = proposed < 0 ? banded : proposed > maxY ? maxY + banded : proposed
                var velocity: CGFloat = 0
                var vScale: CGFloat = 1
                if case let .decelerate(v, scale) = release.release(recognizerVelocity: CGPoint(x: 0, y: lastVelocity), at: gesture.release) {
                    velocity = v.y
                    vScale = scale
                }
                let decel = gesture.decel
                var worst = CGFloat.infinity
                var plan = LoomGlidePlan(at: lastDrag, from: x0, velocity: velocity, vScale: vScale, maxY: maxY, bounceTop: true, bounceBottom: true, scale: 2)
                for anchor in [max(lastDrag, gesture.release - 1.0 / 60), gesture.release] {
                    let candidate = LoomGlidePlan(at: anchor, from: x0, velocity: velocity, vScale: vScale, maxY: maxY, bounceTop: true, bounceBottom: true, scale: 2)
                    var error: CGFloat = 0
                    for i in stride(from: 0, to: decel.count, by: 2) {
                        error = max(error, abs(candidate.offset(at: decel[i]) - CGFloat(decel[i + 1])))
                    }
                    if error < worst {
                        worst = error
                        plan = candidate
                    }
                }
                let recordedRest = CGFloat(decel[decel.count - 1])
                let settledInRecording = index == fixture.gestures.count - 1
                report.append("\(fixture.name)#\(index) v=\(String(format: "%.3f", Double(velocity))) worst=\(String(format: "%.2f", Double(worst))) rest=\(String(format: "%.1f", Double(plan.rest))) recorded=\(recordedRest)")
                XCTAssertLessThan(worst, max(6, abs(plan.rest - x0) * 0.01), "\(fixture.name)#\(index)")
                if settledInRecording { XCTAssertEqual(plan.rest, recordedRest, accuracy: 3, "\(fixture.name)#\(index)") }
                dragStart = CGFloat(decel[decel.count - 1]).rounded()
            }
        }
        print("physics replay: " + report.joined(separator: " | "))
    }

    func testAFlickGlidesOnTheRenderServerAndIgnoresTheSystemMomentum() throws {
        let (view, _, scroll, layer) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let released = scroll.scrollOffset.y
        XCTAssertTrue(motion.glide.owned, "the release starts Loom's own deceleration")
        XCTAssertNotNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey), "the deceleration is one Core Animation animation")
        let plan = try XCTUnwrap(motion.glide.plan)
        let distance = plan.rest - plan.anchor
        XCTAssertEqual(distance, 3.0 * 0.998 / 0.002 * (1 - 0.01 / 3.0), accuracy: 30, "UIKit's projection of a 3 pt/ms release")
        var offsets: [CGFloat] = [released]
        try send(view, 0, momentum: 1)
        for i in 0..<400 {
            if i < 120 { try send(view, -40, momentum: 2) } else if i == 120 { try send(view, 0, momentum: 3) }
            advance(view)
            offsets.append(scroll.scrollOffset.y)
            if !motion.glide.owned { break }
        }
        for _ in 0..<60 { advance(view) }
        XCTAssertFalse(motion.glide.owned)
        XCTAssertNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        XCTAssertEqual(scroll.scrollOffset.y, plan.rest, accuracy: 0.5, "the content rests where UIKit's deceleration stops, whatever the momentum events said")
        let steps = zip(offsets, offsets.dropFirst()).map { $1 - $0 }
        XCTAssertFalse(steps.contains { $0 < -0.01 }, "no frame moves against the fling")
        let jerk = zip(steps, steps.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        XCTAssertLessThan(jerk, (steps.first ?? 0) * 0.05 + 0.6, "the speed changes smoothly from frame to frame")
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

    func testRestingBeforeTheLiftReleasesWithoutAGlide() throws {
        let (view, _, scroll, _) = try make()
        view.scroll(scroll, toOffset: 2000, animated: false)
        try flick(view, speed: 3000, restBeforeLift: 0.15)
        let lifted = scroll.scrollOffset.y
        XCTAssertFalse(view.layerScrollMotion.glide.owned)
        advance(view, frames: 60)
        XCTAssertEqual(scroll.scrollOffset.y, lifted)
    }

    func testAFlickIntoTheBottomBouncesOnUIKitsSpring() throws {
        let (view, _, scroll, _) = try make()
        let maxY = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: maxY - 400, animated: false)
        let motion = view.layerScrollMotion
        try flick(view, speed: 3000)
        let plan = try XCTUnwrap(motion.glide.plan)
        let impact = try XCTUnwrap(plan.impact)
        let spring = try XCTUnwrap(impact.spring)
        XCTAssertEqual(impact.edge, maxY)
        var peak: CGFloat = 0
        var worst: CGFloat = 0
        for _ in 0..<400 {
            advance(view)
            let over = scroll.scrollOffset.y - maxY
            peak = max(peak, over)
            if clock > impact.time, motion.glide.owned {
                let expected = LoomScrollPhysics.spring(from: 0, velocity: spring.velocity, ms: CGFloat(clock - impact.time) * 1000).offset
                worst = max(worst, abs(over - expected))
            }
        }
        XCTAssertGreaterThan(peak, 5, "the content stretches past the end")
        XCTAssertLessThan(worst, 1, "the stretch follows UIKit's bounce")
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
        clock += 0.1
        let pulled = scroll.scrollOffset.y
        XCTAssertEqual(pulled, -LoomScrollPhysics.rubberBand(200, dimension: 400), accuracy: 1)
        try send(view, 0, phase: 4)
        XCTAssertTrue(motion.glide.owned, "the return is a render-server animation")
        XCTAssertNotNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        let start = clock
        var worst: CGFloat = 0
        for _ in 0..<200 {
            advance(view)
            guard motion.glide.owned else { break }
            let expected = pulled * pow(0.99, CGFloat(clock - start) * 1000)
            worst = max(worst, abs(scroll.scrollOffset.y - expected))
        }
        for _ in 0..<60 { advance(view) }
        XCTAssertLessThan(worst, 1, "UIKit's 0.99 per ms return")
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testFlicksBeforeTheGlideEndsTravelFarther() throws {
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
        XCTAssertGreaterThan(distances[3], distances[0] * 1.5, "the fourth flick in a row is accelerated")
        advance(view, frames: 600)
        try flick(view, speed: 3000, events: 12)
        let plan = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(plan.rest - plan.anchor, distances[0], accuracy: 5, "a flick after the glide ended starts over")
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
}
