import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RowHeightHintTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static func height(_ k: Int) -> Double {
        Double(30 + (k * 37) % 90)
    }

    private func rows(_ keys: ClosedRange<Int>) -> Value {
        .list(keys.map { .record(["k": .int($0), "h": .double(RowHeightHintTests.height($0))]) })
    }

    private func make(hint: Bool, keys: ClosedRange<Int>) throws -> LoomView {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for row in rows key row.k { Rect().fill("#3366cc").frame(height: row.h).fillWidth() }
            }
        }
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        if hint {
            view.runtime.rowHeightHint = { _, item in
                guard case let .record(r) = item, let h = r["h"]?.asDouble else { return nil }
                return CGFloat(h)
            }
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("rows", rows(keys))
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func exactOffsets(_ keys: ClosedRange<Int>) -> [CGFloat] {
        var y: CGFloat = 0
        return keys.map { k in
            defer { y += CGFloat(RowHeightHintTests.height(k)) }
            return y
        }
    }

    private func total(_ keys: ClosedRange<Int>) -> CGFloat {
        keys.reduce(0) { $0 + CGFloat(RowHeightHintTests.height($1)) }
    }

    func testHintedListKnowsEveryOffsetBeforeRealisingRows() throws {
        let view = try make(hint: true, keys: 1...400)
        let fe = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertLessThan(fe.children.count, 100)
        XCTAssertEqual(fe.rowOffsets, exactOffsets(1...400))
        XCTAssertEqual(scroll.contentSize.height, total(1...400))
        XCTAssertEqual(scroll.scrollOffset.y, total(1...400) - 400)
    }

    func testWithoutAHintUnrealisedRowsAreEstimated() throws {
        let view = try make(hint: false, keys: 1...400)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertNotEqual(scroll.contentSize.height, total(1...400))
    }

    func testScrollingUpThroughHintedRowsMovesByExactlyTheDelta() throws {
        let view = try make(hint: true, keys: 1...400)
        let scroll = try XCTUnwrap(view.firstScroll())
        let height = scroll.contentSize.height
        var expected = scroll.scrollOffset.y
        for _ in 0...Int(height / 45) + 1 {
            view.scroll(scroll, by: -45)
            CATransaction.flush()
            expected = max(0, expected - 45)
            XCTAssertEqual(scroll.scrollOffset.y, expected, accuracy: 0.001)
            XCTAssertEqual(scroll.contentSize.height, height)
        }
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testEditsHintTheRowsTheyAdd() throws {
        let view = try make(hint: true, keys: 101...400)
        let fe = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.runtime.set("rows", rows(1...400))
        view.updateNow()
        CATransaction.flush()
        XCTAssertEqual(fe.rowOffsets, exactOffsets(1...400))
        XCTAssertEqual(scroll.contentSize.height, total(1...400))
        view.runtime.set("rows", rows(1...401))
        view.updateNow()
        CATransaction.flush()
        XCTAssertEqual(fe.rowOffsets, exactOffsets(1...401))
        XCTAssertEqual(scroll.contentSize.height, total(1...401))
        XCTAssertEqual(scroll.scrollOffset.y, total(1...401) - 400)
    }
}
