import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollGestureTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func handlerView() throws -> LoomView {
        try makeView("""
        state total = 0.0
        state phases = ""
        state momentums = 0
        state sx = -1.0
        state sy = -1.0
        state stamp = 0.0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onScroll {
                    total = total + dy
                    phases = phases + phase + ","
                    if momentum { momentums += 1 }
                    sx = x
                    sy = y
                    stamp = t
                }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).id("plain")
        }
        """)
    }

    private func text(_ view: LoomView, _ name: String) -> String {
        if case let .string(s)? = view.runtime.value(of: name) { return s }
        return ""
    }

    private func number(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? -1
    }

    private let inside = CGPoint(x: 130, y: 70)
    private let outside = CGPoint(x: 5, y: 5)

    private func scroll(_ view: LoomView, _ p: CGPoint, _ phase: NSEvent.Phase, momentum: NSEvent.Phase = [], dy: CGFloat = 1, t: TimeInterval = 1) -> Bool {
        view.gestureScroll(at: p, phase: phase, momentum: momentum, dx: 0, dy: dy, timestamp: t)
    }

    func testAGestureLatchesItsTargetAtBeganAndReportsEveryPhase() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began, dy: 2, t: 10))
        XCTAssertTrue(scroll(view, outside, .changed, dy: 3, t: 11))
        XCTAssertTrue(scroll(view, outside, .ended, dy: 4, t: 12))
        XCTAssertEqual(text(view, "phases"), "began,changed,ended,")
        XCTAssertEqual(number(view, "total"), 9, accuracy: 0.0001)
        XCTAssertEqual(number(view, "stamp"), 12, accuracy: 0.0001)
        XCTAssertNil(view.scrollTarget)
    }

    func testThePointerIsReportedInTheElement() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertEqual(number(view, "sx"), 30, accuracy: 0.0001)
        XCTAssertEqual(number(view, "sy"), 20, accuracy: 0.0001)
    }

    func testMomentumFollowsAnEndedGestureUntilItEnds() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        XCTAssertTrue(scroll(view, outside, [], momentum: .began))
        XCTAssertTrue(scroll(view, outside, [], momentum: .changed))
        XCTAssertTrue(scroll(view, outside, [], momentum: .ended))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
        XCTAssertEqual(number(view, "momentums"), 3, accuracy: 0.0001)
        XCTAssertEqual(text(view, "phases"), "began,ended,,,,")
    }

    func testACancelledGestureHasNoMomentumAndANewGestureDropsOldMomentum() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .cancelled))
        XCTAssertFalse(scroll(view, inside, [], momentum: .began))
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
    }

    func testAGestureThatBeganOutsideIsNotHandledAndMomentumIsNotClaimed() throws {
        let view = try handlerView()
        XCTAssertFalse(scroll(view, CGPoint(x: 270, y: 70), .began))
        XCTAssertFalse(scroll(view, inside, .changed))
        XCTAssertFalse(scroll(view, inside, .ended))
        XCTAssertFalse(scroll(view, inside, [], momentum: .began))
        XCTAssertEqual(text(view, "phases"), "")
    }

    func testAPlainWheelHitTestsEveryEvent() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, []))
        XCTAssertFalse(scroll(view, outside, []))
        XCTAssertTrue(scroll(view, inside, []))
        XCTAssertEqual(text(view, "phases"), ",,")
        XCTAssertEqual(number(view, "total"), 2, accuracy: 0.0001)
    }

    func testDocumentsWithoutOnScrollNeverClaimEventsAndScrollViewsStillScroll() throws {
        let view = try makeView("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 300, height: 1000).fill("#3366cc")
            }
        }.frame(width: 300, height: 200)
        """)
        XCTAssertFalse(view.runtime.scrollHandlers)
        XCTAssertFalse(scroll(view, CGPoint(x: 100, y: 100), .began))
        XCTAssertFalse(view.scrollResolved)
        func event(_ dy: Int32, phase: Int64) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        view.scrollWheel(with: try event(0, phase: 1), at: CGPoint(x: 100, y: 100))
        view.scrollWheel(with: try event(-40, phase: 2), at: CGPoint(x: 100, y: 100))
        view.layerScrollMotion.flush()
        XCTAssertNotEqual(view.firstScroll()?.scrollOffset.y ?? 0, 0)
    }

    func testMomentumIsSwallowedUntilItEndsEvenWhenTheTargetIsGone() throws {
        let view = try makeView("""
        state shown = true
        state hits = 0
        ZStack(alignment: .topLeading) {
            if shown {
                Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onScroll { hits += 1 }.id("target")
            }
        }
        """)
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertTrue(scroll(view, outside, [], momentum: .began))
        XCTAssertTrue(scroll(view, outside, [], momentum: .changed))
        XCTAssertTrue(scroll(view, outside, [], momentum: .ended))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
        XCTAssertFalse(view.scrollMomentumClaimed)
    }

    func testLeavingTheWindowCancelsALiveGestureAndResetsTheLatches() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        view.magnifyResolved = true
        view.rotateResolved = true
        let window = try XCTUnwrap(view.window)
        window.contentView = nil
        XCTAssertEqual(text(view, "phases"), "began,cancelled,")
        XCTAssertFalse(view.scrollResolved)
        XCTAssertNil(view.scrollTarget)
        XCTAssertFalse(view.magnifyResolved)
        XCTAssertFalse(view.rotateResolved)
        window.contentView = view
        XCTAssertFalse(scroll(view, outside, [], momentum: .began))
    }

    func testPreciseAndModifiersReachTheHandler() throws {
        let view = try makeView("""
        state precisely = -1
        state shifted = -1
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onScroll {
                    precisely = precise ? 1 : 0
                    shifted = contains(modifiers, "shift") ? 1 : 0
                }
        }
        """)
        XCTAssertTrue(view.gestureScroll(at: inside, phase: [], momentum: [], dx: 0, dy: 3, timestamp: 1, precise: false, modifiers: [.shift]))
        XCTAssertEqual(number(view, "precisely"), 0, accuracy: 0.0001)
        XCTAssertEqual(number(view, "shifted"), 1, accuracy: 0.0001)
        XCTAssertTrue(view.gestureScroll(at: inside, phase: [], momentum: [], dx: 0, dy: 3, timestamp: 2))
        XCTAssertEqual(number(view, "precisely"), 1, accuracy: 0.0001)
        XCTAssertEqual(number(view, "shifted"), 0, accuracy: 0.0001)
    }

    func testARealWheelEventReachesTheHandlerThroughTheView() throws {
        let view = try handlerView()
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -12, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        view.scrollWheel(with: event, at: inside)
        XCTAssertEqual(text(view, "phases"), ",")
        XCTAssertNotEqual(number(view, "total"), 0)
    }
}
