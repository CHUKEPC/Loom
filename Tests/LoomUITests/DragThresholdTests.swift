import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class DragThresholdTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    func makeView(threshold: CGFloat? = nil) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state drags = 0
        state ends = 0
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onTap { taps += 1 }
                .onDrag { if ended { ends += 1 } else { drags += 1 } }
                .id("handle")
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        if let threshold { view.dragThreshold = threshold }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func press(_ view: LoomView, from a: CGPoint, to b: CGPoint) {
        view.mouseDown(with: event(view, .leftMouseDown, a))
        view.mouseDragged(with: event(view, .leftMouseDragged, b))
        view.mouseUp(with: event(view, .leftMouseUp, b))
    }

    private func value(_ view: LoomView, _ name: String) -> Int {
        view.runtime.value(of: name)?.asInt ?? -1
    }

    func testTheDefaultThresholdKeepsSmallMovesAsTaps() throws {
        let view = try makeView()
        XCTAssertEqual(view.dragThreshold, 3)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 132, y: 70))
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "ends"), 0)
        XCTAssertEqual(value(view, "taps"), 1)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 133, y: 70))
        XCTAssertEqual(value(view, "drags"), 1)
        XCTAssertEqual(value(view, "ends"), 1)
        XCTAssertEqual(value(view, "taps"), 1)
    }

    func testAZeroThresholdDragsFromTheFirstMovedPixel() throws {
        let view = try makeView(threshold: 0)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 131, y: 70))
        XCTAssertEqual(value(view, "drags"), 1)
        XCTAssertEqual(value(view, "ends"), 1)
        XCTAssertEqual(value(view, "taps"), 0, "a drag never taps")
    }

    func testAZeroThresholdIgnoresADragEventThatDidNotMove() throws {
        let view = try makeView(threshold: 0)
        view.gestureMouseDown(CGPoint(x: 130, y: 70))
        XCTAssertFalse(view.gestureMouseDragged(CGPoint(x: 130, y: 70)))
        XCTAssertFalse(view.gestureMouseUp(CGPoint(x: 130, y: 70)))
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "ends"), 0)
    }

    func testZeroThresholdHandlesADisplacedReleaseWithoutADragEvent() throws {
        let view = try makeView(threshold: 0)
        let press = CGPoint(x: 130, y: 70)
        let release = CGPoint(x: 130, y: 71)
        view.mouseDown(with: event(view, .leftMouseDown, press))
        XCTAssertTrue(view.renderer.pressTarget === view.element(withId: "handle"))
        view.mouseUp(with: event(view, .leftMouseUp, release))
        XCTAssertNil(view.renderer.pressTarget)
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "ends"), 1)
        XCTAssertEqual(value(view, "taps"), 0)

        view.mouseDown(with: event(view, .leftMouseDown, press))
        view.mouseUp(with: event(view, .leftMouseUp, press))
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "ends"), 1)
        XCTAssertEqual(value(view, "taps"), 1)
    }

    func testDefaultThresholdDoesNotStartADragOnRelease() throws {
        let view = try makeView()
        let press = CGPoint(x: 130, y: 70)
        let release = CGPoint(x: 140, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, press))
        view.mouseUp(with: event(view, .leftMouseUp, release))
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "ends"), 0)
        XCTAssertEqual(value(view, "taps"), 1)
    }

    func testALargerThresholdWaitsLonger() throws {
        let view = try makeView(threshold: 10)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 136, y: 76))
        XCTAssertEqual(value(view, "drags"), 0)
        XCTAssertEqual(value(view, "taps"), 1)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 140, y: 70))
        XCTAssertEqual(value(view, "drags"), 1)
        XCTAssertEqual(value(view, "taps"), 1)
    }
}
