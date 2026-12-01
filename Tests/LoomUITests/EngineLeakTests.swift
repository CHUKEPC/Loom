import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools

final class EngineLeakTests: XCTestCase {
    func testHorizontalStripsAndTheirGestureLatchAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakStrip: Element?
        try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: try LoomCompiler.compile(HorizontalScrollViewTests.source(count: 20, reveal: "t9")), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -20, wheel2: 0, wheel3: 0)!
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
            view.scrollWheel(with: NSEvent(cgEvent: cg)!, at: CGPoint(x: 150, y: 330))
            view.runtime.root.forEachDescendant { if $0.kind == .hscroll { weakStrip = $0 } }
            XCTAssertNotEqual(weakStrip?.scrollOffset.x ?? 0, 0)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakStrip == nil }
        XCTAssertNil(weakView, "LoomView with a horizontal strip leaked")
        XCTAssertNil(weakStrip, "the latched strip element leaked")
    }

    func testPagerMidSettleAndItsPagesAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakPager: Element?
        weak var weakPage: Element?
        try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 330), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: try LoomCompiler.compile(PagerTests.source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 330))
            view.hostedViewsFollowScroll = true
            window.contentView = view
            view.updateNow()
            if let p0 = view.element(id: "p0") { view.scroll(p0, toOffset: 100, animated: false) }
            for (finger, phase, ms) in [(CGFloat(-60), Int64(1), UInt64(0)), (-60, 2, 16), (-60, 2, 32), (-60, 2, 48), (0, 4, 600)] {
                let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(LoomNavigationView.isScrollInverted ? finger : -finger), wheel3: 0)!
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                cg.timestamp = 1_000_000_000_000 + ms * 1_000_000
                view.scrollWheel(with: NSEvent(cgEvent: cg)!, at: CGPoint(x: 200, y: 180))
            }
            XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
            weakView = view
            weakPager = view.element(id: "pager")
            weakPage = view.element(id: "p0")
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakPager == nil && weakPage == nil }
        XCTAssertNil(weakView, "LoomView with a settling pager leaked")
        XCTAssertNil(weakPager, "the pager element leaked")
        XCTAssertNil(weakPage, "the leaving page leaked")
    }

    func drain(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }
}
