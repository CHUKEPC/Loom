import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ResizeStateTests: XCTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    }

    private func renderedText(_ view: LoomView) -> String? {
        (view.element(id: "size")?.renderObject as? TextLayer)?.box?.key.text
    }

    private func drainMainQueue() {
        let drained = expectation(description: "Main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    func testWidthStateIsRenderedInOneResizePassAndRepeatedSizeHasNoPass() throws {
        let view = try makeView("""
        meta widthState = "viewportWidth"
        state viewportWidth = 300
        Text("Width \\(viewportWidth)").id("size")
        """)
        XCTAssertEqual(renderedText(view), "Width 300")
        let passes = view.runtime.stats.flushes
        let size = NSSize(width: 420.75, height: 400)

        view.setFrameSize(size)

        XCTAssertEqual(view.runtime.value(of: "viewportWidth"), .int(420))
        XCTAssertEqual(renderedText(view), "Width 420")
        drainMainQueue()
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)

        view.setFrameSize(size)

        drainMainQueue()
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }

    func testHeightStateIsRenderedInOneResizePass() throws {
        let view = try makeView("""
        meta heightState = "viewportHeight"
        state viewportHeight = 400
        Text("Height \\(viewportHeight)").id("size")
        """)
        XCTAssertEqual(renderedText(view), "Height 400")
        let passes = view.runtime.stats.flushes

        view.setFrameSize(NSSize(width: 300, height: 520.75))

        XCTAssertEqual(view.runtime.value(of: "viewportHeight"), .int(520))
        XCTAssertEqual(renderedText(view), "Height 520")
        drainMainQueue()
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }

    func testResizeWithoutMetaLeavesStateAloneAndOnlyLaysOutOnce() throws {
        let view = try makeView("""
        state width = 1
        state height = 2
        Text("Size \\(width) x \\(height)").id("size")
        """)
        let passes = view.runtime.stats.flushes

        view.setFrameSize(NSSize(width: 420, height: 520))

        drainMainQueue()
        XCTAssertEqual(view.runtime.value(of: "width"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "height"), .int(2))
        XCTAssertEqual(renderedText(view), "Size 1 x 2")
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }

    func testResizeUsesTheReplacementDocumentsSlotName() throws {
        let body = """
        state oldWidth = 300
        state newWidth = 300
        Text("Width \\(newWidth)").id("size")
        """
        let view = try makeView("meta widthState = \"oldWidth\"\n" + body)
        let replacement = try LoomCompiler.compile("meta widthState = \"newWidth\"\n" + body)
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: replacement)
        let passes = view.runtime.stats.flushes

        view.setFrameSize(NSSize(width: 420, height: 400))

        XCTAssertEqual(view.runtime.value(of: "oldWidth"), .int(300))
        XCTAssertEqual(view.runtime.value(of: "newWidth"), .int(420))
        XCTAssertEqual(renderedText(view), "Width 420")
        drainMainQueue()
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }

    func testResizeAppliesBreakpointInOnePassWithoutImplicitAnimation() throws {
        let view = try makeView("""
        meta widthState = "viewportWidth"
        state viewportWidth = 300
        VStack {
            if viewportWidth < 400 {
                Rect().fill(.accent).frame(width: 40, height: 20).id("compact")
            } else {
                Text("Wide").frame(width: 80, height: 20).id("wide")
            }
        }
        """)
        view.structuralAnimation = 0.2
        let compact = try XCTUnwrap(view.element(id: "compact")?.renderObject as? CALayer)
        XCTAssertNotNil(compact.superlayer)
        XCTAssertNil(view.element(id: "wide"))
        let passes = view.runtime.stats.flushes

        view.setFrameSize(NSSize(width: 420, height: 400))

        XCTAssertNil(view.element(id: "compact"))
        XCTAssertNil(compact.superlayer)
        XCTAssertTrue(compact.animationKeys()?.isEmpty ?? true)
        let wide = try XCTUnwrap(view.element(id: "wide")?.renderObject as? CALayer)
        XCTAssertNotNil(wide.superlayer)
        XCTAssertTrue(wide.animationKeys()?.isEmpty ?? true)
        drainMainQueue()
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }
}
