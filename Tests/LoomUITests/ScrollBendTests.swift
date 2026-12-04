import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollBendTests: XCTestCase {
    func testUnavailableGlassTemplatesLeaveTheScrollContentFlat() {
        let available = LoomGlassTemplates.available
        LoomGlassTemplates.available = false
        defer { LoomGlassTemplates.available = available }
        let scroll = ScrollLayer()
        scroll.bendsBottom = true
        XCTAssertTrue(scroll.content.superlayer === scroll)
        XCTAssertTrue(ScrollLayer.holding(scroll.content) === scroll)
    }

    func testBendingKeepsTheScrollContentAttached() throws {
        try XCTSkipIf(LoomLensRuntime.portalType == nil, "Scroll bending needs a supported portal layer")
        let source = """
        state bent = true
        ScrollView {
            VStack(spacing: 0) {
                for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }
        }.bendsBottom(bent)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertTrue(layer.bendsBottom)
        XCTAssertFalse(layer.content.superlayer === layer)
        XCTAssertTrue(ScrollLayer.holding(layer.content) === layer)
        view.runtime.set("bent", .bool(false))
        view.updateNow()
        XCTAssertTrue(layer.content.superlayer === layer)
        XCTAssertTrue(ScrollLayer.holding(layer.content) === layer)
    }
}
