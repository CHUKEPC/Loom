import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}

private final class Box: LoomNativeControl {
    let view = NSView()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class FramedBox: LoomHostFramedControl {
    let view = NSView()
    var slots: [CGRect] = []
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func slotChanged(_ frame: CGRect) { slots.append(frame) }
}

final class AboveNativesInScrollTests: XCTestCase {
    static let behaviors = [
        "1. Without LoomView.aboveNativesInScrolls, aboveNatives inside a ScrollView is ignored (unchanged default)",
        "2. With it, on a natively scrolled page (an embedded page), an aboveNatives subtree inside a vertical ScrollView draws in a raised view inside the scroll's native container, above the scroll's hosted views",
        "3. The raised subtree keeps its place in the content: it scrolls with the rows and its frame in the view follows the offset",
        "4. The raised button takes its clicks over the native; the native keeps clicks outside the button's painted shape",
        "5. A native added to the scroll later stays under the raised view",
        "6. Removing the subtree removes the raised view; turning the switch off moves the layers back into the content",
        "7. Lists, horizontal scrolls and nested scrolls still ignore the modifier",
        "8. Works with a host-framed Media and pass-through together (the profile head inside a page)",
    ]

    private var windows: [NSWindow] = []
    private var boxes: [String: NSView] = [:]

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        boxes = [:]
        super.tearDown()
    }

    private func makeView(_ source: String, inScrolls: Bool = true, framed: FramedBox? = nil, configure: (LoomView) -> Void = { _ in }) throws -> (LoomView, FlippedContainer) {
        let size = NSSize(width: 300, height: 400)
        let container = FlippedContainer(frame: NSRect(origin: .zero, size: size))
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: container.bounds, trust: .app)
        view.hostedViewsFollowScroll = true
        view.aboveNativesInScrolls = inScrolls
        configure(view)
        view.media = { [weak self] e, _ in
            if e.style.image == "avatar", let framed { return framed }
            let box = Box()
            self?.boxes[e.style.image] = box.view
            return box
        }
        container.addSubview(view)
        let window = NSWindow(contentRect: container.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return (view, container)
    }

    private func hit(_ view: NSView, _ p: CGPoint) -> NSView? {
        view.hitTest(view.convert(p, to: view.superview))
    }

    private func isDescendant(_ l: CALayer, of top: CALayer) -> Bool {
        var x: CALayer? = l
        while let y = x {
            if y === top { return true }
            x = y.superlayer
        }
        return false
    }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer)
    }

    private static let page = """
    state taps = 0
    state shown = true
    state extra = false
    ScrollView {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Media("avatar").frame(width: 100, height: 100).margin(leading: 20, top: 10)
                if shown {
                    Rect().frame(width: 40, height: 24).background("#000000").cornerRadius(12)
                        .margin(leading: 50, top: 80).onTap { taps += 1 }.aboveNatives().id("edit")
                }
            }.frame(width: 300, height: 140)
            if extra { Media("late").frame(width: 300, height: 100) }
            Rect().frame(width: 300, height: 800).background("#eeeeee")
        }
    }.id("scroll")
    """

    func testWithoutTheSwitchTheModifierIsIgnoredInsideAScroll() throws {
        let (view, _) = try makeView(Self.page, inScrolls: false)
        XCTAssertTrue(view.scrollRaisedViews.isEmpty, Self.behaviors[0])
        XCTAssertTrue(view.renderer.raised.isEmpty, Self.behaviors[0])
        XCTAssertNil(view.raisedView, Self.behaviors[0])
        XCTAssertTrue(isDescendant(try layer(view, "edit"), of: view.content), Self.behaviors[0])
    }

    func testTheSubtreeDrawsAboveTheScrollsNatives() throws {
        let (view, _) = try makeView(Self.page)
        XCTAssertNil(view.raisedView, Self.behaviors[1])
        XCTAssertEqual(view.scrollRaisedViews.count, 1, Self.behaviors[1])
        let raised = try XCTUnwrap(view.scrollRaisedViews.values.first)
        let document = try XCTUnwrap(raised.superview as? LoomMediaScrollContainer.Document, Self.behaviors[1])
        XCTAssertTrue(document.subviews.last === raised, Self.behaviors[1])
        XCTAssertTrue(isDescendant(try layer(view, "edit"), of: raised.content), Self.behaviors[1])
        XCTAssertFalse(isDescendant(try layer(view, "edit"), of: view.content), Self.behaviors[1])
        let avatar = try XCTUnwrap(boxes["avatar"])
        if let container = document.superview, avatar.superview === view {
            let views = view.subviews
            XCTAssertLessThan(try XCTUnwrap(views.firstIndex(of: avatar)), try XCTUnwrap(views.firstIndex(of: container)), Self.behaviors[1])
        } else {
            XCTAssertTrue(avatar.superview === document, Self.behaviors[1])
            XCTAssertLessThan(try XCTUnwrap(document.subviews.firstIndex(of: avatar)), try XCTUnwrap(document.subviews.firstIndex(of: raised)), Self.behaviors[1])
        }
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "edit"))), CGRect(x: 50, y: 80, width: 40, height: 24), Self.behaviors[2])
    }

    func testTheButtonTakesItsClickAndTheNativeKeepsTheRest() throws {
        let (view, _) = try makeView(Self.page)
        let avatar = try XCTUnwrap(boxes["avatar"])
        XCTAssertTrue(hit(view, CGPoint(x: 70, y: 92)) === view, Self.behaviors[3])
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 20)) === avatar, Self.behaviors[3])
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: 70, y: 92)))
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: 70, y: 92)))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1, Self.behaviors[3])
    }

    func testTheRaisedSubtreeScrollsWithTheRows() throws {
        let (view, _) = try makeView(Self.page)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.scroll(scroll, toOffset: 50, animated: false)
        view.updateNow()
        CATransaction.flush()
        XCTAssertEqual(scroll.scrollOffset.y, 50)
        let edit = try XCTUnwrap(view.element(id: "edit"))
        XCTAssertEqual(view.rect(of: edit).minY, 30, accuracy: 0.5, Self.behaviors[2])
        XCTAssertTrue(hit(view, CGPoint(x: 70, y: 42)) === view, Self.behaviors[3])
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 10)) === boxes["avatar"], Self.behaviors[3])
    }

    func testALaterNativeStaysUnderTheRaisedView() throws {
        let (view, _) = try makeView(Self.page)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.scroll(scroll, toOffset: 20, animated: false)
        view.runtime.set("extra", .bool(true))
        view.updateNow()
        let raised = try XCTUnwrap(view.scrollRaisedViews.values.first)
        let late = try XCTUnwrap(boxes["late"])
        if let document = late.superview as? LoomMediaScrollContainer.Document {
            XCTAssertTrue(document === raised.superview, Self.behaviors[4])
            XCTAssertTrue(document.subviews.last === raised, Self.behaviors[4])
        } else {
            let container = try XCTUnwrap(raised.superview?.superview)
            XCTAssertLessThan(try XCTUnwrap(view.subviews.firstIndex(of: late)), try XCTUnwrap(view.subviews.firstIndex(of: container)), Self.behaviors[4])
        }
    }

    func testRemovingTheSubtreeOrTheSwitchPutsEverythingBack() throws {
        let (view, _) = try makeView(Self.page)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertTrue(view.renderer.raised.isEmpty, Self.behaviors[5])
        XCTAssertTrue(view.scrollRaisedViews.isEmpty, Self.behaviors[5])
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        XCTAssertEqual(view.scrollRaisedViews.count, 1)
        view.aboveNativesInScrolls = false
        view.updateNow()
        XCTAssertTrue(view.renderer.raised.isEmpty, Self.behaviors[5])
        XCTAssertTrue(view.scrollRaisedViews.isEmpty, Self.behaviors[5])
        XCTAssertTrue(isDescendant(try layer(view, "edit"), of: view.content), Self.behaviors[5])
    }

    func testListsHorizontalAndNestedScrollsStillIgnoreIt() throws {
        let (view, _) = try makeView("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) { Rect().frame(width: 40, height: 40).background("#000000").aboveNatives().id("h"); Rect().frame(width: 600, height: 40) }
            }.frame(height: 40)
            ScrollView {
                VStack(spacing: 0) {
                    ScrollView { VStack(spacing: 0) { Rect().frame(width: 40, height: 40).background("#000000").aboveNatives().id("nested"); Rect().frame(width: 40, height: 400) } }.frame(height: 100)
                    Rect().frame(width: 40, height: 800)
                }
            }
        }
        """)
        XCTAssertTrue(view.renderer.raised.isEmpty, Self.behaviors[6])
        XCTAssertTrue(view.scrollRaisedViews.isEmpty, Self.behaviors[6])
        XCTAssertTrue(isDescendant(try layer(view, "h"), of: view.content), Self.behaviors[6])
        XCTAssertTrue(isDescendant(try layer(view, "nested"), of: view.content), Self.behaviors[6])
    }

    func testTheProfileHeadShapeInsideAPage() throws {
        let avatar = FramedBox()
        let (view, container) = try makeView(Self.page, framed: avatar, configure: {
            $0.backgroundToken = "clear"
            $0.passesThroughUnpainted = true
        })
        let below = NSView(frame: container.bounds)
        container.addSubview(below, positioned: .below, relativeTo: view)
        XCTAssertEqual(avatar.slots.first, NSRect(x: 20, y: 10, width: 100, height: 100), Self.behaviors[7])
        avatar.view.frame = NSRect(x: 10, y: 0, width: 120, height: 120)
        view.updateNow()
        XCTAssertEqual(avatar.view.frame, NSRect(x: 10, y: 0, width: 120, height: 120), Self.behaviors[7])
        XCTAssertTrue(hit(container, CGPoint(x: 70, y: 92)) === view, Self.behaviors[7])
        XCTAssertTrue(hit(container, CGPoint(x: 15, y: 5)) === avatar.view, Self.behaviors[7])
        XCTAssertTrue(hit(container, CGPoint(x: 200, y: 50)) === view, "the scroll keeps the wheel, so the page still takes it")
    }
}
