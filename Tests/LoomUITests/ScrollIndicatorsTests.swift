import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollIndicatorsTests: XCTestCase {
    private var ignoredOcclusion = false

    override func setUp() {
        super.setUp()
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
    }

    override func tearDown() {
        LoomView.framesIgnoreOcclusion = ignoredOcclusion
        super.tearDown()
    }

    private func make(_ modifier: String) throws -> (LoomView, NSWindow) {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }
        }\(modifier)
        """
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func testIndicatorsAreOnByDefault() throws {
        let (view, window) = try make("")
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(scroll.style.scrollIndicators)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertTrue(layer.showsIndicator)
        XCTAssertTrue(layer.indicatorScrollable)
        view.layerScrollMotion.hover(at: CGPoint(x: 295, y: 50))
        XCTAssertTrue(layer.indicatorExpanded)
        XCTAssertTrue(view.layerScrollMotion.scrollerMouseDown(at: CGPoint(x: 295, y: 50)))
    }

    func testAHiddenIndicatorIsNeitherDrawnNorHit() throws {
        let (view, window) = try make(".scrollIndicators(false)")
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertFalse(scroll.style.scrollIndicators)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertFalse(layer.showsIndicator)
        XCTAssertFalse(layer.indicatorScrollable)
        view.layerScrollMotion.hover(at: CGPoint(x: 295, y: 50))
        XCTAssertFalse(layer.indicatorExpanded)
        XCTAssertFalse(view.layerScrollMotion.scrollerMouseDown(at: CGPoint(x: 295, y: 50)))
        layer.flashIndicator()
        layer.showIndicator()
        XCTAssertEqual(layer.indicator.opacity, 0)
        XCTAssertNil(layer.indicator.animation(forKey: "flash"))
        view.scroll(scroll, toOffset: 200, animated: false)
        XCTAssertEqual(layer.indicator.opacity, 0)
    }

    func testTheIndicatorFollowsAStateToggle() throws {
        let source = """
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }
        }.scrollIndicators(shown)
        """
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        window.contentView = view
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertTrue(layer.showsIndicator)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertFalse(layer.showsIndicator)
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        XCTAssertTrue(layer.showsIndicator)
    }
}
