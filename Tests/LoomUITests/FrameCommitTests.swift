import AppKit
import XCTest
@testable import LoomUI

final class FrameCommitTests: XCTestCase {
    private func waitForDrain() {
        let deadline = Date().addingTimeInterval(5)
        while LoomFrameCommit.hasPending && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        RunLoop.current.run(mode: .default, before: Date())
    }

    func testDeliveriesApplyAtOnceWithoutFrames() {
        let layer = CALayer()
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertEqual(layer.opacity, 0.5)
    }

    func testDeliveriesWaitForTheNextFrameWhileBatching() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertEqual(layer.opacity, 1)
        var order: [String] = []
        LoomFrameCommit.frame {
            order.append(layer.opacity == 0.5 ? "delivered" : "pending")
        }
        XCTAssertEqual(order, ["delivered"])
        LoomFrameCommit.endFrames()
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testDeferredWorkRunsBeforeTheStepInOneFrame() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        XCTAssertTrue(LoomFrameCommit.deferWork { order.append("prefetch") })
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame { order.append("step") }
        XCTAssertEqual(order, ["prefetch", "delivery", "step"])
        LoomFrameCommit.endFrames()
    }

    func testTickDrainsOnlyWhenNoStepRanSinceTheLastTick() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame {}
        LoomFrameCommit.deliver { layer.opacity = 0.25 }
        LoomFrameCommit.tick(active: false) {}
        XCTAssertEqual(layer.opacity, 1)
        LoomFrameCommit.tick(active: false) {}
        XCTAssertEqual(layer.opacity, 0.25)
        LoomFrameCommit.endFrames()
    }

    func testActiveTickDrainsBeforeItsStep() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame {}
        LoomFrameCommit.deliver { layer.opacity = 0.25 }
        var seen: Float = 0
        LoomFrameCommit.tick(active: true) { seen = layer.opacity }
        XCTAssertEqual(seen, 0.25)
        LoomFrameCommit.endFrames()
    }

    func testNestedFramesDrainOnce() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame(bracket: true) {
            order.append("outer")
            LoomFrameCommit.deliver { order.append("late") }
            LoomFrameCommit.frame { order.append("inner") }
        }
        XCTAssertEqual(order, ["delivery", "outer", "inner"])
        LoomFrameCommit.frame {}
        XCTAssertEqual(order, ["delivery", "outer", "inner", "late"])
        LoomFrameCommit.endFrames()
    }

    func testPendingWorkDrainsAfterFramesEnd() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { layer.opacity = 0.75 }
        LoomFrameCommit.endFrames()
        XCTAssertEqual(layer.opacity, 1)
        waitForDrain()
        XCTAssertEqual(layer.opacity, 0.75)
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testDeferWorkIsRefusedWithoutFrames() {
        XCTAssertFalse(LoomFrameCommit.deferWork {})
    }

    func testHostWorkRunsAtOnceWithoutFrames() {
        var ran = false
        LoomView.performOnScrollFrame { ran = true }
        XCTAssertTrue(ran)
    }

    func testHostWorkWaitsForTheNextFrameAndRunsBeforeTheStep() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomView.performOnScrollFrame { order.append("host") }
        XCTAssertEqual(order, [])
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame { order.append("step") }
        XCTAssertEqual(order, ["host", "delivery", "step"])
        LoomFrameCommit.endFrames()
    }

    func testHostWorkInsideAFrameRunsAtOnce() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame(bracket: true) {
            LoomView.performOnScrollFrame { order.append("host") }
            order.append("step")
        }
        XCTAssertEqual(order, ["host", "step"])
        LoomFrameCommit.endFrames()
    }

    func testHostWorkKeepsItsOrderAfterFramesEnd() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomView.performOnScrollFrame { order.append("first") }
        LoomFrameCommit.endFrames()
        LoomView.performOnScrollFrame { order.append("second") }
        XCTAssertEqual(order, [])
        waitForDrain()
        XCTAssertEqual(order, ["first", "second"])
        LoomView.performOnScrollFrame { order.append("third") }
        XCTAssertEqual(order, ["first", "second", "third"])
    }

    func testSubscribersOfOneClockShareOneCommitPerFrame() throws {
        typealias Counter = @convention(c) () -> UInt32
        let symbol = try XCTUnwrap(dlsym(dlopen(nil, RTLD_NOW), "CAGetTransactionCounter"))
        let counter = unsafeBitCast(symbol, to: Counter.self)
        let clock = LoomFrameClock(view: NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        let progress = CALayer(), scroll = CALayer()
        let cancelProgress = clock.add(maxFps: 0) { _ in
            CATransaction.begin()
            progress.opacity = progress.opacity == 1 ? 0.5 : 1
            CATransaction.commit()
        }
        let cancelScroll = clock.add(maxFps: 0, fast: true) { _ in
            LoomFrameCommit.frame(bracket: true) { scroll.opacity = scroll.opacity == 1 ? 0.5 : 1 }
        }
        defer {
            cancelProgress()
            cancelScroll()
        }
        CATransaction.flush()
        let before = counter()
        clock.deliver(CACurrentMediaTime())
        XCTAssertEqual(counter() &- before, 1, "a radial tick and a scroll step in the same frame flush once")
        XCTAssertEqual(progress.opacity, 0.5)
        XCTAssertEqual(scroll.opacity, 0.5)
    }
}
