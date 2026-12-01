import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTools
@_spi(LoomTools) @testable import LoomUI

final class ViewThatFitsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func make(_ source: String, width: CGFloat, height: CGFloat) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: width, height: height))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func ids(_ view: LoomView, prefix: String) -> [String] {
        var out: [String] = []
        view.runtime.root.forEachDescendant { if $0.style.id.hasPrefix(prefix) { out.append($0.style.id) } }
        return out
    }

    private let buttons = """
    state picked = ""
    ViewThatFits {
        HStack(spacing: 0) {
            Button("Wide") { picked = "wide" }.frame(width: 300, height: 40).id("tile")
            Rect().frame(width: 300, height: 40).id("only-wide")
        }
        VStack(spacing: 0) {
            Button("Narrow") { picked = "narrow" }.frame(width: 200, height: 40).id("tile")
        }
    }
    """

    func testUnchosenAlternativesAreNotFoundHitOrListed() throws {
        let view = try make(buttons, width: 400, height: 300)
        XCTAssertNil(view.element(id: "only-wide"))
        let tile = try XCTUnwrap(view.element(id: "tile"))
        XCTAssertEqual(tile.frame.size, CGSize(width: 200, height: 40))
        let found = try XCTUnwrap(view.findTappable("tile"))
        XCTAssertTrue(found === tile)
        XCTAssertTrue(view.elements(where: { $0.style.id == "only-wide" }).isEmpty)
        XCTAssertFalse(view.agentTree(limit: 100).contains { ($0["id"] as? String) == "only-wide" })
        let hit = view.hit(view.runtime.root, CGPoint(x: 100, y: 20)) { $0.style.onTap != nil }
        XCTAssertTrue(hit?.0 === tile)
        XCTAssertNil(view.hit(view.runtime.root, CGPoint(x: 250, y: 20)) { $0.style.onTap != nil })
        var unchosen: [Element] = []
        view.runtime.root.forEachDescendant { if $0.style.id == "only-wide" { unchosen.append($0) } }
        XCTAssertEqual(unchosen.count, 1)
        XCTAssertTrue(unchosen[0].isInactiveAlternative)
        XCTAssertFalse(tile.isInactiveAlternative)
    }

    func testWideViewChoosesTheFirstAlternative() throws {
        let view = try make(buttons, width: 700, height: 300)
        XCTAssertNotNil(view.element(id: "only-wide"))
        XCTAssertEqual(view.element(id: "tile")?.frame.size, CGSize(width: 300, height: 40))
    }

    func testDeveloperLookupSkipsUnchosenAlternatives() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try buttons.write(to: dir.appendingPathComponent("fits.loom"), atomically: true, encoding: .utf8)
        try """
        test "the narrow alternative is the only one" {
            expect(!element("only-wide").exists)
            expect(element("tile").frame.width == 200)
            tap("tile")
            expect(state("picked") == "narrow")
        }
        """.write(to: dir.appendingPathComponent("fits.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(dir.appendingPathComponent("fits.test.loom"))
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertEqual(report.passed, 1)
    }

    private func grid(scrollInside: Bool) -> String {
        let alternative = { (cols: Int, width: Int) -> String in
            let grid = "LazyGrid(columns: \(cols), spacing: 2, rowSpacing: 2) { for it in items key it.id { Rect().fill(.accent).frame(width: \"100%\").aspect(1).id(\"tile-\(cols)-\\(it.id)\") } }.fillWidth()"
            let body = scrollInside ? "ScrollView { \(grid) }.grow()" : grid
            return width > 0 ? "\(body).frame(minWidth: \(width), maxWidth: \"infinity\")" : body
        }
        let fits = "ViewThatFits { \(alternative(5, 800)); \(alternative(4, 500)); \(alternative(3, 0)) }"
        let content = scrollInside ? fits : "ScrollView { \(fits).fillWidth() }.grow()"
        return """
        state items = map(range(300), i => ["id": i + 1])
        VStack(spacing: 0) {
            \(content)
            Rect().frame(height: 44).fillWidth().id("bar")
        }
        """
    }

    func testScrollInsideAnAlternativeStaysLazyAndLeavesRoomBelow() throws {
        let view = try make(grid(scrollInside: true), width: 400, height: 700)
        let tiles = ids(view, prefix: "tile-3-")
        XCTAssertFalse(tiles.isEmpty)
        XCTAssertLessThan(tiles.count, 100)
        XCTAssertTrue(ids(view, prefix: "tile-4-").isEmpty)
        XCTAssertTrue(ids(view, prefix: "tile-5-").isEmpty)
        let bar = try XCTUnwrap(view.element(id: "bar"))
        XCTAssertEqual(view.absoluteFrame(bar).maxY, 700, accuracy: 0.5)
    }

    func testUnchosenLazyGridsRealiseNoCells() throws {
        let view = try make(grid(scrollInside: false), width: 900, height: 700)
        let tiles = ids(view, prefix: "tile-5-")
        XCTAssertFalse(tiles.isEmpty)
        XCTAssertLessThan(tiles.count, 150)
        XCTAssertTrue(ids(view, prefix: "tile-4-").isEmpty)
        XCTAssertTrue(ids(view, prefix: "tile-3-").isEmpty)
        let first = try XCTUnwrap(view.element(id: "tile-5-1"))
        XCTAssertEqual(first.frame.width, first.frame.height, accuracy: 0.5)
        XCTAssertEqual(first.frame.width, (900 - 8) / 5, accuracy: 0.5)
    }

    func testGrowOnViewThatFitsBoundsAnOverflowingAlternative() throws {
        let view = try make("""
        state items = map(range(200), i => ["id": i + 1])
        VStack(spacing: 0) {
            ViewThatFits {
                ScrollView { List { for it in items key it.id { Text("Row \\(it.id)").frame(height: 30).id("r-\\(it.id)") } } }.frame(minWidth: 900)
                ScrollView { List { for it in items key it.id { Text("Row \\(it.id)").frame(height: 30).id("n-\\(it.id)") } } }.id("narrow")
            }.grow()
            Rect().frame(height: 44).fillWidth().id("bar")
        }
        """, width: 400, height: 600)
        let narrow = try XCTUnwrap(view.element(id: "narrow"))
        XCTAssertEqual(narrow.frame.height, 556, accuracy: 0.5)
        XCTAssertNil(view.element(id: "n-200"))
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "bar"))).minY, 556, accuracy: 0.5)
    }

    func testFixedContentKeepsItsHeightInAFiniteContainer() throws {
        let view = try make("""
        VStack(spacing: 0) {
            ViewThatFits {
                HStack(spacing: 16) { Rect().frame(width: 500, height: 30).id("wide") }
                VStack(spacing: 12) { Rect().frame(width: 200, height: 30); Rect().frame(width: 200, height: 30).id("narrow") }.id("column")
            }.frame(height: 300)
            Spacer()
        }
        """, width: 400, height: 600)
        XCTAssertNil(view.element(id: "wide"))
        let column = try XCTUnwrap(view.element(id: "column"))
        XCTAssertEqual(column.frame.height, 72, accuracy: 0.5)
    }
}
