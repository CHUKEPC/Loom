import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class MagnifyRotateGestureTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state scale = 1.0
        state angle = 0.0
        state magnifyEnds = 0
        state rotateEnds = 0
        state drags = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onMagnify { scale = scale * (1.0 + magnification); if ended { magnifyEnds += 1 } }
                .onRotate { angle = angle + degrees; if ended { rotateEnds += 1 } }
                .onDrag { drags += 1 }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).id("plain")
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

    private func double(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? -1
    }

    private func int(_ view: LoomView, _ name: String) -> Int {
        view.runtime.value(of: name)?.asInt ?? -1
    }

    func testMagnifyRunsWithTheDeltaAndEndsOnce() throws {
        let view = try makeView()
        let inside = CGPoint(x: 130, y: 70)
        XCTAssertTrue(view.gestureMagnify(at: inside, phase: .began, magnification: 0.1))
        XCTAssertTrue(view.gestureMagnify(at: CGPoint(x: 5, y: 5), phase: .changed, magnification: 0.1))
        XCTAssertTrue(view.gestureMagnify(at: inside, phase: .ended, magnification: 0))
        XCTAssertEqual(double(view, "scale"), 1.21, accuracy: 0.0001)
        XCTAssertEqual(int(view, "magnifyEnds"), 1)
        XCTAssertNil(view.magnifyTarget)
    }

    func testRotateRunsWithDegreesAndAccumulates() throws {
        let view = try makeView()
        let inside = CGPoint(x: 130, y: 70)
        XCTAssertTrue(view.gestureRotate(at: inside, phase: .began, degrees: 3))
        XCTAssertTrue(view.gestureRotate(at: inside, phase: .changed, degrees: -1))
        XCTAssertTrue(view.gestureRotate(at: inside, phase: .cancelled, degrees: 0))
        XCTAssertEqual(double(view, "angle"), 2, accuracy: 0.0001)
        XCTAssertEqual(int(view, "rotateEnds"), 1)
        XCTAssertNil(view.rotateTarget)
    }

    func testViewsWithoutTheHandlerLetTheEventPass() throws {
        let view = try makeView()
        XCTAssertFalse(view.gestureMagnify(at: CGPoint(x: 270, y: 70), phase: .began, magnification: 0.2))
        XCTAssertFalse(view.gestureRotate(at: CGPoint(x: 270, y: 70), phase: .began, degrees: 5))
        XCTAssertEqual(double(view, "scale"), 1, accuracy: 0.0001)
        XCTAssertEqual(double(view, "angle"), 0, accuracy: 0.0001)
    }

    func testAGestureThatBeganOutsideStaysUnhandledUntilItEnds() throws {
        let view = try makeView()
        XCTAssertFalse(view.gestureMagnify(at: CGPoint(x: 270, y: 70), phase: .began, magnification: 0.2))
        XCTAssertFalse(view.gestureMagnify(at: CGPoint(x: 130, y: 70), phase: .changed, magnification: 0.2))
        XCTAssertFalse(view.gestureMagnify(at: CGPoint(x: 130, y: 70), phase: .ended, magnification: 0))
        XCTAssertEqual(double(view, "scale"), 1, accuracy: 0.0001)
        XCTAssertTrue(view.gestureMagnify(at: CGPoint(x: 130, y: 70), phase: .began, magnification: 0.5))
        XCTAssertEqual(double(view, "scale"), 1.5, accuracy: 0.0001)
    }

    func testDocumentsWithoutTheHandlersNeverResolveATarget() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onTap { }
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        XCTAssertFalse(view.runtime.pinchHandlers)
        XCTAssertFalse(view.gestureMagnify(at: CGPoint(x: 130, y: 70), phase: .began, magnification: 0.2))
        XCTAssertFalse(view.gestureRotate(at: CGPoint(x: 130, y: 70), phase: .began, degrees: 5))
        XCTAssertFalse(view.magnifyResolved)
        XCTAssertFalse(view.rotateResolved)
    }

    func testThePointerIsPassedToMagnifyAndRotate() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        state mx = -1.0
        state my = -1.0
        state rx = -1.0
        state ry = -1.0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onMagnify {
                    mx = x
                    my = y
                }
                .onRotate {
                    rx = x
                    ry = y
                }
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        XCTAssertTrue(view.gestureMagnify(at: CGPoint(x: 130, y: 70), phase: .began, magnification: 0.1))
        XCTAssertTrue(view.gestureRotate(at: CGPoint(x: 150, y: 90), phase: .began, degrees: 1))
        XCTAssertEqual(double(view, "mx"), 30, accuracy: 0.0001)
        XCTAssertEqual(double(view, "my"), 20, accuracy: 0.0001)
        XCTAssertEqual(double(view, "rx"), 50, accuracy: 0.0001)
        XCTAssertEqual(double(view, "ry"), 40, accuracy: 0.0001)
    }

    func testTheGesturesRunWhileADragIsActive() throws {
        let view = try makeView()
        let inside = CGPoint(x: 130, y: 70)
        view.gestureMouseDown(inside)
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 140, y: 70)))
        XCTAssertTrue(view.gestureMagnify(at: inside, phase: .began, magnification: 0.5))
        XCTAssertTrue(view.gestureRotate(at: inside, phase: .began, degrees: 10))
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 150, y: 70)))
        XCTAssertTrue(view.gestureMouseUp(CGPoint(x: 150, y: 70)))
        XCTAssertEqual(int(view, "drags"), 3)
        XCTAssertEqual(double(view, "scale"), 1.5, accuracy: 0.0001)
        XCTAssertEqual(double(view, "angle"), 10, accuracy: 0.0001)
    }
}
