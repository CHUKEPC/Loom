import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollObserverFlushTests: XCTestCase {
    private func make(coalesces: Bool) throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile(#"""
        state ids = range(0, 200)
        state pinned = false
        ZStack(alignment: .topLeading) {
            ScrollView {
                List(spacing: 0) {
                    for i in ids key i {
                        Rect().frame(height: 40).fillWidth().id("row_\(i)")
                    }
                }.fillWidth()
            }.fillWidth().fillHeight().id("feed")
            if pinned {
                Rect().frame(width: 36, height: 36).id("pinned")
            }
        }.fillWidth().fillHeight()
        """#).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        view.structuralAnimation = 0
        view.coalescesListScrollUpdates = coalesces
        view.updateNow()
        return view
    }

    private func verifyFlushesInsideTheObserver(coalesces: Bool) throws {
        let view = try make(coalesces: coalesces)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertNil(view.element(id: "pinned"))
        var fired = 0
        _ = view.addScrollObserver { element in
            fired += 1
            view.runtime.set("pinned", .bool(element.scrollOffset.y > 100))
            view.updateNow()
        }
        view.scroll(scroll, toOffset: 50, animated: false)
        XCTAssertNil(view.element(id: "pinned"))
        view.scroll(scroll, toOffset: 400, animated: false)
        XCTAssertGreaterThan(fired, 0)
        XCTAssertNotNil(view.element(id: "pinned")?.renderObject)
        view.scroll(scroll, toOffset: 60, animated: false)
        XCTAssertNil(view.element(id: "pinned"))
    }

    func testAStateChangeFlushedInsideAScrollObserverIsRenderedBeforeTheScrollReturns() throws {
        try verifyFlushesInsideTheObserver(coalesces: true)
    }

    func testTheSameHoldsWithoutListScrollCoalescing() throws {
        try verifyFlushesInsideTheObserver(coalesces: false)
    }
}
