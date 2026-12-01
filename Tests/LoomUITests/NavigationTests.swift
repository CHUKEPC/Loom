import AppKit
import XCTest
@testable import LoomUI

final class NavigationTests: XCTestCase {
    func page() -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.wantsLayer = true
        return view
    }

    func waitUntil(_ condition: () -> Bool, timeout: Double = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func positionSpring(_ view: NSView) -> CASpringAnimation? {
        view.superview?.superview?.layer?.animation(forKey: "position") as? CASpringAnimation
    }

    func testPushAndPopUseTheNavigationSpring() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = page(), next = page()
        let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: root)
        window.contentView = nav
        CATransaction.begin()
        nav.push(next)
        let spring = positionSpring(next)
        XCTAssertEqual(spring?.mass, 3)
        XCTAssertEqual(spring?.stiffness, 1000)
        XCTAssertEqual(spring?.damping, 500)
        XCTAssertEqual(Double(spring?.duration ?? 0) / Double(spring?.speed ?? 1), 0.4, accuracy: 0.0001)
        XCTAssertEqual((positionSpring(root)?.toValue as? NSValue)?.pointValue.x, -133)
        XCTAssertEqual(nav.pages.count, 2)
        XCTAssertTrue(nav.isAnimating)
        CATransaction.commit()
        waitUntil { !nav.isAnimating }
        XCTAssertFalse(nav.isAnimating)
        XCTAssertNil(root.window, "the covered page leaves the window after the push")
        var popped: NSView?
        nav.onPopped = { popped = $0 }
        XCTAssertTrue(nav.pop() === next)
        XCTAssertNotNil(root.window)
        waitUntil { popped === next && next.window == nil }
        XCTAssertTrue(popped === next)
        XCTAssertNil(next.window)
        window.contentView = nil
        window.close()
    }

    func testInteractivePopThresholdIsAQuarterOfTheWidth() {
        let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: page())
        let top = page()
        nav.push(top, animated: false)
        XCTAssertTrue(nav.beginInteractivePop())
        XCTAssertEqual(nav.updateInteractivePop(delta: 80), 80)
        XCTAssertEqual(top.superview?.superview?.layer?.opacity ?? 0, 0.6, accuracy: 0.001)
        nav.endInteractivePop()
        XCTAssertEqual(nav.pages.count, 2, "80 of 400 pt springs back")
        waitUntil { !nav.isAnimating }
        XCTAssertTrue(nav.beginInteractivePop())
        XCTAssertEqual(nav.updateInteractivePop(delta: 900), 400, "the top page stops at the trailing edge")
        nav.updateInteractivePop(delta: 101)
        nav.endInteractivePop()
        XCTAssertEqual(nav.pages.count, 1)
    }

    func testTrackpadSwipeBackOutsideARevealRowPopsTheTopPage() throws {
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let window = SwipeWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let nav = LoomNavigationView(frame: frame, root: page())
        window.contentView = nav
        defer { window.close() }
        nav.push(page(), animated: false)

        for (phase, finger) in [(Int64(1), Int32(4)), (2, 4), (2, 120), (4, 0)] {
            let dx = LoomNavigationView.isScrollInverted ? finger : -finger
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            nav.handleSwipeEvent(try XCTUnwrap(NSEvent(cgEvent: cg)))
        }
        XCTAssertEqual(nav.pages.count, 1)
    }

    private final class SwipeWindow: NSWindow {
        override var mouseLocationOutsideOfEventStream: NSPoint { CGPoint(x: 200, y: 150) }
    }

    func testPoppedPagesAndTheStackAreFreed() {
        weak var weakNav: LoomNavigationView?
        weak var weakTop: NSView?
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: page())
            window.contentView = nav
            autoreleasepool {
                let top = page()
                weakTop = top
                nav.push(top)
            }
            waitUntil { !nav.isAnimating }
            nav.pop()
            waitUntil { weakTop == nil }
            XCTAssertNil(weakTop, "a popped page is released after its animation")
            weakNav = nav
            window.contentView = nil
            window.close()
        }
        waitUntil { weakNav == nil }
        XCTAssertNil(weakNav, "LoomNavigationView leaked")
    }

    func testSectionsSwitchWithTheSameSpringAndFreeHiddenPages() {
        let pages = (0..<3).map { _ in page() }
        let sections = LoomSectionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), pages: pages)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sections
        defer { window.contentView = nil; window.close() }
        var selected: [Int] = []
        sections.onSelect = { selected.append($0) }
        CATransaction.begin()
        sections.select(2, animated: true)
        let spring = pages[2].layer?.animation(forKey: "position") as? CASpringAnimation
        XCTAssertEqual(spring?.mass, 3)
        XCTAssertEqual(Double(spring?.duration ?? 0) / Double(spring?.speed ?? 1), 0.4, accuracy: 0.0001)
        XCTAssertEqual(pages[0].frame.minX, -400)
        XCTAssertEqual(pages[2].frame.minX, 0)
        XCTAssertEqual(selected, [2])
        CATransaction.commit()
        waitUntil { pages[0].superview == nil }
        XCTAssertNil(pages[0].superview)
        XCTAssertTrue(pages[2].superview === sections)
    }

    func pageFrame(_ view: NSView) -> NSRect { view.superview?.superview?.frame ?? .zero }

    func testHeadersStackCallHeaderAdditionalAboveThePagesAndPushTheTopPageDown() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = page()
        let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: root)
        window.contentView = nav
        let header = page(), call = page(), additional = page()
        nav.setHeader(header, slot: .header, height: 52, animated: false)
        nav.setHeader(additional, slot: .additional, height: 47, animated: false)
        nav.setHeader(call, slot: .call, height: 47, animated: false)
        XCTAssertEqual(call.frame, NSRect(x: 0, y: 0, width: 400, height: 47))
        XCTAssertEqual(header.frame, NSRect(x: 0, y: 47, width: 400, height: 52))
        XCTAssertEqual(additional.frame, NSRect(x: 0, y: 99, width: 400, height: 47))
        XCTAssertEqual(nav.headerInset, 146)
        XCTAssertEqual(pageFrame(root), NSRect(x: 0, y: 146, width: 400, height: 154))
        let order = nav.subviews
        XCTAssertLessThan(order.firstIndex(of: additional)!, order.firstIndex(of: header)!)
        XCTAssertLessThan(order.firstIndex(of: header)!, order.firstIndex(of: call)!)
        let next = page()
        nav.push(next, animated: false)
        XCTAssertEqual(pageFrame(next), NSRect(x: 0, y: 146, width: 400, height: 154))
        XCTAssertLessThan(nav.subviews.firstIndex(of: next.superview!.superview!)!, nav.subviews.firstIndex(of: additional)!)
        window.close()
    }

    func testAnimatedHeadersSlideOverAFifthOfASecondAndHiddenOnesLeave() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = page()
        let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: root)
        window.contentView = nav
        weak var weakHeader: NSView?
        autoreleasepool {
            let header = page()
            weakHeader = header
            nav.setHeader(header, slot: .header, height: 52, animated: true)
            let slide = header.layer?.animation(forKey: "loom.header.position") as? CABasicAnimation
            XCTAssertEqual(slide?.duration, 0.2)
            XCTAssertEqual(slide?.timingFunction, CAMediaTimingFunction(name: .easeOut))
            XCTAssertEqual(header.frame.minY, 0)
            XCTAssertEqual(pageFrame(root).minY, 52)
            CATransaction.flush()
            nav.setHeader(nil, slot: .header, height: 52, animated: true)
            XCTAssertEqual(header.frame.minY, -52)
            XCTAssertEqual(pageFrame(root), NSRect(x: 0, y: 0, width: 400, height: 300))
        }
        waitUntil { weakHeader == nil }
        XCTAssertNil(weakHeader)
        window.close()
    }

    func testATallerHeaderOverflowsBelowItsReservedHeight() {
        let nav = LoomNavigationView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), root: page())
        var reported: [CGFloat] = []
        nav.onHeaderOverflow = { reported.append($0) }
        let header = page(), additional = page()
        nav.setHeader(header, slot: .header, height: 52, animated: false)
        nav.setHeader(additional, slot: .additional, height: 47, animated: false)
        nav.setHeaderRealHeight(80, slot: .header, animated: false)
        XCTAssertEqual(header.frame.height, 80)
        XCTAssertEqual(additional.frame.minY, 80)
        XCTAssertEqual(nav.headerOverflow, 28)
        XCTAssertEqual(nav.headerInset, 99)
        XCTAssertEqual(reported, [28])
    }
}
