import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class LayerScrollFrameRateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(visible: Bool) throws -> (LoomView, Element) {
        let source = #"""
        ScrollView {
            VStack(spacing: 0) {
                for r in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20] key r {
                    Rect().frame(height: 100).fillWidth()
                }
            }
        }
        """#
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        let clock = LoomFrameClock(view: view)
        clock.visibilityOverride = visible
        view.frameClock = clock
        var scroll: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .scroll, scroll == nil { scroll = $0 } }
        if view.runtime.root.kind == .scroll { scroll = view.runtime.root }
        return (view, try XCTUnwrap(scroll))
    }

    private func wheel(phase: Int64, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: y, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testFastRangeOnlyOnHighRefreshScreensOutsideLowPower() {
        guard #available(macOS 12.0, *) else { return }
        XCTAssertEqual(LoomFrameClock.fastRange(screenRate: 120, lowPower: false), CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120))
        XCTAssertEqual(LoomFrameClock.fastRange(screenRate: 144, lowPower: false), CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120))
        XCTAssertNil(LoomFrameClock.fastRange(screenRate: 60, lowPower: false))
        XCTAssertNil(LoomFrameClock.fastRange(screenRate: 120, lowPower: true))
    }

    func testScrollSubscriberRequestsFastRangeAndStopsWhenIdle() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.isMoving)
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        let screenRate = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
        let expected = LoomFrameClock.fastRange(screenRate: screenRate, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) ?? .default
        XCTAssertEqual(view.frameClock?.frameRateRange, expected)
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        let deadline = Date().addingTimeInterval(1)
        while motion.isMoving, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            motion.tick(1.0 / 120)
        }
        XCTAssertFalse(motion.isMoving)
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
    }

    func testSteadyWheelDeltasApplyOncePerFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        var observed = 0
        view.addScrollObserver { _ in observed += 1 }
        for _ in 0..<4 { XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e)) }
        XCTAssertEqual(e.scrollOffset.y, 0)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 40)
        XCTAssertEqual(observed, 1)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -5), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 45)
    }

    func testAGestureStepDoesNotWaitForTheFirstTickOfANewFrameSubscription() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        Thread.sleep(forTimeInterval: 0.012)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10, "a step a frame after the gesture began is applied before the first tick arrives")
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10, "steps within the same frame still coalesce")
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 20)
        Thread.sleep(forTimeInterval: 0.012)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 20, "once frames tick, steps wait for the next frame")
    }

    func testWheelCanReverseAwayFromAnEdgeInTheSameFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var observed = 0
        view.addScrollObserver { _ in observed += 1 }

        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: 60), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: -40), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 0)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 40)
        XCTAssertEqual(observed, 1)

        let maximum = e.maxScrollOffset
        view.scroll(e, toOffset: maximum, animated: false)
        observed = 0
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: -60), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: 40), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, maximum)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, maximum - 40)
        XCTAssertEqual(observed, 1)
    }

    func testWheelAppliesImmediatelyWhenFramesCannotRun() throws {
        let (view, e) = try makeView(visible: false)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10)
        XCTAssertFalse(motion.isMoving)
    }

    func testOverscrollSpringRunsOnScrollLink() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var clock = 1000.0
        motion.glide.now = { clock }
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: 60), at: .zero, scrolling: e))
        motion.tick(1.0 / 120)
        XCTAssertLessThan(e.overscrollY, 0)
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        for _ in 0..<240 where e.overscrollY != 0 {
            clock += 1.0 / 120
            motion.tick(1.0 / 120)
        }
        XCTAssertEqual(e.overscrollY, 0)
    }
}
