import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TooltipTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, rows: Int = 40) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("rows", .list((1...rows).map { .int($0) }))
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private static let stack = """
    state rows = []
    state hide = 0
    ScrollView {
        VStack(spacing: 0) {
            for r in rows key r { Text("\\(r)").frame(height: 50).fillWidth().hidden(r == hide).tooltip("row \\(r)") }
        }
    }
    """

    private static let list = """
    state rows = []
    state hide = 0
    ScrollView {
        List(spacing: 0) {
            for r in rows key r { Text("\\(r)").frame(height: 50).fillWidth().hidden(r == hide).tooltip("row \\(r)") }
        }
    }
    """

    private func region(_ view: LoomView, _ text: String) -> CGRect? {
        view.tooltipRegions.first { $0.text == text }?.rect
    }

    func testDocumentsWithoutTooltipsRegisterNothing() throws {
        let view = try makeView("state rows = []\nVStack { for r in rows key r { Text(\"\\(r)\") } }")
        XCTAssertFalse(view.hasTooltips)
        XCTAssertTrue(view.tooltipRegions.isEmpty)
    }

    func testTooltipAndHelpSurviveTheBinaryRoundTrip() throws {
        for source in ["Text(\"a\").tooltip(\"x\")", "Text(\"a\").help(\"x\")"] {
            let decoded = try Document(data: try LoomCompiler.compile(source).encoded())
            XCTAssertTrue(decoded.nodes.contains { $0.prop(.tooltip) != nil }, source)
        }
    }

    func testReplacingDocumentRefreshesTooltipRegions() throws {
        let view = try makeView(Self.stack)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        XCTAssertNotNil(region(view, "row 1"))

        view.update(context: context, document: try LoomCompiler.compile("Text(\"plain\")"))
        view.updateNow()
        XCTAssertFalse(view.hasTooltips)
        XCTAssertTrue(view.tooltipRegions.isEmpty)

        view.update(context: context, document: try LoomCompiler.compile("Text(\"new\").tooltip(\"new help\")"))
        view.updateNow()
        XCTAssertTrue(view.hasTooltips)
        XCTAssertNotNil(region(view, "new help"))
    }

    func testRegionsCoverOnlyTheVisibleRows() throws {
        for source in [Self.stack, Self.list] {
            let view = try makeView(source)
            XCTAssertTrue(view.hasTooltips)
            XCTAssertEqual(region(view, "row 3"), CGRect(x: 0, y: 100, width: 300, height: 50))
            XCTAssertNil(region(view, "row 20"))
            XCTAssertTrue(view.tooltipRegions.allSatisfy { view.bounds.contains($0.rect) })
            XCTAssertEqual(view.tooltipRegions.count, 8)
        }
    }

    func testRegionFollowsAScrolledKeyedChild() throws {
        for source in [Self.stack, Self.list] {
            let view = try makeView(source)
            let scroll = try XCTUnwrap(view.firstScroll())
            view.scroll(scroll, by: 120)
            CATransaction.flush()
            XCTAssertEqual(region(view, "row 3"), CGRect(x: 0, y: 0, width: 300, height: 30))
            XCTAssertEqual(region(view, "row 4"), CGRect(x: 0, y: 30, width: 300, height: 50))
            XCTAssertNil(region(view, "row 2"))
            XCTAssertNotNil(region(view, "row 10"))
        }
    }

    func testCoveredNativeScrollMovesTooltipRegionsWithoutRenderingRows() throws {
        let view = try makeView(Self.list, rows: 10_000)
        view.hostedViewsFollowScroll = true
        view.updatesNativeContentOnScroll = false
        view.renderMargins = (100, 250)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 120)
        let deadline = Date().addingTimeInterval(5)
        while view.hasPendingPrefetch && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertFalse(view.hasPendingPrefetch)
        let renders = view.renderer.renders
        let previous = try XCTUnwrap(region(view, "row 4"))

        view.scroll(scroll, by: 1)

        XCTAssertEqual(view.renderer.renders, renders)
        XCTAssertEqual(region(view, "row 4"), previous.offsetBy(dx: 0, dy: -1))
    }

    func testRegionsFollowRemovalAndHiding() throws {
        for source in [Self.stack, Self.list] {
            let view = try makeView(source)
            view.runtime.set("hide", .int(2))
            view.updateNow()
            XCTAssertNil(region(view, "row 2"))
            view.runtime.set("rows", .list([1, 3].map { .int($0) }))
            view.updateNow()
            XCTAssertEqual(view.tooltipRegions.map(\.text).sorted(), ["row 1", "row 3"])
            view.runtime.set("rows", .list([]))
            view.updateNow()
            XCTAssertTrue(view.tooltipRegions.isEmpty)
        }
    }

    func testSparseTooltipCountFollowsRowLifetimeAndTextChanges() throws {
        let source = Self.list.replacingOccurrences(of: #".tooltip("row \(r)")"#, with: #".tooltip(r == active ? "active" : "")"#)
        let view = try makeView("state active = 1\n" + source, rows: 1_000)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(view.runtime.realizedTooltipCount, 1)
        XCTAssertNotNil(region(view, "active"))
        view.scroll(scroll, by: 20_000)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        view.runtime.unrealize(list, row: 0)
        XCTAssertEqual(view.runtime.realizedTooltipCount, 0)
        XCTAssertTrue(view.tooltipRegions.isEmpty)
        view.scroll(scroll, by: -20_000)
        XCTAssertEqual(view.runtime.realizedTooltipCount, 1)
        view.runtime.set("active", .int(0))
        view.updateNow()
        XCTAssertEqual(view.runtime.realizedTooltipCount, 0)
        view.runtime.set("active", .int(2))
        view.updateNow()
        XCTAssertEqual(region(view, "active")?.minY, 50)
        XCTAssertEqual(view.runtime.realizedTooltipCount, 1)
    }

    func testOwnerAnswersWithTheRegionText() throws {
        let view = try makeView(Self.stack)
        let tag = try XCTUnwrap(view.tooltipTags.first)
        XCTAssertEqual(view.view(view, stringForToolTip: tag, point: .zero, userData: nil), "row 1")
        let tags = view.tooltipTags
        view.runtime.set("rows", .list((1...40).map { .int($0 == 1 ? 99 : $0) }))
        view.updateNow()
        XCTAssertEqual(view.tooltipTags.count, 8)
        XCTAssertTrue(view.tooltipRegions.contains { $0.text == "row 99" })
        XCTAssertEqual(view.tooltipTags, tags)
    }
}
