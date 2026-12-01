import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ChatHistoryArrivalSlideTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func row(_ k: Int, _ h: Double = 50) -> Value {
        .record(["k": .int(k), "h": .double(h)])
    }

    private func make() throws -> (LoomView, Element, ScrollLayer) {
        let doc = try LoomCompiler.compile("""
        state rows = []
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for row in rows key row.k { Rect().fill("#3366cc").frame(height: row.h).fillWidth().id("m\\(row.k)") }
            }
        }.fillWidth().fillHeight()
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.structuralAnimation = 0.2
        view.runtime.rowHeightHint = { _, item in
            guard case let .record(r) = item, let h = r["h"]?.asDouble else { return nil }
            return CGFloat(h)
        }
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("rows", .list((1...40).map { row($0) }))
        view.updateNow()
        window.orderFrontRegardless()
        CATransaction.flush()
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        return (view, scroll, layer)
    }

    private func residualShift(_ layer: ScrollLayer) -> CGFloat {
        var total: CGFloat = 0
        for key in layer.content.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.residualPrefix) {
            guard let a = layer.content.animation(forKey: key) as? CABasicAnimation, let from = (a.fromValue as? NSValue)?.pointValue.y else { continue }
            total += from
        }
        return total
    }

    func testAHeldArrivalThenAnAnimatedScrollToTheNewBottomStartsWhereTheHistoryWas() throws {
        let (view, scroll, layer) = try make()
        let before = scroll.scrollOffset.y
        XCTAssertEqual(before, scroll.maxScrollOffset, accuracy: 0.5)
        let held = try XCTUnwrap(view.scrollPosition())
        CATransaction.begin()
        view.setScrollPosition(held, updateImmediately: false)
        let structural = view.structuralAnimation
        view.structuralAnimation = 0
        XCTAssertTrue(view.runtime.applyListOps("rows", [.insert(at: 40, record: row(41, 70))]))
        view.updateNow()
        view.structuralAnimation = structural
        view.setScrollPosition(nil)
        let heldOffset = scroll.scrollOffset.y
        let target = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: target, animated: true, duration: 0.2, timingFunction: CAMediaTimingFunction(name: .easeOut))
        CATransaction.commit()
        XCTAssertEqual(heldOffset, before, accuracy: 0.5, "the arrival is held below the viewport")
        XCTAssertEqual(scroll.scrollOffset.y, target, accuracy: 0.5)
        XCTAssertEqual(residualShift(layer), 70, accuracy: 0.5, "the content slides from where it was shown")
        for _ in 0..<3 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            view.updateNow()
            CATransaction.flush()
        }
        XCTAssertGreaterThan(residualShift(layer), 1, "a later frame keeps the slide")
    }
}
