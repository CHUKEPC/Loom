import AppKit
import XCTest
import LoomCore
import LoomCompiler
@testable import LoomUI

final class ReorderActivityTests: XCTestCase {
    private func view() throws -> LoomView {
        let source = """
        state rows = ["a", "b", "c"]
        VStack(spacing: 0) {
            for row in rows key row {
                Rect().frame(height: 40).fillWidth().background(.accent).id(row)
            }.onMove { emit("move", from, to) }
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app)
        view.updateNow()
        return view
    }

    func testIdlePendingCancelAndUnclaimedRelease() throws {
        let view = try view()
        XCTAssertFalse(view.isReordering)
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.isReordering)
        XCTAssertFalse(view.reorderMouseUp())
        XCTAssertFalse(view.isReordering)
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.isReordering)
        view.cancelReorder(revert: true)
        XCTAssertFalse(view.isReordering)
    }

    func testActiveAndLandingRemainOwnedUntilCompletion() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.isReordering)
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        XCTAssertTrue(view.reorderMouseUp())
        XCTAssertTrue(view.isReordering)
        XCTAssertTrue(view.reorder?.landing == true)
        view.cancelReorder(revert: false)
        XCTAssertFalse(view.isReordering)
    }

    func testRemovingActiveRowClearsActivity() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.isReordering)
        view.runtime.set("rows", .list([.string("z")]))
        view.updateNow()
        XCTAssertFalse(view.isReordering)
    }

    func testNativeLandingCompletionClearsActivity() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        XCTAssertTrue(view.reorderMouseUp())
        XCTAssertTrue(view.isReordering)
        let ended = expectation(description: "native landing completed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            CATransaction.flush()
            ended.fulfill()
        }
        wait(for: [ended], timeout: 3)
        XCTAssertFalse(view.isReordering)
    }
}
