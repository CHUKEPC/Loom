import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PressGestureTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state downs = 0
        state ups = 0
        state lastX = -1.0
        state lastY = -1.0
        state taps = 0
        state drags = 0
        state longs = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onPress {
                    if pressed { downs += 1 } else { ups += 1 }
                    lastX = x
                    lastY = y
                }
                .onTap { taps += 1 }
                .onDrag { drags += 1 }
                .onLongPress { longs += 1 }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).onTap { taps += 10 }.id("plain")
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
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

    private func value(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? -1
    }

    func testAStationaryClickPressesThenReleasesAndStillTaps() throws {
        let view = try makeView()
        let p = CGPoint(x: 130, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        XCTAssertEqual(value(view, "downs"), 1)
        XCTAssertEqual(value(view, "ups"), 0)
        XCTAssertEqual(value(view, "lastX"), 30)
        XCTAssertEqual(value(view, "lastY"), 20)
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "ups"), 1)
        XCTAssertEqual(value(view, "taps"), 1)
        XCTAssertEqual(value(view, "drags"), 0)
    }

    func testTheReleaseStillArrivesAfterADragAndOutsideTheView() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 130, y: 70)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 330, y: 200)))
        XCTAssertEqual(value(view, "drags"), 1)
        XCTAssertEqual(value(view, "ups"), 0)
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 330, y: 200)))
        XCTAssertEqual(value(view, "ups"), 1)
        XCTAssertEqual(value(view, "drags"), 2)
        XCTAssertEqual(value(view, "taps"), 0)
        XCTAssertEqual(value(view, "lastX"), 230)
    }

    func testAControlClickOpensNoPressAndDocumentsWithoutOnPressSkipTheHitTest() throws {
        let view = try makeView()
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(CGPoint(x: 130, y: 70), to: nil), modifierFlags: [.control], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: down)
        XCTAssertEqual(value(view, "downs"), 0)
        let plain = LoomView(document: try Document(data: LoomCompiler.compile("Rect().frame(width: 10, height: 10).onTap { }").encoded()), frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        plain.updateNow()
        XCTAssertFalse(plain.runtime.pressHandlers)
        plain.pressBegin(at: CGPoint(x: 5, y: 5))
        XCTAssertNil(plain.pressElement)
    }

    func testViewsWithoutTheHandlerAreNotPressed() throws {
        let view = try makeView()
        let p = CGPoint(x: 270, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "downs"), 0)
        XCTAssertEqual(value(view, "ups"), 0)
        XCTAssertEqual(value(view, "taps"), 10)
    }

    func testAnUnfinishedPressEndsWhenAnotherBeginsOrTheViewLeavesTheWindow() throws {
        let view = try makeView()
        let p = CGPoint(x: 130, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseDown(with: event(view, .leftMouseDown, p))
        XCTAssertEqual(value(view, "downs"), 2)
        XCTAssertEqual(value(view, "ups"), 1)
        let window = try XCTUnwrap(view.window)
        window.contentView = nil
        XCTAssertEqual(value(view, "ups"), 2)
        XCTAssertEqual(value(view, "lastX"), 30)
        XCTAssertEqual(value(view, "lastY"), 20)
        window.contentView = view
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "ups"), 2)
    }
}
