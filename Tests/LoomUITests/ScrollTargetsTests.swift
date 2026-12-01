import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollTargetsTests: XCTestCase {
    static let behaviour = [
        "scrollElement(id:) finds the vertical ScrollView with that id and answers from a cache until the scroll targets change; an unknown id is nil",
        "scroll(id:toOffset:) moves only the ScrollView with that id; scroll(_:toOffset:) and firstScroll() keep working on the first ScrollView",
        "two ScrollViews of one view scroll independently and keep their own offsets",
        "contentInsets(top:bottom:) insets one ScrollView's content, follows state and leaves its siblings and the view-wide host insets alone",
        "scrollerInsets(top:bottom:) shortens the knob track of that ScrollView only",
        "setScrollInsets keeps applying to the first ScrollView that has no contentInsets of its own",
        "a held scroll position is kept per ScrollView: rows merged above one list keep its anchor while the other list keeps its own, and the legacy single hold still anchors the first ScrollView",
        "a user or programmatic scroll releases only the hold of the ScrollView it moved",
        "without a hold, rows merged above the first row of a list at the top leave the offset at the top",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, width: CGFloat = 200, height: CGFloat = 300) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.structuralAnimation = 0
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private static let twoScrolls = """
    state inset = 50
    state rowsA = []
    state rowsB = []
    HStack(spacing: 0) {
        ScrollView {
            List(spacing: 0) { for r in rowsA key r { Rect().fill("#3366cc").frame(height: 40).fillWidth().id("a\\(r)") } }
        }.frame(width: 100).fillHeight().contentInsets(top: inset, bottom: 10).scrollerInsets(top: inset, bottom: 10).id("a")
        ScrollView {
            List(spacing: 0) { for r in rowsB key r { Rect().fill("#cc6633").frame(height: 40).fillWidth().id("b\\(r)") } }
        }.frame(width: 100).fillHeight().id("b")
    }.fillWidth().fillHeight()
    """

    private func rows(_ range: ClosedRange<Int>) -> Value { .list(range.map { .int($0) }) }

    private func twoScrollView() throws -> LoomView {
        let view = try makeView(Self.twoScrolls)
        view.runtime.set("rowsA", rows(1...30))
        view.runtime.set("rowsB", rows(101...130))
        view.updateNow()
        return view
    }

    func testScrollElementFindsScrollsByIdAndFirstScrollStaysTheFirst() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        XCTAssertTrue(a !== b)
        XCTAssertTrue(view.firstScroll() === a)
        XCTAssertTrue(view.scrollElement(id: "a") === a)
        XCTAssertNil(view.scrollElement(id: "missing"))
        XCTAssertNil(view.scrollElement(id: "a1"))
    }

    func testScrollingOneScrollViewLeavesTheOtherAlone() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        XCTAssertTrue(view.scroll(id: "b", toOffset: 120, animated: false))
        XCTAssertEqual(b.scrollOffset.y, 120)
        XCTAssertEqual(a.scrollOffset.y, 0)
        XCTAssertTrue(view.scroll(id: "a", toOffset: 60, animated: false))
        XCTAssertEqual(a.scrollOffset.y, 60)
        XCTAssertEqual(b.scrollOffset.y, 120)
        XCTAssertFalse(view.scroll(id: "missing", toOffset: 10, animated: false))
        view.scroll(try XCTUnwrap(view.firstScroll()), toOffset: 0, animated: false)
        XCTAssertEqual(a.scrollOffset.y, 0)
        XCTAssertEqual(b.scrollOffset.y, 120)
    }

    func testContentInsetsApplyToTheirScrollViewAndFollowState() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        XCTAssertEqual(a.contentInsetTop, 50)
        XCTAssertEqual(a.contentInsetBottom, 10)
        XCTAssertEqual(b.contentInsetTop, 0)
        XCTAssertEqual(b.contentInsetBottom, 0)
        let first = try XCTUnwrap(view.element(id: "a1"))
        let other = try XCTUnwrap(view.element(id: "b101"))
        XCTAssertEqual(view.rect(of: first).minY, 50)
        XCTAssertEqual(view.rect(of: other).minY, 0)
        XCTAssertEqual(a.contentSize.height, 50 + 30 * 40 + 10)
        XCTAssertEqual(b.contentSize.height, 30 * 40)
        view.runtime.set("inset", .int(90))
        view.updateNow()
        XCTAssertEqual(a.contentInsetTop, 90)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "a1"))).minY, 90)
        XCTAssertEqual(a.contentSize.height, 90 + 30 * 40 + 10)
        XCTAssertEqual(b.contentSize.height, 30 * 40)
    }

    func testScrollerInsetsShortenOnlyTheirKnobTrack() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a")?.renderObject as? ScrollLayer)
        let b = try XCTUnwrap(view.scrollElement(id: "b")?.renderObject as? ScrollLayer)
        XCTAssertEqual(a.scrollerInsets.top, 50)
        XCTAssertEqual(a.scrollerInsets.bottom, 10)
        XCTAssertEqual(b.scrollerInsets.top, 0)
        view.scrollerInsets = NSEdgeInsets(top: 7, left: 0, bottom: 3, right: 0)
        XCTAssertEqual(a.scrollerInsets.top, 50)
        XCTAssertEqual(b.scrollerInsets.top, 7)
        view.runtime.set("inset", .int(80))
        view.updateNow()
        XCTAssertEqual(a.scrollerInsets.top, 80)
    }

    func testHostScrollInsetsStillReachTheFirstScrollWithoutItsOwn() throws {
        let view = try makeView("""
        state rows = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
        ScrollView { List(spacing: 0) { for r in rows key r { Rect().frame(height: 40).fillWidth().id("r\\(r)") } } }.fillWidth().fillHeight().id("only")
        """)
        view.setScrollInsets(top: 30, bottom: 20)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(scroll.contentInsetTop, 30)
        XCTAssertEqual(scroll.contentInsetBottom, 20)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "r1"))).minY, 30)
        let own = try twoScrollView()
        own.setScrollInsets(top: 5, bottom: 5)
        XCTAssertEqual(try XCTUnwrap(own.firstScroll()).contentInsetTop, 50)
        XCTAssertEqual(try XCTUnwrap(own.firstScroll()).contentInsetBottom, 10)
    }

    func testSharedScrollInsetsDoNotTouchTheStyleOfOtherScrolls() throws {
        let view = try twoScrollView()
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        view.setScrollInsets(top: 12, bottom: 4)
        XCTAssertEqual(b.contentInsetTop, 0)
    }

    func testHeldPositionsAreKeptPerScrollView() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        let anchorA = try XCTUnwrap(view.scrollPosition(of: a))
        let anchorB = try XCTUnwrap(view.scrollPosition(of: b))
        XCTAssertEqual(view.scrollPosition(id: "b"), anchorB)
        XCTAssertNotEqual(anchorA.key, anchorB.key)
        view.setScrollPosition(anchorA, in: a, updateImmediately: false)
        view.setScrollPosition(anchorB, inScrollWithID: "b", updateImmediately: false)
        view.runtime.set("rowsA", rows(-9...30))
        view.runtime.set("rowsB", rows(91...130))
        view.updateNow()
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "a1"))).minY, 50, accuracy: 0.5)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "b101"))).minY, 0, accuracy: 0.5)
        XCTAssertEqual(a.scrollOffset.y, 10 * 40, accuracy: 0.5)
        XCTAssertEqual(b.scrollOffset.y, 10 * 40, accuracy: 0.5)
    }

    func testWithoutAHoldRowsMergedAboveTheTopPushTheViewportDown() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        view.runtime.set("rowsA", rows(-9...30))
        view.updateNow()
        XCTAssertEqual(a.scrollOffset.y, 0, accuracy: 0.5)
    }

    func testAProgrammaticScrollReleasesOnlyTheHoldOfItsScrollView() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition(of: a)), in: a, updateImmediately: false)
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition(of: b)), in: b, updateImmediately: false)
        view.scroll(a, toOffset: 0, animated: false)
        view.runtime.set("rowsA", rows(-9...30))
        view.runtime.set("rowsB", rows(91...130))
        view.updateNow()
        XCTAssertEqual(a.scrollOffset.y, 0, accuracy: 0.5)
        XCTAssertEqual(b.scrollOffset.y, 10 * 40, accuracy: 0.5)
    }

    func testAUserScrollReleasesOnlyTheHoldOfItsScrollView() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition(of: a)), in: a, updateImmediately: false)
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition(of: b)), in: b, updateImmediately: false)
        view.scrollByUser(a, by: 0)
        view.scrollByUser(a, by: 5)
        view.scrollByUser(a, by: -5)
        view.runtime.set("rowsA", rows(-9...30))
        view.runtime.set("rowsB", rows(91...130))
        view.updateNow()
        XCTAssertEqual(a.scrollOffset.y, 0, accuracy: 0.5)
        XCTAssertEqual(b.scrollOffset.y, 10 * 40, accuracy: 0.5)
        view.setScrollPosition(nil, in: b)
        view.scroll(b, toOffset: 0, animated: false)
        view.runtime.set("rowsB", rows(81...130))
        view.updateNow()
        XCTAssertEqual(b.scrollOffset.y, 0, accuracy: 0.5)
    }

    func testAHoldOnOneScrollViewLeavesTheFastPathsOfTheOtherOpen() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let b = try XCTUnwrap(view.scrollElement(id: "b"))
        XCTAssertFalse(view.heldBlocksFastPath(a))
        XCTAssertFalse(view.heldBlocksFastPath(b))
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition(of: b)), in: b, updateImmediately: false)
        XCTAssertTrue(view.heldBlocksFastPath(b))
        XCTAssertFalse(view.heldBlocksFastPath(a))
        view.setScrollPosition(nil, in: b)
        XCTAssertFalse(view.heldBlocksFastPath(b))
        view.setScrollPosition(try XCTUnwrap(view.scrollPosition()), updateImmediately: false)
        XCTAssertTrue(view.heldBlocksFastPath(a))
    }

    func testScrollElementSkipsUnchosenFitsAlternativesAndRemembersMisses() throws {
        let view = try makeView("""
        state wide = true
        ViewThatFits {
            ScrollView { List(spacing: 0) { for r in [1, 2, 3] key r { Rect().frame(height: 40).fillWidth() } } }.frame(width: 100).id("wideScroll")
            ScrollView { List(spacing: 0) { for r in [1, 2, 3] key r { Rect().frame(height: 40).fillWidth() } } }.frame(width: 80).id("narrowScroll")
        }.fillWidth().fillHeight()
        """)
        XCTAssertNil(view.scrollElement(id: "nothing"))
        XCTAssertNil(view.scrollElement(id: "nothing"))
        XCTAssertNotNil(view.scrollElement(id: "wideScroll"))
        XCTAssertNil(view.scrollElement(id: "narrowScroll"))
    }

    func testTheLegacyHoldStillAnchorsTheFirstScrollView() throws {
        let view = try twoScrollView()
        let a = try XCTUnwrap(view.scrollElement(id: "a"))
        let anchor = try XCTUnwrap(view.scrollPosition())
        XCTAssertEqual(anchor, view.scrollPosition(of: a))
        view.setScrollPosition(anchor, updateImmediately: false)
        view.runtime.set("rowsA", rows(-9...30))
        view.updateNow()
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "a1"))).minY, 50, accuracy: 0.5)
        XCTAssertEqual(a.scrollOffset.y, 10 * 40, accuracy: 0.5)
    }
}
