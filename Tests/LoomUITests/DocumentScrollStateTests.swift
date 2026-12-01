import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class DocumentScrollStateTests: XCTestCase {
    func make(_ source: String, width: CGFloat = 400, height: CGFloat = 600) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.updateNow()
        return view
    }

    func slot(_ view: LoomView, _ name: String) -> Value {
        view.runtime.value(of: name) ?? .null
    }

    func field(_ view: LoomView, _ name: String, _ key: String) -> Double? {
        guard case let .record(r) = slot(view, name) else { return nil }
        return r[key]?.asDouble
    }

    let header = """
    state y = 0
    state rows = map(range(60), i => ["id": i + 1])
    func p(v) = clamp(v / 140, 0, 1)
    VStack(spacing: 0) {
        Rect().frame(height: 200 - 144 * p(y)).fillWidth().id("header")
        ScrollView(offset: $y) {
            List { for r in rows key r.id { Text("Row \\(r.id)").frame(height: 40).fillWidth().id("r-\\(r.id)") } }
        }.grow().id("s")
    }
    """

    func testOffsetBindingFollowsScrollInTheSameUpdate() throws {
        let view = try make(header)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        let headerElement = try XCTUnwrap(view.element(id: "header"))
        XCTAssertEqual(slot(view, "y").asDouble, 0)
        XCTAssertEqual(headerElement.frame.height, 200)
        view.scroll(scroll, toOffset: 70, animated: false)
        XCTAssertEqual(slot(view, "y").asDouble, 70)
        XCTAssertEqual(view.element(id: "header")?.frame.height, 128)
        view.scroll(scroll, toOffset: 500, animated: false)
        XCTAssertEqual(view.element(id: "header")?.frame.height, 56)
    }

    func testDocumentsWithoutBindingsPublishNothing() throws {
        let view = try make("""
        state y = 0
        ScrollView { VStack { for i in range(40) { Text("\\(i)").frame(height: 40) } } }.id("s")
        """)
        XCTAssertFalse(view.runtime.hasGeometryBindings)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        view.scroll(scroll, toOffset: 120, animated: false)
        XCTAssertEqual(slot(view, "y").asDouble, 0)
        XCTAssertTrue(view.runtime.geometryTargets.isEmpty)
    }

    func testOffsetNeedsABinding() {
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView(offset: 3) { Text(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").geometry(3)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").scrollBinding(0)"))
    }

    func testGeometryPicksColumnsInTheFirstRender() throws {
        let source = """
        state items = map(range(300), i => ["id": i + 1])
        state size = ["width": 0, "height": 0]
        func columns(w) = w >= 800 ? 5 : (w >= 500 ? 4 : 3)
        ScrollView {
            LazyGrid(columns: columns(size.width), spacing: 2, rowSpacing: 2) {
                for it in items key it.id { Rect().frame(width: "100%").aspect(1).id("t-\\(it.id)") }
            }.fillWidth()
        }.geometry($size).id("s")
        """
        for (width, columns) in [(400.0, 3), (600.0, 4), (900.0, 5)] {
            let view = try make(source, width: CGFloat(width))
            let first = try XCTUnwrap(view.element(id: "t-1"))
            let lastInRow = try XCTUnwrap(view.element(id: "t-\(columns)"))
            let next = try XCTUnwrap(view.element(id: "t-\(columns + 1)"))
            XCTAssertEqual(lastInRow.frame.minY, first.frame.minY, "width \(width)")
            XCTAssertGreaterThan(next.frame.minY, first.frame.minY, "width \(width)")
            XCTAssertNil(view.element(id: "t-300"), "width \(width) stays lazy")
            XCTAssertEqual(field(view, "size", "width"), width)
        }
    }

    func testGeometryFollowsResize() throws {
        let view = try make("""
        state size = ["width": 0, "height": 0]
        VStack { Text(size.width >= 500 ? "wide" : "narrow").id("label") }.fillWidth().fillHeight().geometry($size)
        """)
        XCTAssertEqual(view.element(id: "label")?.style.text, "narrow")
        view.setFrameSize(NSSize(width: 700, height: 600))
        view.updateNow()
        XCTAssertEqual(view.element(id: "label")?.style.text, "wide")
    }

    func testGeometryThatOscillatesSettles() throws {
        let view = try make("""
        state size = ["width": 0, "height": 0]
        HStack {
            Rect().frame(width: size.width == 100 ? 200 : 100, height: 10).geometry($size)
            Spacer()
        }
        """)
        for _ in 0..<3 {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            view.updateNow()
        }
        XCTAssertFalse(view.publishGeometry(guardsOscillation: true))
        XCTAssertFalse(view.runtime.hasPendingChanges)
    }

    func testScrollGeometryReportsDistanceFromBottom() throws {
        let view = try make("""
        state g = ["fromBottom": 0]
        ScrollView(anchor: .bottom) {
            List { for i in range(100) key i { Text("Row \\(i)").frame(height: 30).id("r-\\(i)") } }
        }.geometry($g).id("s")
        """)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        XCTAssertEqual(field(view, "g", "fromBottom"), 0)
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 300, animated: false)
        XCTAssertEqual(field(view, "g", "fromBottom"), 300)
        XCTAssertEqual(field(view, "g", "contentHeight"), 3000)
    }

    func testGeometryInLazyRowsRealisedLater() throws {
        let view = try make("""
        state rows = map(range(200), i => ["id": i + 1])
        state last = ["width": 0, "height": 0]
        ScrollView {
            List { for r in rows key r.id { Text("Row \\(r.id)").frame(height: 30 + (r.id == 150 ? 20 : 0)).fillWidth().geometry($last).id("r-\\(r.id)") } }
        }.id("s")
        """)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        XCTAssertEqual(field(view, "last", "height"), 30)
        view.scroll(scroll, toOffset: 149 * 30, animated: false)
        view.updateNow()
        XCTAssertNotNil(view.element(id: "r-150"))
        XCTAssertGreaterThan(view.runtime.geometryTargets.count, 1)
        XCTAssertTrue(view.runtime.geometryTargets.contains { $0.element === view.element(id: "r-150") })
    }

    func testOnChangeRunsWhenTheOffsetMoves() throws {
        let view = try make("""
        state y = 0
        state seen = []
        ScrollView(offset: $y) { VStack { for i in range(40) { Text("\\(i)").frame(height: 40) } } }.onChange { seen.append(newValue) }.id("s")
        """)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        view.scroll(scroll, toOffset: 120, animated: false)
        view.scroll(scroll, toOffset: 120, animated: false)
        view.scroll(scroll, toOffset: 200, animated: false)
        view.updateNow()
        XCTAssertEqual(slot(view, "seen"), .list([.int(120), .int(200)]))
    }
}
