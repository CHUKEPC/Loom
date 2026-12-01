import AppKit
import XCTest
@testable import LoomUI

final class MagnifyTests: XCTestCase {
    private func make() -> (LoomMagnifyView, NSView, NSWindow) {
        let content = NSView(frame: .zero)
        let view = LoomMagnifyView(content, contentSize: NSSize(width: 160, height: 100))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 160), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.frame = NSRect(x: 0, y: 0, width: 240, height: 160)
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return (view, content, window)
    }

    func testContentIsCentredAndMagnifiedAroundThePoint() {
        let (view, content, window) = make()
        defer { window.close() }
        XCTAssertEqual(content.frame, NSRect(x: 40, y: 30, width: 160, height: 100))
        view.add(magnify: 1, for: NSPoint(x: 60, y: 50))
        XCTAssertEqual(view.magnify, 2)
        XCTAssertEqual(content.frame.size, NSSize(width: 320, height: 200))
        XCTAssertEqual(content.frame.origin, NSPoint(x: 0, y: 0))
        view.add(magnify: 20, for: NSPoint(x: 100, y: 60))
        XCTAssertEqual(view.magnify, 8)
        view.resetMagnify()
        XCTAssertEqual(content.frame, NSRect(x: 40, y: 30, width: 160, height: 100))
    }

    func testScrollPansWithinTheEdges() throws {
        let (view, content, window) = make()
        defer { window.close() }
        view.add(magnify: 2, for: NSPoint(x: 120, y: 80))
        let start = content.frame.origin
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 5000, wheel3: 0))
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)))
        XCTAssertEqual(content.frame.origin.x, 0)
        XCTAssertEqual(content.frame.origin.y, start.y)
    }

    func testViewIsFreedWithPendingCallbacks() {
        weak var weakView: LoomMagnifyView?
        autoreleasepool {
            let (view, _, window) = make()
            view.onMagnify = { _ in }
            view.zoomIn()
            weakView = view
            view.removeFromSuperview()
            window.close()
        }
        XCTAssertNil(weakView)
    }
}
