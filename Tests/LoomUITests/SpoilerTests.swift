import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SpoilerTests: XCTestCase {
    func render(_ source: String) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func text(_ view: LoomView) -> Element? {
        var out: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .text, out == nil { out = $0 } }
        return out
    }

    func click(_ view: LoomView, _ p: CGPoint) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
    }

    func testRichMarkdownAndSpansMarkSpoilers() throws {
        let r = LoomRichMarkdown.parse("code ||1234|| and \\|| a || lone")
        XCTAssertEqual(r.string, "code 1234 and || a || lone")
        XCTAssertEqual(r.spoilers, [NSRange(location: 5, length: 4)])
        let doc = try LoomCompiler.compile("Text { Span(\"a \"); Span(\"b\").spoiler(); Span(\"c\").spoiler().bold() }")
        let spans = doc.nodes.lazy.compactMap { $0.props.first { $0.key == .spans }?.value }.first
        guard case let .constant(list)? = spans else { return XCTFail("spans fold") }
        XCTAssertTrue(LoomSpans.hasSpoiler(list))
        XCTAssertEqual(LoomSpans.parse(list).spoilers, [NSRange(location: 2, length: 2)], "adjacent spoiler runs merge")
    }

    func testHiddenSpoilerHasDustAndClickRevealsIt() throws {
        let (view, window) = try render("VStack { Text(\"Your code is ||123456||, keep it\").markdown(.rich).padding(leading: 10, top: 10) }")
        let e = try XCTUnwrap(text(view))
        let box = try XCTUnwrap(e.textLayout as? TextBox)
        XCTAssertEqual(box.spoilers, [NSRange(location: 13, length: 6)])
        XCTAssertFalse(Flattener.isFlattenable(e), "spoiler text keeps its own layer")
        let layer = try XCTUnwrap(e.renderObject as? TextLayer)
        let dust = layer.sublayers?.compactMap { $0 as? CAEmitterLayer } ?? []
        XCTAssertEqual(dust.count, 1)
        let rect = box.spoilerRects()[0]
        XCTAssertEqual(rect.minY, box.origins[0].y - box.lineHeight + 2)
        XCTAssertEqual(dust[0].frame.minX, rect.minX + 10, accuracy: 0.01)
        XCTAssertEqual(dust[0].emitterCells?.first?.birthRate ?? 0, Float((rect.width - 4) * (rect.height - 4)) * 0.35, accuracy: 0.5)
        XCTAssertEqual(dust[0].speed, 0, "dust is frozen while the window is not key")
        let frame = view.frameInRoot(e)
        let inside = CGPoint(x: frame.minX + 10 + rect.midX, y: frame.minY + 10 + rect.midY)
        XCTAssertEqual(view.textCursor(at: inside), .pointingHand)
        click(view, CGPoint(x: frame.minX + 12, y: inside.y))
        XCTAssertFalse(layer.revealed, "a click outside the spoiler keeps it hidden")
        click(view, inside)
        XCTAssertTrue(layer.revealed)
        XCTAssertNil(view.spoiler(at: inside))
        XCTAssertEqual(layer.sublayers?.compactMap { $0 as? CAEmitterLayer }.first?.animation(forKey: "opacity")?.duration, 0.2)
        view.runtime.set("unused", .int(1))
        view.updateNow()
        XCTAssertTrue(layer.revealed, "an update with the same text keeps it revealed")
        _ = window
    }

    func testDisabledSpoilerTextPassesClicksToItsRow() throws {
        let (view, window) = try render("state taps = 0\nVStack { HStack { Text(\"Your code is ||123456||, keep it\").markdown(.rich).disabled(true) }.padding(10).onTap { taps = taps + 1 } }")
        let e = try XCTUnwrap(text(view))
        let box = try XCTUnwrap(e.textLayout as? TextBox)
        let layer = try XCTUnwrap(e.renderObject as? TextLayer)
        let rect = box.spoilerRects()[0]
        let frame = view.frameInRoot(e)
        let inside = CGPoint(x: frame.minX + rect.midX, y: frame.minY + rect.midY)
        XCTAssertNil(view.spoiler(at: inside))
        XCTAssertNotEqual(view.textCursor(at: inside), .pointingHand)
        click(view, inside)
        XCTAssertFalse(layer.revealed, "a disabled text keeps its spoilers hidden")
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1), "the click reaches the row")
        _ = window
    }

    func testRendererFreezesAndThawsDustWithKeyState() throws {
        let (view, window) = try render("VStack { Text(\"a ||b c d e|| f\").markdown(.rich) }")
        let layer = try XCTUnwrap(text(view)?.renderObject as? TextLayer)
        let dust = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAEmitterLayer }.first)
        view.renderer.dustFrozen = false
        XCTAssertEqual(dust.speed, 1)
        view.renderer.dustFrozen = true
        XCTAssertEqual(dust.speed, 0)
        _ = window
    }

    func testShimmerMaskMatchesTextViewShimmer() throws {
        let (view, window) = try render("state on = true\nVStack { Text(\"Thinking\").mask(on ? \"shimmer\" : \"\") }")
        let e = try XCTUnwrap(text(view))
        XCTAssertFalse(Flattener.isFlattenable(e))
        let layer = try XCTUnwrap(e.renderObject as? TextLayer)
        let mask = try XCTUnwrap(layer.mask as? CAGradientLayer)
        XCTAssertEqual(mask.frame, layer.bounds.insetBy(dx: -2, dy: -3))
        XCTAssertEqual(mask.locations, [0, 0.15, 0.3])
        let a = try XCTUnwrap(mask.animation(forKey: "textShimmer") as? CABasicAnimation)
        XCTAssertEqual(a.keyPath, "locations")
        XCTAssertEqual(a.duration, 1.6)
        XCTAssertEqual(a.repeatCount, .infinity)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.mask)
        _ = window
    }

    func testSpoilerViewIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let (view, window) = try render("VStack { Text(\"a ||b|| c\").markdown(.rich) }")
            weakView = view
            weakLayer = text(view)?.renderObject as? CALayer
            let e = try XCTUnwrap(text(view))
            let rect = (e.textLayout as! TextBox).spoilerRects()[0]
            let frame = view.frameInRoot(e)
            click(view, CGPoint(x: frame.minX + rect.midX, y: frame.minY + rect.midY))
            window.contentView = nil
            window.close()
        }
        let end = Date().addingTimeInterval(0.5)
        while Date() < end, weakView != nil || weakLayer != nil { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView)
        XCTAssertNil(weakLayer)
    }
}
