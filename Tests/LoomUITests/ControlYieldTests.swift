import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ControlYieldTests: XCTestCase {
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

    private func surface(yields: Bool) throws -> LoomView {
        try makeView("""
        state presses = 0
        state pinches = 0
        state cancels = 0
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 400, height: 300)
                .onDrag { }
                .onPress { if pressed { presses += 1 } }
                .onMagnify {
                    pinches += 1
                    if cancelled { cancels += 1 }
                }
                .onScroll { }
                .yieldsToControls(\(yields))
                .id("surface")
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onTap { taps += 1 }.id("control")
            ScrollView {
                Rect().frame(width: 80, height: 400)
            }.frame(width: 80, height: 100).margin(leading: 250, top: 50).id("list")
        }
        """)
    }

    private let control = CGPoint(x: 130, y: 70)
    private let scrolling = CGPoint(x: 280, y: 90)
    private let empty = CGPoint(x: 20, y: 250)

    private func number(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? -1
    }

    func testADragSurfaceYieldsToAControlAboveItWhenAskedTo() throws {
        let view = try surface(yields: true)
        view.gestureMouseDown(control)
        XCTAssertNil(view.dragGesture)
        view.gestureMouseDown(scrolling)
        XCTAssertNil(view.dragGesture)
        view.gestureMouseDown(empty)
        XCTAssertNotNil(view.dragGesture)
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 30, y: 250)))
        _ = view.gestureMouseUp(CGPoint(x: 30, y: 250))
    }

    func testWithoutTheModifierTheSurfaceStillArmsOverControls() throws {
        let view = try surface(yields: false)
        view.gestureMouseDown(control)
        XCTAssertNotNil(view.dragGesture)
        view.gestureMouseDown(scrolling)
        XCTAssertNotNil(view.dragGesture)
    }

    func testAPressSurfaceYieldsToo() throws {
        let view = try surface(yields: true)
        view.pressBegin(at: control)
        XCTAssertNil(view.pressElement)
        view.pressBegin(at: empty)
        XCTAssertNotNil(view.pressElement)
        XCTAssertEqual(number(view, "presses"), 1, accuracy: 0.0001)
        view.pressEnd(at: empty)
        let plain = try surface(yields: false)
        plain.pressBegin(at: control)
        XCTAssertNotNil(plain.pressElement)
    }

    func testAScrollSurfaceYieldsOnlyToAScrollViewAbove() throws {
        let view = try surface(yields: true)
        XCTAssertFalse(view.gestureScroll(at: scrolling, phase: .began, momentum: [], dx: 0, dy: 5, timestamp: 1))
        XCTAssertFalse(view.gestureScroll(at: scrolling, phase: [], momentum: [], dx: 0, dy: 5, timestamp: 2))
        XCTAssertTrue(view.gestureScroll(at: control, phase: [], momentum: [], dx: 0, dy: 5, timestamp: 3))
        XCTAssertTrue(view.gestureScroll(at: empty, phase: [], momentum: [], dx: 0, dy: 5, timestamp: 4))
        let plain = try surface(yields: false)
        XCTAssertTrue(plain.gestureScroll(at: scrolling, phase: [], momentum: [], dx: 0, dy: 5, timestamp: 1))
    }

    func testPinchYieldsAndReportsACancelledGesture() throws {
        let view = try surface(yields: true)
        XCTAssertFalse(view.gestureMagnify(at: control, phase: .began, magnification: 0.1))
        XCTAssertEqual(number(view, "pinches"), 0, accuracy: 0.0001)
        XCTAssertTrue(view.gestureMagnify(at: empty, phase: .began, magnification: 0.1))
        XCTAssertTrue(view.gestureMagnify(at: empty, phase: .cancelled, magnification: 0))
        XCTAssertEqual(number(view, "pinches"), 2, accuracy: 0.0001)
        XCTAssertEqual(number(view, "cancels"), 1, accuracy: 0.0001)
        XCTAssertTrue(view.gestureMagnify(at: empty, phase: .began, magnification: 0.1))
        XCTAssertTrue(view.gestureMagnify(at: empty, phase: .ended, magnification: 0))
        XCTAssertEqual(number(view, "cancels"), 1, accuracy: 0.0001)
    }

    func testAnElementCanDeclineKeyboardFocusForPressesOnIt() throws {
        let view = try makeView("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 400, height: 300).onPress { }.takesFocus(false).id("surface")
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onTap { }.id("control")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).onPress { }.takesFocus(true).id("keeps")
        }
        """)
        XCTAssertTrue(view.runtime.declinesFocus)
        XCTAssertTrue(view.pointerDeclinesFocus(at: CGPoint(x: 20, y: 250)))
        XCTAssertFalse(view.pointerDeclinesFocus(at: CGPoint(x: 130, y: 70)))
        XCTAssertFalse(view.pointerDeclinesFocus(at: CGPoint(x: 280, y: 70)))
    }

    func testDocumentsWithoutTakesFocusPayNothing() throws {
        let view = try surface(yields: false)
        XCTAssertFalse(view.runtime.declinesFocus)
        XCTAssertFalse(view.pointerDeclinesFocus(at: empty))
    }
}
