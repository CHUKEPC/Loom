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

final class PassThroughTests: XCTestCase {
    static let behaviors = [
        "1. Without passesThroughUnpainted a LoomView takes every click in its bounds (unchanged default)",
        "2. With it and a clear background, a point over no painted and no interactive element returns nil from hitTest, so the view below takes the click",
        "3. Painted leaves (rects, text), stacks with a fill, and anything with onTap, onDrag, onDoubleTap, onMenu or a drop handler keep their clicks; scrolls keep theirs so the wheel still scrolls them",
        "4. Hidden and zero-opacity elements, spacers and transparent stacks pass the click through",
        "5. A painted background token (the default `background`) keeps every click",
        "6. Hosted native views keep their own clicks; a Media slot itself never takes one",
        "7. Together with a host-framed Media and an aboveNatives button: the button takes its click over the native, the native takes clicks in its host frame, empty space reaches the view below",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, media: @escaping LoomNativeControlFactory, configure: (LoomView) -> Void = { _ in }) throws -> (LoomView, NSView, FlippedContainer) {
        let size = NSSize(width: 300, height: 200)
        let doc = try LoomCompiler.compile(source)
        let container = FlippedContainer(frame: NSRect(origin: .zero, size: size))
        let below = NSView(frame: container.bounds)
        container.addSubview(below)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: container.bounds, trust: .app)
        configure(view)
        view.media = media
        container.addSubview(view)
        let window = NSWindow(contentRect: container.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = container
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return (view, below, container)
    }

    private func hit(_ container: NSView, _ p: CGPoint) -> NSView? {
        container.hitTest(container.convert(p, to: container.superview))
    }

    private static let shapes = """
    state taps = 0
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 40, height: 40).background("#ff0000").margin(leading: 10, top: 10).id("painted")
        Rect().frame(width: 40, height: 40).color("clear").margin(leading: 60, top: 10).onTap { taps += 1 }.id("tapOnly")
        HStack(spacing: 0) { Spacer() }.frame(width: 100, height: 40).margin(leading: 10, top: 60).id("emptyStack")
        HStack(spacing: 0) { Spacer() }.frame(width: 100, height: 40).margin(leading: 10, top: 110).onDrag { taps += 1 }.id("dragStack")
        Rect().frame(width: 40, height: 40).background("#00ff00").opacity(0).margin(leading: 120, top: 10).id("invisible")
        Media("native").frame(width: 40, height: 40).margin(leading: 170, top: 10)
        Text("Hello").margin(leading: 10, top: 160).id("text")
        ScrollView { VStack(spacing: 0) { Spacer().frame(height: 400) } }.frame(width: 100, height: 60).margin(leading: 180, top: 120).id("scroll")
    }.frame(width: 300, height: 200)
    """

    func testTheDefaultTakesEveryClick() throws {
        let (view, _, container) = try makeView(Self.shapes, media: { _, _ in Box() }, configure: { $0.backgroundToken = "clear" })
        XCTAssertFalse(view.passesThroughUnpainted)
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[0])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 80)) === view, Self.behaviors[0])
    }

    func testUnpaintedPointsPassThrough() throws {
        var native: Box?
        let (view, below, container) = try makeView(Self.shapes, media: { _, _ in
            let b = Box()
            native = b
            return b
        }, configure: {
            $0.backgroundToken = "clear"
            $0.passesThroughUnpainted = true
        })
        XCTAssertTrue(hit(container, CGPoint(x: 30, y: 30)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 80, y: 30)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 130)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 15, y: 165)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 200, y: 150)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 80)) === below, Self.behaviors[3])
        XCTAssertTrue(hit(container, CGPoint(x: 140, y: 30)) === below, Self.behaviors[3])
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === below, Self.behaviors[1])
        XCTAssertTrue(hit(container, CGPoint(x: 190, y: 30)) === native?.view, Self.behaviors[5])
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 30, y: 30)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 290, y: 100)))
    }

    func testAPaintedBackgroundKeepsEveryClick() throws {
        let (view, _, container) = try makeView(Self.shapes, media: { _, _ in Box() }, configure: { $0.passesThroughUnpainted = true })
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[4])
        view.backgroundToken = "clear"
        XCTAssertFalse(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[4])
    }

    func testAHostFramedNativeUnderAnAboveNativesButton() throws {
        try checkHostFramedNativeUnderAnAboveNativesButton(follows: false)
    }

    func testTheSameOnAPageWhoseHostedViewsFollowScrollNeedsNoScrollSwitch() throws {
        try checkHostFramedNativeUnderAnAboveNativesButton(follows: true)
    }

    private func checkHostFramedNativeUnderAnAboveNativesButton(follows: Bool) throws {
        let avatar = FramedBox()
        let (view, below, container) = try makeView("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Media("avatar").frame(width: 100, height: 100).margin(leading: 100, top: 50)
            Rect().frame(width: 40, height: 24).background("#000000").cornerRadius(12)
                .margin(leading: 130, top: 120).onTap { taps += 1 }.aboveNatives().id("edit")
        }.frame(width: 300, height: 200)
        """, media: { _, _ in avatar }, configure: {
            $0.hostedViewsFollowScroll = follows
            $0.backgroundToken = "clear"
            $0.passesThroughUnpainted = true
        })
        XCTAssertFalse(view.aboveNativesInScrolls, Self.behaviors[6])
        XCTAssertEqual(avatar.slots, [NSRect(x: 100, y: 50, width: 100, height: 100)], Self.behaviors[6])
        avatar.view.frame = NSRect(x: 90, y: 40, width: 120, height: 120)
        view.updateNow()
        XCTAssertEqual(avatar.view.frame, NSRect(x: 90, y: 40, width: 120, height: 120), Self.behaviors[6])
        XCTAssertNotNil(view.raisedView, Self.behaviors[6])
        XCTAssertTrue(view.subviews.last === view.raisedView, Self.behaviors[6])

        XCTAssertTrue(hit(container, CGPoint(x: 150, y: 132)) === view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 95, y: 45)) === avatar.view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 150, y: 80)) === avatar.view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 20, y: 20)) === below, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 250, y: 180)) === below, Self.behaviors[6])

        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: 150, y: 132)))
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: 150, y: 132)))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1, Self.behaviors[6])
    }
}
