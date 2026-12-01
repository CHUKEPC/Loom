import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class StickyHeaderTests: XCTestCase {
    static let source = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                Rect().fill(item.c).frame(height: item.h).fillWidth().sticky(item.header)
            }
        }
    }
    """

    static func rows(sections: Int, fixed: Bool = false) -> Value {
        var out: [Value] = []
        for s in 0..<sections {
            out.append(.record(["id": .int(1_000_000 + s), "c": .string("#336699"), "h": .double(30), "header": fixed ? .string("fixed") : .bool(true)]))
            for r in 0..<5 { out.append(.record(["id": .int(s * 100 + r), "c": .string("#cccccc"), "h": .double(44), "header": .bool(false)])) }
        }
        return .list(out)
    }

    func make(_ items: Value, source: String = StickyHeaderTests.source) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.runtime.set("items", items)
        view.updateNow()
        return (view, window)
    }

    func list(_ view: LoomView) -> Element? {
        view.runtime.lazyForEaches.first
    }

    func scroll(_ view: LoomView, to y: CGFloat) {
        let s = view.firstScroll()!
        view.scroll(s, by: y - s.scrollOffset.y)
    }

    func headerLayer(_ view: LoomView, row: Int) -> CALayer? {
        guard let fe = list(view), let r = fe.lazyRows?[row] else { return nil }
        return r.children.first?.renderObject as? CALayer
    }

    func testStickyIndexAndPinning() throws {
        let (view, window) = try make(Self.rows(sections: 12))
        defer { window.close() }
        let fe = try XCTUnwrap(list(view))
        XCTAssertEqual(fe.stickyRows, Array(stride(from: 0, to: 72, by: 6)))
        scroll(view, to: 100)
        let pinned = try XCTUnwrap(fe.pinnedRow)
        XCTAssertTrue(pinned.row === fe.lazyRows?[0])
        XCTAssertEqual(pinned.dy, 100)
        let l = try XCTUnwrap(headerLayer(view, row: 0))
        XCTAssertEqual(l.frame.minY, 100)
        XCTAssertEqual(l.zPosition, 1)
        scroll(view, to: 235)
        XCTAssertEqual(headerLayer(view, row: 0)?.frame.minY, 220, "pushed off by the next header")
        scroll(view, to: 260)
        XCTAssertTrue(fe.pinnedRow?.row === fe.lazyRows?[6])
        XCTAssertEqual(headerLayer(view, row: 6)?.frame.minY, 260)
        XCTAssertEqual(headerLayer(view, row: 0)?.zPosition ?? 0, 0)
        scroll(view, to: 0)
        XCTAssertNil(fe.pinnedRow)
        XCTAssertEqual(headerLayer(view, row: 0)?.frame.minY, 0)
    }

    func testFixedHeadersAreNotPushed() throws {
        let (view, window) = try make(Self.rows(sections: 12, fixed: true))
        defer { window.close() }
        scroll(view, to: 235)
        XCTAssertEqual(headerLayer(view, row: 0)?.frame.minY, 235)
    }

    func testFarHeaderIsRealisedAndKept() throws {
        let (view, window) = try make(Self.rows(sections: 2_000))
        defer { window.close() }
        let fe = try XCTUnwrap(list(view))
        scroll(view, to: fe.rowOffsets[9_000] + 120)
        scroll(view, to: fe.rowOffsets[9_000] + 120)
        let top = view.firstScroll()!.scrollOffset.y
        XCTAssertTrue(fe.pinnedRow?.row === fe.lazyRows?[9_000])
        let l = try XCTUnwrap(headerLayer(view, row: 9_000))
        XCTAssertEqual(l.frame.minY, top)
        XCTAssertNotNil(l.superlayer)
    }

    func testHitTestingFindsThePinnedHeader() throws {
        let (view, window) = try make(Self.rows(sections: 12))
        defer { window.close() }
        scroll(view, to: 100)
        let hit = view.hit(view.runtime.root, CGPoint(x: 10, y: 10), { $0.kind == .rect })
        XCTAssertTrue(hit?.0 === list(view)?.lazyRows?[0]?.children.first)
    }

    func testEditsPatchTheStickyIndex() throws {
        let (view, window) = try make(Self.rows(sections: 12))
        defer { window.close() }
        let fe = try XCTUnwrap(list(view))
        guard case var .list(items) = Self.rows(sections: 12) else { return XCTFail() }
        items.insert(.record(["id": .int(-1), "c": .string("#000000"), "h": .double(30), "header": .bool(true)]), at: 3)
        items.remove(at: 13)
        view.runtime.set("items", .list(items))
        view.updateNow()
        var expected: [Int] = []
        for (i, v) in items.enumerated() { if case let .record(r) = v, r["header"]?.isTruthy == true { expected.append(i) } }
        XCTAssertEqual(fe.stickyRows, expected)
    }

    func testAnimatedUpdateKeepsThePinnedHeader() throws {
        let (view, window) = try make(Self.rows(sections: 12))
        defer { window.close() }
        view.structuralAnimation = 0.2
        let fe = try XCTUnwrap(list(view))
        scroll(view, to: 100)
        guard case var .list(items) = Self.rows(sections: 12) else { return XCTFail() }
        items.insert(.record(["id": .int(-5), "c": .string("#000000"), "h": .double(44), "header": .bool(false)]), at: 4)
        view.runtime.set("items", .list(items))
        view.updateNow()
        XCTAssertTrue(fe.pinnedRow?.row === fe.lazyRows?[0])
        XCTAssertEqual(headerLayer(view, row: 0)?.frame.minY, view.firstScroll()!.scrollOffset.y)
        XCTAssertEqual(headerLayer(view, row: 0)?.zPosition, 1)
    }

    func testStickyInsideAConditionalBranch() throws {
        let source = """
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    if item.header {
                        Rect().fill(item.c).frame(height: item.h).fillWidth().sticky()
                    } else {
                        Rect().fill(item.c).frame(height: item.h).fillWidth()
                    }
                }
            }
        }
        """
        let (view, window) = try make(Self.rows(sections: 12), source: source)
        defer { window.close() }
        let fe = try XCTUnwrap(list(view))
        XCTAssertEqual(fe.stickyRows, Array(stride(from: 0, to: 72, by: 6)))
        scroll(view, to: 235)
        let row = try XCTUnwrap(fe.lazyRows?[0])
        let l = try XCTUnwrap(row.children.first?.children.first?.renderObject as? CALayer)
        XCTAssertEqual(l.frame.minY, 220)
        XCTAssertEqual(l.zPosition, 1)
    }
}
