import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class StripWheelTests: XCTestCase {
    private static let source = """
    ScrollView {
        VStack(spacing: 0) {
            Rect().frame(height: 300).fillWidth()
            ScrollView(.horizontal, wheel: "horizontal") {
                for i in range(12) key i { Rect().frame(width: 90, height: 74).background(.card).id("t\\(i)") }
            }.id("strip")
            Rect().frame(height: 400).fillWidth()
        }
    }
    """

    private let onStrip = CGPoint(x: 150, y: 330)

    private func make() throws -> (LoomView, Element, Element) {
        let view = LoomView(document: try LoomCompiler.compile(StripWheelTests.source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let page = try XCTUnwrap(view.firstScroll())
        return (view, page, try XCTUnwrap(view.element(id: "strip")))
    }

    private func wheel(dy: Int32 = 0, dx: Int32 = 0, phase: Int64 = 0, momentum: Int64 = 0) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return NSEvent(cgEvent: cg)!
    }

    func testAVerticalGestureOverTheStripScrollsTheListAndAHorizontalOneTheStrip() throws {
        let (view, page, strip) = try make()
        XCTAssertTrue(strip.style.stripWheel)
        view.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertEqual(page.scrollOffset.y, 40)
        view.scrollWheel(with: wheel(dx: -30), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 30)
        XCTAssertEqual(page.scrollOffset.y, 40)
        view.scrollWheel(with: wheel(dy: -10, dx: -50), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 80)
    }

    func testATrackpadGestureStaysWithWhatItsFirstEventChose() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(dy: -10, phase: 1), at: onStrip)
        view.scrollWheel(with: wheel(dy: -10, dx: -20, phase: 2), at: onStrip)
        view.scrollWheel(with: wheel(dx: -20, momentum: 2), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertGreaterThan(page.scrollOffset.y, 0)
        let before = page.scrollOffset.y
        view.scrollWheel(with: wheel(phase: 4), at: onStrip)
        view.scrollWheel(with: wheel(momentum: 3), at: onStrip)
        view.scrollWheel(with: wheel(dx: -30, phase: 1), at: onStrip)
        view.scrollWheel(with: wheel(dx: -30, phase: 2), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 60)
        XCTAssertEqual(page.scrollOffset.y, before)
    }

    func testScrollObserversSeeStripScrollsOnlyWhenTheyAskForThem() throws {
        let (view, _, strip) = try make()
        var plain: [String] = []
        var strips: [String] = []
        view.addScrollObserver { plain.append($0.style.id) }
        view.addScrollObserver(strips: true) { strips.append($0.style.id) }
        view.scroll(strip, byX: 50)
        XCTAssertEqual(plain, [])
        XCTAssertEqual(strips, ["strip"])
        view.scroll(try XCTUnwrap(view.firstScroll()), by: 20)
        XCTAssertEqual(plain.count, 1)
        XCTAssertEqual(strips.count, 2)
    }

    func testAZeroFirstEventDoesNotDecideAndTheFirstMovingEventDoes() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(phase: 1), at: onStrip)
        view.scrollWheel(with: wheel(dx: -30, phase: 2), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 30)
        view.scrollWheel(with: wheel(phase: 4), at: onStrip)
        view.scrollWheel(with: wheel(momentum: 3), at: onStrip)
        view.scrollWheel(with: wheel(phase: 1), at: onStrip)
        view.scrollWheel(with: wheel(dy: -20, phase: 2), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 30)
        XCTAssertEqual(page.scrollOffset.y, 20)
    }

    func testMomentumWithoutALatchStillHonoursTheStripRule() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(dy: -20, momentum: 2), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertEqual(page.scrollOffset.y, 0, "the page decides its own fling and ignores the system momentum")
    }

    func testAGestureThatTurnsVerticalHandsTheBufferedBeginToTheList() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(phase: 128), at: onStrip)
        view.scrollWheel(with: wheel(phase: 1), at: onStrip)
        XCTAssertEqual(view.bufferedStripEvents.count, 2)
        view.scrollWheel(with: wheel(dy: -20, phase: 2), at: onStrip)
        XCTAssertTrue(view.bufferedStripEvents.isEmpty)
        XCTAssertTrue(view.releasedStripEvents.isEmpty)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertEqual(page.scrollOffset.y, 20)
    }

    func testAGestureThatTurnsHorizontalDropsTheBuffer() throws {
        let (view, _, strip) = try make()
        view.scrollWheel(with: wheel(phase: 1), at: onStrip)
        view.scrollWheel(with: wheel(dx: -20, phase: 2), at: onStrip)
        XCTAssertTrue(view.bufferedStripEvents.isEmpty)
        XCTAssertTrue(view.releasedStripEvents.isEmpty)
        XCTAssertEqual(strip.scrollOffset.x, 20)
    }
}
