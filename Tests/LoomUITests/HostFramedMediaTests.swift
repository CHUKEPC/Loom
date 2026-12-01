import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class HostFramed: LoomHostFramedControl {
    let view = NSView()
    var slots: [CGRect] = []
    init() { view.wantsLayer = true }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func slotChanged(_ frame: CGRect) { slots.append(frame) }
}

private final class Plain: LoomNativeControl {
    let view = NSView()
    init() { view.wantsLayer = true }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class HostFramedMediaTests: XCTestCase {
    static let behaviors = [
        "1. A LoomHostFramedControl keeps the frame its host gives it: no layout pass, move, structural animation or theme change writes it",
        "2. It gets the Loom slot (the rect the layout gives the Media, after its padding) once on creation and again only when the slot changes",
        "3. Loom adds no appear, move or exit animation and no rounded-clip mask to it; it leaves at once when its element goes",
        "4. Other hosted views in the same LoomView keep Loom-owned frames (unchanged default)",
        "5. The view stays a subview of the LoomView, in paint order with nativesFollowPaintOrder",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, configure: (LoomView) -> Void = { _ in }, media: @escaping LoomNativeControlFactory) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
        configure(view)
        view.media = media
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private static let source = """
    state x = 0
    state shown = true
    ZStack(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
            if shown {
                Media("framed").frame(width: 50, height: 40).margin(leading: x)
                    .transition("grow|shrink").animation(duration: 0.2)
            }
        }.frame(width: 120, height: 120).cornerRadius(20).clip()
        Media("plain").frame(width: 30, height: 30).margin(leading: x, top: 200)
    }.frame(width: 300, height: 300)
    """

    func testTheHostOwnsTheFrameAndGetsTheSlot() throws {
        let framed = HostFramed()
        let plain = Plain()
        let view = try makeView(Self.source, media: { e, _ in e.style.image == "framed" ? framed as LoomNativeControl : plain })
        XCTAssertTrue(framed.view.superview === view, Self.behaviors[4])
        XCTAssertEqual(framed.slots, [NSRect(x: 0, y: 0, width: 50, height: 40)], Self.behaviors[1])
        XCTAssertEqual(framed.view.frame, .zero, Self.behaviors[0])
        XCTAssertNil(framed.view.layer?.animation(forKey: "loom.appear"), Self.behaviors[2])
        XCTAssertNil(framed.view.layer?.animation(forKey: "loom.appearOpacity"), Self.behaviors[2])

        let hostFrame = NSRect(x: 7, y: 9, width: 64, height: 64)
        framed.view.frame = hostFrame
        view.updateNow()
        XCTAssertEqual(framed.view.frame, hostFrame, Self.behaviors[0])
        XCTAssertEqual(framed.slots.count, 1, Self.behaviors[1])

        view.runtime.set("x", .double(90))
        view.updateNow()
        XCTAssertEqual(framed.view.frame, hostFrame, Self.behaviors[0])
        XCTAssertEqual(framed.slots.last, NSRect(x: 90, y: 0, width: 50, height: 40), Self.behaviors[1])
        XCTAssertEqual(framed.slots.count, 2, Self.behaviors[1])
        XCTAssertNil(framed.view.layer?.mask, Self.behaviors[2])
        XCTAssertEqual(plain.view.frame, NSRect(x: 90, y: 200, width: 30, height: 30), Self.behaviors[3])

        view.theme = .dark
        view.updateNow()
        XCTAssertEqual(framed.view.frame, hostFrame, Self.behaviors[0])
        XCTAssertEqual(framed.slots.count, 2, Self.behaviors[1])

        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertNil(framed.view.superview, Self.behaviors[2])
        XCTAssertTrue(plain.view.superview === view, Self.behaviors[3])
    }

    func testARecreatedControlGetsItsSlotAgain() throws {
        var made: [HostFramed] = []
        let view = try makeView(Self.source, media: { e, _ in
            guard e.style.image == "framed" else { return Plain() }
            let m = HostFramed()
            made.append(m)
            return m
        })
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made.last?.slots, [NSRect(x: 0, y: 0, width: 50, height: 40)], Self.behaviors[1])
    }

    func testAHostFramedViewKeepsThePaintOrder() throws {
        var made: [String: NSView] = [:]
        let view = try makeView("""
        state order = ["a", "b"]
        ZStack(alignment: .topLeading) {
            for m in order key m { Media(m).frame(width: 40, height: 40) }
        }.frame(width: 300, height: 300)
        """, configure: { $0.nativesFollowPaintOrder = true }, media: { e, _ in
            let m = HostFramed()
            made[e.style.image] = m.view
            return m
        })
        func order() -> [String] { view.subviews.compactMap { v in made.first(where: { $0.value === v })?.key } }
        XCTAssertEqual(order(), ["a", "b"])
        view.runtime.set("order", .list([.string("b"), .string("a")]))
        view.updateNow()
        XCTAssertEqual(order(), ["b", "a"], Self.behaviors[4])
    }
}
