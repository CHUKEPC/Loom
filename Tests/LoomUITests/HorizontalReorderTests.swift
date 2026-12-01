import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HorizontalReorderTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    static let source = """
    state chips = [["id": "all", "fixed": true], ["id": "a", "fixed": false], ["id": "b", "fixed": false], ["id": "c", "fixed": false], ["id": "add", "fixed": true]]
    VStack {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                for chip in chips key chip.id {
                    Text(chip.id).frame(width: 60, height: 30).background(.accent).cornerRadius(15).id(chip.id).moveDisabled(chip.fixed)
                }.onMove { emit("move", from, to) }
            }
        }.frame(height: 30)
    }.background(.background)
    """

    private func makeView(width: CGFloat = 400) throws -> LoomView {
        let doc = try LoomCompiler.compile(HorizontalReorderTests.source)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: 100))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ type: NSEvent.EventType, _ p: NSPoint, in view: LoomView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func chip(_ view: LoomView, _ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

    private func center(_ view: LoomView, _ id: String) throws -> NSPoint {
        let r = view.rect(of: try chip(view, id))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private func keys(_ view: LoomView) throws -> [String] {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .forEach { found = $0 } }
        return try XCTUnwrap(found).children.map { $0.key.text }
    }

    private func lift(_ view: LoomView) -> LoomLiftView? { view.subviews.compactMap { $0 as? LoomLiftView }.first }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    func testAChipDragsAlongXWithAClearPlateAndNoGap() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let a = try chip(view, "a")
        let aRect = view.rect(of: a)
        let start = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 40), in: view))
        XCTAssertNil(lift(view), "moving across the strip doesn't start a horizontal drag")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 35, y: start.y), in: view))
        let lifted = try XCTUnwrap(lift(view))
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === lifted.content)
        XCTAssertNil(lifted.plate.backgroundColor, "a horizontal lift draws only the chip")
        let c = try center(view, "c")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x, y: start.y + 12), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "c", "a", "add"])
        XCTAssertEqual(lifted.plate.frame.minX, (aRect.minX + c.x - start.x).rounded())
        XCTAssertEqual(lifted.plate.frame.minY, aRect.minY, "the chip moves in x only")
        XCTAssertNotNil(lifted.plate.animation(forKey: "loom.reorder.follow"))
        XCTAssertNil(view.renderer.reorderGap?.superlayer, "no gap: the strip's own background shows through the empty slot")
        let bLayer = try XCTUnwrap(try chip(view, "b").renderObject as? CALayer)
        let slide = try XCTUnwrap((bLayer.animationKeys() ?? []).compactMap { bLayer.animation(forKey: $0) as? CABasicAnimation }.first { $0.keyPath == "position" })
        XCTAssertEqual(slide.duration, 0.25)
        XCTAssertNotEqual((slide.fromValue as? NSValue)?.pointValue.x, 0, "the neighbours slide sideways")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view))
        XCTAssertEqual(events, [])
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:1,3"])
        XCTAssertEqual(view.rect(of: a).minX, view.rect(of: try chip(view, "c")).maxX + 8)
    }

    func testTheFixedChipsNeitherLiftNorTakeTheHole() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let start = try center(view, "b")
        let first = try center(view, "all")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x - 40, y: start.y), in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: first.x - 20, y: start.y), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "a", "c", "add"], "the hole stops at the first movable chip")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: first.x - 20, y: start.y), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, ["move:2,1"])
        let add = try center(view, "add")
        view.mouseDown(with: event(.leftMouseDown, add, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: add.x - 80, y: add.y), in: view))
        XCTAssertNil(lift(view), "a fixed chip doesn't lift")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: add.x - 80, y: add.y), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "a", "c", "add"])
    }

    func testAutoscrollPastTheRightEdge() throws {
        let view = try makeView(width: 200)
        var strip: Element?
        view.runtime.root.forEachDescendant { if strip == nil, $0.kind == .hscroll { strip = $0 } }
        let scroll = try XCTUnwrap(strip)
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x + 40, y: p.y), in: view))
        XCTAssertEqual(scroll.scrollOffset.x, 0)
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 212, y: p.y), in: view))
        XCTAssertEqual(scroll.scrollOffset.x, 12)
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: 212, y: p.y), in: view))
        waitUntil { self.lift(view) == nil }
    }

    func testVoiceOverMovesEarlierAndLater() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        XCTAssertEqual(view.moveActions(for: try chip(view, "a")).map(\.name), ["Move Later"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "b")).map(\.name), ["Move Earlier", "Move Later"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "c")).map(\.name), ["Move Earlier"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "all")).map(\.name), [])
        XCTAssertTrue(view.moveActions(for: try chip(view, "b")).last?.handler?() ?? false)
        XCTAssertEqual(events, ["move:2,3"])
        XCTAssertEqual(try keys(view), ["all", "a", "c", "b", "add"])
    }
}
