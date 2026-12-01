import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ProgressTests: XCTestCase {
    func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        return view
    }

    func testRadialProgressSchedulesTransitionsOnCoreAnimation() throws {
        let v = try view("""
        state s = "remote"
        state p = 0
        ZStack { RadialProgress(s, progress: p).frame(width: 40, height: 40).background("#00000099").id("r") }
        """)
        let e = try XCTUnwrap(v.element(id: "r"))
        let l = try XCTUnwrap(e.renderObject as? RadialProgressLayer)
        XCTAssertEqual(l.model.state.glyph, .remote)
        XCTAssertNil(l.arc.animation(forKey: "rotation"))
        XCTAssertNotNil(l.body.contents)
        v.runtime.set("s", .string("fetching"))
        v.runtime.set("p", .double(0.3))
        v.updateNow()
        XCTAssertEqual(l.model.state.glyph, .fetching)
        let flow = try XCTUnwrap(l.model.flowTrack)
        XCTAssertEqual(l.horizon, flow.end + 0.3, accuracy: 0.0001)
        XCTAssertEqual(v.frameClock?.subscriberCount, 1)
        let start = l.body.part
        XCTAssertNotNil(l.body.contents)
        l.draw(at: flow.start + flow.duration / 2)
        XCTAssertNotEqual(l.body.part, start)
        XCTAssertTrue(l.body.drawn)
        l.draw(at: flow.start + flow.duration / 2 + 1.0 / 120)
        XCTAssertTrue(l.body.needsDisplay())
        XCTAssertTrue((l.animationKeys() ?? []).isEmpty)
        XCTAssertTrue((l.body.animationKeys() ?? []).isEmpty)
        let rotation = try XCTUnwrap(l.arc.animation(forKey: "rotation") as? CABasicAnimation)
        XCTAssertEqual(rotation.duration, 2, accuracy: 0.001)
        XCTAssertEqual(rotation.beginTime, flow.end, accuracy: 0.0001)
        XCTAssertEqual(rotation.repeatCount, .infinity)
        v.runtime.set("s", .string("success"))
        v.updateNow()
        XCTAssertNotNil(l.model.swapTrack)
        XCTAssertEqual(v.frameClock?.subscriberCount, 1)
        XCTAssertNil(l.arc.animation(forKey: "rotation"))
        l.tick(at: l.horizon)
        XCTAssertEqual(v.frameClock?.subscriberCount, 0)
        XCTAssertEqual(l.model.ringAlpha, 0)
    }

    func testRadialProgressRemovesItsFinishedRotationAtTheLastTick() throws {
        let v = try view("""
        state s = "fetching"
        state p = 0.5
        ZStack { RadialProgress(s, progress: p).frame(width: 40, height: 40).background("#00000099").id("r") }
        """)
        let l = try XCTUnwrap(v.element(id: "r")?.renderObject as? RadialProgressLayer)
        XCTAssertEqual((l.arc.animation(forKey: "rotation") as? CABasicAnimation)?.repeatCount, .infinity)
        v.runtime.set("s", .string("play"))
        v.updateNow()
        let fading = try XCTUnwrap(l.arc.animation(forKey: "rotation") as? CABasicAnimation)
        XCTAssertTrue(fading.repeatDuration.isFinite)
        l.tick(at: l.horizon)
        XCTAssertNil(l.arc.animation(forKey: "rotation"))
        XCTAssertNil(l.appliedRotation)
        XCTAssertEqual(v.frameClock?.subscriberCount ?? 0, 0)
        v.runtime.set("s", .string("fetching"))
        v.updateNow()
        XCTAssertNotNil(l.arc.animation(forKey: "rotation"))
    }

    func testRadialProgressRingFadesThroughOpacityWithoutRedrawing() throws {
        let v = try view("""
        state s = "fetching"
        state p = 0.5
        ZStack { RadialProgress(s, progress: p).frame(width: 40, height: 40).background("#00000099").id("r") }
        """)
        let l = try XCTUnwrap(v.element(id: "r")?.renderObject as? RadialProgressLayer)
        v.runtime.set("s", .string("play"))
        v.updateNow()
        let ring = try XCTUnwrap(l.model.ringTrack)
        let progress = try XCTUnwrap(l.model.progressTrack)
        let fadeStart = max(ring.start + ring.delay, progress.start + progress.delay + progress.duration)
        let fadeEnd = ring.start + ring.delay + ring.duration
        l.draw(at: fadeStart + (fadeEnd - fadeStart) * 0.25)
        let part = l.arc.part
        XCTAssertEqual(part, .ring(RadialRingKey(alpha: 1, progress: 1)))
        let early = l.arc.opacity
        XCTAssertGreaterThan(early, 0)
        XCTAssertLessThan(early, 1)
        l.arc.displayIfNeeded()
        l.draw(at: fadeStart + (fadeEnd - fadeStart) * 0.75)
        XCTAssertEqual(l.arc.part, part)
        XCTAssertFalse(l.arc.needsDisplay())
        XCTAssertLessThan(l.arc.opacity, early)
        l.tick(at: l.horizon)
        XCTAssertEqual(l.arc.opacity, 1)
        XCTAssertNil(l.arc.contents)
    }

    func testRadialProgressFirstStateIsNotAnimatedAndRestingImagesAreShared() throws {
        let v = try view("""
        ZStack { RadialProgress("play").frame(width: 40, height: 40).background("#00000099").id("r"); RadialProgress("play").frame(width: 40, height: 40).background("#00000099").id("q") }
        """)
        let l = try XCTUnwrap(v.element(id: "r")?.renderObject as? RadialProgressLayer)
        let q = try XCTUnwrap(v.element(id: "q")?.renderObject as? RadialProgressLayer)
        XCTAssertNotNil(l.body.contents)
        XCTAssertTrue((l.body.contents as AnyObject) === (q.body.contents as AnyObject))
        XCTAssertNil(l.arc.contents)
        for layer in [l, l.body, l.arc, l.cut] { XCTAssertTrue((layer.animationKeys() ?? []).isEmpty) }
        XCTAssertEqual(v.frameClock?.subscriberCount ?? 0, 0)
    }

    func testRadialProgressAnimatedFalseAndForce() throws {
        let v = try view("""
        state s = "remote"
        state p = 0
        state a = false
        state f = false
        ZStack { RadialProgress(s, progress: p, animated: a, force: f, twist: false).frame(width: 40, height: 40).id("r") }
        """)
        let l = try XCTUnwrap(v.element(id: "r")?.renderObject as? RadialProgressLayer)
        v.runtime.set("s", .string("fetching"))
        v.runtime.set("p", .double(0.4))
        v.updateNow()
        XCTAssertNil(l.model.flowTrack)
        XCTAssertNil(l.model.swapTrack)
        XCTAssertNil(l.model.ringTrack)
        XCTAssertEqual(l.model.ringAlpha, 1)
        XCTAssertNotNil(l.model.progressTrack)
        XCTAssertEqual(l.horizon, l.model.progressTrack!.end, accuracy: 0.0001)
        XCTAssertEqual(l.model.displayedProgress, 0, accuracy: 0.0001)
        v.runtime.set("a", .bool(true))
        v.runtime.set("f", .bool(true))
        v.runtime.set("p", .double(0.7))
        v.updateNow()
        XCTAssertNil(l.model.progressTrack)
        XCTAssertEqual(l.model.displayedProgress, 0.7, accuracy: 0.0001)
    }

    func testRadialProgressCutoutMasksTheDisc() throws {
        let v = try view("""
        state s = "fetching"
        ZStack { RadialProgress(s, progress: 0.4, cutout: true, badge: [24, 19, 22, 22]).frame(width: 40, height: 40).background("#ffffff").color("#2481cc").id("r") }
        """)
        let l = try XCTUnwrap(v.element(id: "r")?.renderObject as? RadialProgressLayer)
        XCTAssertTrue(l.body.mask === l.cut)
        XCTAssertNotNil(l.cut.contents)
        XCTAssertNil(l.arc.contents)
        XCTAssertNotNil(l.cut.animation(forKey: "rotation"))
        XCTAssertEqual(l.paint?.badge, CGRect(x: 24, y: 19, width: 22, height: 22))
        let ring = l.cut.part
        v.runtime.set("s", .string("play"))
        v.updateNow()
        XCTAssertTrue(l.body.mask === l.cut)
        l.draw(at: l.horizon)
        XCTAssertNotEqual(l.cut.part, ring)
        XCTAssertNil(l.body.mask)
    }

    func testInfiniteProgressIndefiniteAndDeterminate() throws {
        let v = try view("""
        state p = nil
        ZStack { InfiniteProgress(p, lineWidth: 2).frame(width: 30, height: 30).id("i") }
        """)
        let l = try XCTUnwrap(v.element(id: "i")?.renderObject as? InfiniteProgressLayer)
        XCTAssertNotNil(l.shape.animation(forKey: "progressIndefinite"))
        XCTAssertNotNil(l.shape.animation(forKey: "progressRotation"))
        v.runtime.set("p", .double(0.5))
        v.updateNow()
        XCTAssertNil(l.shape.animation(forKey: "progressIndefinite"))
        let a = try XCTUnwrap(l.shape.animation(forKey: "progressDeterminate") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.2 + 0.45, accuracy: 0.001)
        XCTAssertEqual(l.shape.strokeEnd, 0.5)
    }

    func testProgressLayersAreReleased() throws {
        weak var weakView: LoomView?
        weak var weakLayer: RadialProgressLayer?
        try autoreleasepool {
            let v = try view("""
            state s = "fetching"
            ZStack { RadialProgress(s, progress: 0.4).frame(width: 40, height: 40).id("r"); InfiniteProgress().frame(width: 20, height: 20) }
            """)
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            weakLayer = v.element(id: "r")?.renderObject as? RadialProgressLayer
            v.runtime.set("s", .string("remote"))
            v.updateNow()
            weakView = v
            window.contentView = nil
            window.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView)
        _ = weakLayer
    }
}
