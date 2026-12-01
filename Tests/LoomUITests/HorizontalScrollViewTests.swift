import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HorizontalScrollViewTests: XCTestCase {
    static func source(count: Int, reveal: String = "", center: Bool = false) -> String {
        """
        state count = \(count)
        state selected = "\(reveal)"
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: 300).fillWidth()
                ScrollView(.horizontal, reveal: selected\(center ? ", justify: .center" : "")) {
                    Spacer().frame(width: 5)
                    for i in range(count) key i { Rect().frame(width: 90, height: 74).background(.card).id("t\\(i)").onTap { emit("open", i) } }
                    Spacer().frame(width: 10)
                }
                Rect().frame(height: 400).fillWidth()
            }
        }
        """
    }

    func make(count: Int = 12, reveal: String = "", native: Bool = false, center: Bool = false) throws -> (LoomView, Element, Element) {
        let view = LoomView(document: try LoomCompiler.compile(HorizontalScrollViewTests.source(count: count, reveal: reveal, center: center)), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.hostedViewsFollowScroll = native
        view.updateNow()
        let page = try XCTUnwrap(view.firstScroll())
        var strip: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .hscroll { strip = $0 } }
        return (view, page, try XCTUnwrap(strip))
    }

    func wheel(dy: Int32 = 0, dx: Int32 = 0, lines: Bool = false, phase: NSEvent.Phase = [], momentum: NSEvent.Phase = []) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: lines ? .line : .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        let scrollPhase: [(NSEvent.Phase, Int64)] = [(.began, 1), (.changed, 2), (.ended, 4), (.cancelled, 8), (.mayBegin, 128)]
        let momentumPhase: [(NSEvent.Phase, Int64)] = [(.began, 1), (.changed, 2), (.ended, 3)]
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase.first { phase.contains($0.0) }?.1 ?? 0)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase.first { momentum.contains($0.0) }?.1 ?? 0)
        let event = NSEvent(cgEvent: cg)!
        XCTAssertEqual(event.phase, phase)
        XCTAssertEqual(event.momentumPhase, momentum)
        return event
    }

    let onStrip = CGPoint(x: 150, y: 330)
    let offStrip = CGPoint(x: 150, y: 200)

    func testVerticalDeltasMoveTheStripAndNeverTheList() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 40, "scrollPoint -= scrollingDeltaY, as HorizontalTableView")
        XCTAssertEqual(page.scrollOffset.y, 0)
        XCTAssertEqual((strip.renderObject as? ScrollLayer)?.content.position.x, -40)
        view.scrollWheel(with: wheel(dy: 25), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 15)
        view.scrollWheel(with: wheel(dy: 500), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 0, "clamped, no bounce")
        view.scrollWheel(with: wheel(dy: -100_000), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, strip.contentSize.width - 300)
        XCTAssertEqual(page.scrollOffset.y, 0)
    }

    func testHorizontalDeltasMoveTheStripAndVerticalWinsWhenBothAreSet() throws {
        let (view, _, strip) = try make()
        view.scrollWheel(with: wheel(dx: -30), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 30)
        view.scrollWheel(with: wheel(dy: -10, dx: 50), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 40)
    }

    func testOutsideTheStripTheListScrolls() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(dy: -40), at: offStrip)
        XCTAssertEqual(page.scrollOffset.y, 40)
        XCTAssertEqual(strip.scrollOffset.x, 0)
    }

    func testAStripThatFitsPassesTheWheelToTheList() throws {
        let (view, page, strip) = try make(count: 2)
        view.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertEqual(page.scrollOffset.y, 40)
    }

    func testLineDeltasUseLoomsLineStep() throws {
        let (view, _, strip) = try make()
        view.scrollWheel(with: wheel(dy: -2, lines: true), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 24)
    }

    func testAGestureStaysWithTheViewItBeganOver() throws {
        let (view, page, strip) = try make()
        view.scrollWheel(with: wheel(dy: -10, phase: .began), at: offStrip)
        view.scrollWheel(with: wheel(dy: -10, phase: .changed), at: onStrip)
        view.scrollWheel(with: wheel(dy: -10, momentum: .changed), at: onStrip)
        XCTAssertEqual(page.scrollOffset.y, 20, "the page decides its own fling and ignores the system momentum")
        XCTAssertEqual(strip.scrollOffset.x, 0)
        view.scrollWheel(with: wheel(momentum: .ended), at: onStrip)
        view.scrollWheel(with: wheel(dy: -10, phase: .began), at: onStrip)
        view.scrollWheel(with: wheel(dy: -10, phase: .changed), at: offStrip)
        view.scrollWheel(with: wheel(dy: -10, phase: .ended), at: offStrip)
        view.scrollWheel(with: wheel(dy: -5, momentum: .began), at: offStrip)
        view.scrollWheel(with: wheel(dy: -5, momentum: .changed), at: offStrip)
        view.scrollWheel(with: wheel(momentum: .ended), at: offStrip)
        XCTAssertEqual(strip.scrollOffset.x, 40)
        XCTAssertEqual(page.scrollOffset.y, 20)
        view.scrollWheel(with: wheel(dy: -10), at: offStrip)
        XCTAssertEqual(page.scrollOffset.y, 30, "mouse wheels route per event")
    }

    func testTheFirstFrameIsAlreadyRevealed() throws {
        let (_, _, strip) = try make(reveal: "t8")
        XCTAssertEqual(strip.scrollOffset.x, 620)
        XCTAssertEqual((strip.renderObject as? ScrollLayer)?.content.position.x, -620)
    }

    func testCenterRevealSpringsTheContentAndAWheelCancelsIt() throws {
        let (view, _, strip) = try make(reveal: "t8", center: true)
        let layer = try XCTUnwrap(strip.renderObject as? ScrollLayer)
        XCTAssertEqual(layer.content.position.x, -620)
        XCTAssertNil(layer.content.animation(forKey: LoomView.revealKey), "the first reveal is not animated")
        view.runtime.set("selected", .string("t2"))
        view.updateNow()
        XCTAssertEqual(strip.scrollOffset.x, 80)
        XCTAssertEqual(layer.content.position.x, -80)
        let spring = try XCTUnwrap(layer.content.animation(forKey: LoomView.revealKey) as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "position.x")
        XCTAssertEqual(spring.fromValue as? CGFloat, -620)
        XCTAssertEqual(spring.mass, 3)
        XCTAssertEqual(spring.stiffness, 1000)
        XCTAssertEqual(spring.damping, 500)
        XCTAssertEqual(Double(spring.duration) / Double(spring.speed), LoomView.revealDuration, accuracy: 0.0001)
        XCTAssertEqual(layer.revealFrom, CGPoint(x: 620, y: 0))
        view.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertNil(layer.revealFrom)
        XCTAssertNil(layer.content.animation(forKey: LoomView.revealKey))
    }

    func testNoIndicatorAndNoScrollCallbackForTheStrip() throws {
        let (view, page, strip) = try make(native: true)
        let layer = try XCTUnwrap(strip.renderObject as? ScrollLayer)
        XCTAssertEqual(layer.indicator.opacity, 0, "HorizontalTableView has no scroller")
        XCTAssertFalse(layer.indicatorScrollable)
        XCTAssertTrue((page.renderObject as? ScrollLayer)?.indicatorScrollable == true)
        var reported: [Element] = []
        view.onScroll = { reported.append($0) }
        view.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertEqual(strip.scrollOffset.x, 40)
        XCTAssertTrue(reported.isEmpty, "hosts read onScroll as the page offset")
        let plain = try make()
        plain.0.scrollWheel(with: wheel(dy: -40), at: onStrip)
        XCTAssertEqual(((plain.2.renderObject as? ScrollLayer)?.indicator.opacity), 0)
    }

    func testCardsFarOutsideTheStripHaveNoLayers() throws {
        let (view, _, strip) = try make(count: 40)
        let cards = strip.layoutChildren.filter { $0.kind == .rect }
        XCTAssertNotNil(cards[0].renderObject)
        XCTAssertNil(cards[39].renderObject)
        view.scroll(strip, byX: 3000)
        XCTAssertNotNil(cards[36].renderObject)
        XCTAssertNil(cards[0].renderObject)
    }

    func testAccessibilityRevealScrollsTheStripThenTheList() throws {
        let (view, page, strip) = try make()
        let cards = strip.layoutChildren.filter { $0.kind == .rect }
        view.reveal(cards[9])
        XCTAssertEqual(strip.scrollOffset.x, 605, "the card's trailing edge comes into view, as for rows")
        XCTAssertEqual(page.scrollOffset.y, 0, "the strip is already inside the list's viewport")
        view.scroll(strip, byX: -605)
        view.scroll(page, by: 374)
        view.reveal(cards[1])
        XCTAssertEqual(strip.scrollOffset.x, 0)
        XCTAssertEqual(page.scrollOffset.y, 300, "then the list scrolls the strip's top into view")
    }

    func testTapsLandOnTheScrolledCard() throws {
        let (view, _, strip) = try make()
        view.scroll(strip, byX: 200)
        let hit = view.hit(view.runtime.root, onStrip, { $0.style.onTap != nil })
        XCTAssertEqual(hit?.0.style.id, "t3", "x 150 + 200 = 350 lies in t3 (275…365)")
    }
}

final class CornerCurveTests: XCTestCase {
    func testContinuousCornersFollowTheStyleAndResetWhenDropped() throws {
        let source = """
        state smooth = true
        VStack { ZStack { Text("x") }.frame(width: 80, height: 55).background(.card).cornerRadius(10, curve: smooth ? "continuous" : "circular").border(.separator, 1).id("card") }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.updateNow()
        var card: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "card" { card = $0 } }
        let layer = try XCTUnwrap(card?.renderObject as? CALayer)
        XCTAssertEqual(layer.cornerCurve, .continuous)
        XCTAssertEqual(layer.cornerRadius, 10)
        view.runtime.set("smooth", .bool(false))
        view.updateNow()
        XCTAssertEqual((card?.renderObject as? CALayer)?.cornerCurve, .circular)
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().cornerRadius(10, bend: 2)"))
    }
}
