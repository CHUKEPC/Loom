import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable @_spi(LoomTools) import LoomUI

private final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}

private final class Box: LoomNativeControl {
    let view = NSView()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class PointerWindow: NSWindow {
    var cursor = CGPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { cursor }
}

final class HitOffsetTests: XCTestCase {
    static let behaviors = [
        "1. A view moved with offset takes taps where it is drawn, not at its layout frame",
        "2. Hover (onHover, hoverColor) follows the drawn position",
        "3. A hold (onLongPress) and a context menu (onMenu) start where the view is drawn",
        "4. Accessibility frames, tooltips and the agent tree report the drawn frame, also for layerless children of an offset view",
        "5. Nested offsets add up, and the local point a handler gets is in the view's own coordinates",
        "6. Offsets inside a scrolled ScrollView and in lazy List rows hit where drawn",
        "7. A child offset outside its parent's layout frame still hits where drawn, unless the parent clips",
        "8. An aboveNatives view moved with offset takes clicks where it is drawn and leaves its layout frame to the native below",
        "9. Scale and rotation map hits like they draw; a view scaled to zero takes no hits",
        "10. Layout is unaffected: an offset view keeps its layout frame and its siblings do not move",
        "11. A drag's grab point is in the drawn view's own coordinates",
    ]

    private var windows: [NSWindow] = []
    private var boxes: [String: NSView] = [:]

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        boxes = [:]
        super.tearDown()
    }

    private func makeView(_ source: String, window: NSWindow? = nil, trust: LoomTrust = .app, configure: (LoomView) -> Void = { _ in }) throws -> LoomView {
        let frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        let window = window ?? NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = FlippedContainer(frame: frame)
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: container.bounds, trust: trust)
        configure(view)
        view.media = { [weak self] e, _ in
            let box = Box()
            self?.boxes[e.style.image] = box.view
            return box
        }
        container.addSubview(view)
        window.contentView = container
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func event(_ type: NSEvent.EventType, _ view: LoomView, _ p: CGPoint) throws -> NSEvent {
        let window = try XCTUnwrap(view.window)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1))
    }

    private func click(_ view: LoomView, _ p: CGPoint) throws {
        view.mouseDown(with: try event(.leftMouseDown, view, p))
        view.mouseUp(with: try event(.leftMouseUp, view, p))
    }

    private func int(_ view: LoomView, _ name: String) -> Int { view.runtime.value(of: name)?.asInt ?? -1 }

    private func tapped(_ view: LoomView, at p: CGPoint) -> Element? {
        view.hit(view.runtime.root, p) { $0.style.onTap != nil }?.0
    }

    private static let pill = """
    state taps = 0
    state under = 0
    state holds = 0
    state menus = 0
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 300, height: 400).background("#ffffff").onTap { under += 1 }
        Rect().frame(width: 60, height: 30).background("#ff0000").offset(x: 150, y: 200)
            .onTap { taps += 1 }.onLongPress { holds += 1 }.onMenu { menus += 1 }.tooltip("pill").id("pill")
        Rect().frame(width: 40, height: 20).background("#00ff00").margin(leading: 70).id("sibling")
    }.fillWidth().fillHeight()
    """

    func testTapsLandWhereTheViewIsDrawn() throws {
        let view = try makeView(Self.pill)
        let pill = try XCTUnwrap(view.element(id: "pill"))
        XCTAssertTrue(tapped(view, at: CGPoint(x: 160, y: 210)) === pill, Self.behaviors[0])
        XCTAssertFalse(tapped(view, at: CGPoint(x: 10, y: 10)) === pill, Self.behaviors[0])
        try click(view, CGPoint(x: 205, y: 225))
        XCTAssertEqual(int(view, "taps"), 1, Self.behaviors[0])
        XCTAssertEqual(int(view, "under"), 0, Self.behaviors[0])
        try click(view, CGPoint(x: 20, y: 15))
        XCTAssertEqual(int(view, "taps"), 1, Self.behaviors[0])
        XCTAssertEqual(int(view, "under"), 1, Self.behaviors[0])
        XCTAssertEqual(pill.frame, CGRect(x: 0, y: 0, width: 60, height: 30), Self.behaviors[9])
        XCTAssertEqual(try XCTUnwrap(view.element(id: "sibling")).frame.minX, 70, Self.behaviors[9])
    }

    func testHoverFollowsTheDrawnPosition() throws {
        let view = try makeView("""
        state over = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 60, height: 30).background("#ff0000").offset(x: 150, y: 200).onHover { over = hovering ? 1 : 0 }.id("a")
            Rect().frame(width: 60, height: 30).background("#0000ff").hoverColor("#00ff00").offset(x: 20, y: 300).id("b")
        }.fillWidth().fillHeight()
        """)
        view.mouseMoved(with: try event(.mouseMoved, view, CGPoint(x: 10, y: 10)))
        XCTAssertEqual(int(view, "over"), 0, Self.behaviors[1])
        view.mouseMoved(with: try event(.mouseMoved, view, CGPoint(x: 170, y: 215)))
        XCTAssertEqual(int(view, "over"), 1, Self.behaviors[1])
        view.mouseMoved(with: try event(.mouseMoved, view, CGPoint(x: 30, y: 10)))
        XCTAssertEqual(int(view, "over"), 0, Self.behaviors[1])
        let b = try XCTUnwrap(view.element(id: "b"))
        XCTAssertTrue(view.hit(view.runtime.root, CGPoint(x: 40, y: 310)) { $0.style.hoverColor != nil }?.0 === b, Self.behaviors[1])
        XCTAssertNil(view.hit(view.runtime.root, CGPoint(x: 40, y: 10)) { $0.style.hoverColor != nil }, Self.behaviors[1])
    }

    func testHoldAndMenuStartWhereTheViewIsDrawn() throws {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        let window = PointerWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let view = try makeView(Self.pill, window: window)
        let savedSchedule = LoomView.scheduleLongPressWork
        var pendingLongPress: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pendingLongPress = item }
        defer { LoomView.scheduleLongPressWork = savedSchedule }
        func hold(_ p: CGPoint) throws {
            pendingLongPress = nil
            let down = try event(.leftMouseDown, view, p)
            window.cursor = down.locationInWindow
            view.mouseDown(with: down)
            if let item = pendingLongPress, !item.isCancelled { item.perform() }
            view.mouseUp(with: try event(.leftMouseUp, view, p))
        }
        try hold(CGPoint(x: 20, y: 15))
        XCTAssertEqual(int(view, "holds"), 0, Self.behaviors[2])
        try hold(CGPoint(x: 180, y: 215))
        XCTAssertEqual(int(view, "holds"), 1, Self.behaviors[2])
        view.rightMouseDown(with: try event(.rightMouseDown, view, CGPoint(x: 20, y: 15)))
        XCTAssertEqual(int(view, "menus"), 0, Self.behaviors[2])
        view.rightMouseDown(with: try event(.rightMouseDown, view, CGPoint(x: 180, y: 215)))
        XCTAssertEqual(int(view, "menus"), 1, Self.behaviors[2])
    }

    func testAccessibilityTooltipAndTreeFramesAreDrawn() throws {
        let view = try makeView("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 60, height: 30).background("#ff0000").offset(x: 150, y: 200).tooltip("pill").accessibility("Pill", role: "button").id("pill")
            VStack(spacing: 0) {
                Text("Inner").id("inner")
            }.padding(4).offset(x: 40, y: 100).id("group")
        }.fillWidth().fillHeight()
        """)
        let pill = try XCTUnwrap(view.element(id: "pill"))
        let drawn = CGRect(x: 150, y: 200, width: 60, height: 30)
        XCTAssertEqual(view.rect(of: pill), drawn, Self.behaviors[3])
        XCTAssertEqual(view.drawnFrameInRoot(pill), drawn, Self.behaviors[3])
        let window = try XCTUnwrap(view.window)
        XCTAssertEqual(view.screenFrame(pill, clipped: true), window.convertToScreen(view.convert(drawn, to: nil)), Self.behaviors[3])
        XCTAssertEqual(view.tooltipRegions.first { $0.text == "pill" }?.rect, drawn, Self.behaviors[3])
        let inner = try XCTUnwrap(view.element(id: "inner"))
        let innerDrawn = CGRect(x: 44, y: 104, width: inner.frame.width, height: inner.frame.height)
        XCTAssertEqual(view.drawnFrameInRoot(inner), innerDrawn, Self.behaviors[3])
        XCTAssertEqual(view.rect(of: inner), innerDrawn, Self.behaviors[3])
        XCTAssertEqual(view.frameInRoot(inner).origin, CGPoint(x: 4, y: 4), Self.behaviors[9])
        let tree = view.agentTree(limit: 50)
        XCTAssertTrue(tree.contains { ($0["frame"] as? [Int]) == [150, 200, 60, 30] }, Self.behaviors[3])
    }

    func testNestedOffsetsAddUpAndLocalPointsAreOwn() throws {
        let view = try makeView("""
        state lx = -1
        state ly = -1
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 50, height: 50).background("#ff0000").offset(x: 10, y: 20).onDoubleTap { lx = x; ly = y }.onTap {}.id("leaf")
                }.frame(width: 120, height: 120).offset(x: 30, y: 40)
            }.frame(width: 200, height: 200).offset(x: 50, y: 60).id("outer")
        }.fillWidth().fillHeight()
        """)
        let leaf = try XCTUnwrap(view.element(id: "leaf"))
        let r = try XCTUnwrap(view.hit(view.runtime.root, CGPoint(x: 95, y: 125)) { $0.style.onTap != nil })
        XCTAssertTrue(r.0 === leaf, Self.behaviors[4])
        XCTAssertEqual(r.1, CGPoint(x: 5, y: 5), Self.behaviors[4])
        XCTAssertNil(view.hit(view.runtime.root, CGPoint(x: 5, y: 5)) { $0.style.onTap != nil }, Self.behaviors[4])
        XCTAssertEqual(view.drawnFrameInRoot(leaf), CGRect(x: 90, y: 120, width: 50, height: 50), Self.behaviors[4])
        XCTAssertEqual(view.drawnPoint(CGPoint(x: 100, y: 130), in: leaf), CGPoint(x: 10, y: 10), Self.behaviors[4])
        view.doubleTapMouseUp(CGPoint(x: 97, y: 128), clicks: 2)
        XCTAssertEqual(int(view, "lx"), 7, Self.behaviors[4])
        XCTAssertEqual(int(view, "ly"), 8, Self.behaviors[4])
    }

    func testOffsetsInsideAScrolledScrollViewAndLazyRows() throws {
        let view = try makeView("""
        state taps = 0
        state rowTaps = 0
        ScrollView {
            List(spacing: 0) {
                for i in range(200) {
                    ZStack(alignment: .topLeading) {
                        Rect().frame(width: 300, height: 40).background("#ffffff").onTap { rowTaps += 1 }
                        Rect().frame(width: 30, height: 20).background("#ff0000").offset(x: 200, y: 10).onTap { taps = i }.id("pill\\(i)")
                    }.frame(height: 40).fillWidth()
                }
            }
        }.id("scroll")
        """)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.scroll(scroll, by: 2000)
        view.updateNow()
        CATransaction.flush()
        let offset = scroll.scrollOffset.y
        XCTAssertGreaterThan(offset, 0, Self.behaviors[5])
        let row = Int((offset + 105) / 40)
        let y = CGFloat(row * 40) - offset + 15
        let pill = try XCTUnwrap(view.element(id: "pill\(row)"))
        XCTAssertTrue(tapped(view, at: CGPoint(x: 210, y: y)) === pill, Self.behaviors[5])
        XCTAssertFalse(tapped(view, at: CGPoint(x: 10, y: y)) === pill, Self.behaviors[5])
        try click(view, CGPoint(x: 210, y: y))
        XCTAssertEqual(int(view, "taps"), row, Self.behaviors[5])
        XCTAssertEqual(int(view, "rowTaps"), 0, Self.behaviors[5])
        XCTAssertEqual(view.rect(of: pill).minX, 200, accuracy: 0.001, Self.behaviors[5])
        XCTAssertEqual(view.drawnFrameInRoot(pill).minY, y - 5, accuracy: 0.001, Self.behaviors[5])
    }

    func testChildrenOutsideTheParentFrameHitUnlessTheParentClips() throws {
        let view = try makeView("""
        state taps = 0
        state clipped = 0
        state kept = 0
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 40, height: 40).background("#ff0000").offset(x: 150, y: 10).onTap { taps += 1 }.id("out")
                }.frame(width: 50, height: 50).id("box")
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 40, height: 40).background("#ff0000").offset(x: 150, y: 10).onTap { clipped += 1 }
                }.frame(width: 50, height: 50).clip()
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 40, height: 40).background("#00ff00").onTap { kept += 1 }
                    ZStack(alignment: .topLeading) {
                        Rect().frame(width: 20, height: 20).background("#0000ff")
                    }.frame(width: 20, height: 20).offset(x: 100)
                }.frame(width: 50, height: 50)
            }
        }.fillWidth().fillHeight()
        """)
        let out = try XCTUnwrap(view.element(id: "out"))
        XCTAssertTrue(tapped(view, at: CGPoint(x: 170, y: 30)) === out, Self.behaviors[6])
        try click(view, CGPoint(x: 170, y: 30))
        XCTAssertEqual(int(view, "taps"), 1, Self.behaviors[6])
        XCTAssertNil(view.hit(view.runtime.root, CGPoint(x: 170, y: 30)) { $0.style.id == "box" }, Self.behaviors[6])
        try click(view, CGPoint(x: 170, y: 80))
        XCTAssertEqual(int(view, "clipped"), 0, Self.behaviors[6])
        try click(view, CGPoint(x: 20, y: 120))
        XCTAssertEqual(int(view, "kept"), 1, Self.behaviors[6])
    }

    func testAnAboveNativesViewMovedWithOffsetTakesItsDrawnClicks() throws {
        let view = try makeView("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Media("under").frame(width: 300, height: 400)
            Rect().frame(width: 40, height: 24).background("#000000").cornerRadius(12)
                .offset(x: 120, y: 200).onTap { taps += 1 }.aboveNatives().id("edit")
        }.fillWidth().fillHeight()
        """)
        let native = try XCTUnwrap(boxes["under"])
        let container = try XCTUnwrap(view.superview)
        func hit(_ p: CGPoint) -> NSView? { container.hitTest(container.convert(p, to: container.superview)) }
        XCTAssertNotNil(view.raisedView, Self.behaviors[7])
        XCTAssertTrue(hit(CGPoint(x: 130, y: 210)) === view, Self.behaviors[7])
        XCTAssertTrue(hit(CGPoint(x: 10, y: 10)) === native, Self.behaviors[7])
        try click(view, CGPoint(x: 130, y: 210))
        XCTAssertEqual(int(view, "taps"), 1, Self.behaviors[7])
    }

    func testAnAboveNativesViewInsideAScrollMovedWithOffset() throws {
        let view = try makeView("""
        state taps = 0
        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Media("avatar").frame(width: 100, height: 100).margin(leading: 20, top: 10)
                    Rect().frame(width: 40, height: 24).background("#000000").cornerRadius(12)
                        .offset(x: 50, y: 80).onTap { taps += 1 }.aboveNatives().id("edit")
                }.frame(width: 300, height: 140)
                Rect().frame(width: 300, height: 800).background("#eeeeee")
            }
        }
        """) {
            $0.hostedViewsFollowScroll = true
            $0.aboveNativesInScrolls = true
        }
        let avatar = try XCTUnwrap(boxes["avatar"])
        func hit(_ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }
        XCTAssertEqual(view.scrollRaisedViews.count, 1, Self.behaviors[7])
        XCTAssertTrue(hit(CGPoint(x: 70, y: 92)) === view, Self.behaviors[7])
        XCTAssertTrue(hit(CGPoint(x: 30, y: 20)) === avatar, Self.behaviors[7])
        try click(view, CGPoint(x: 70, y: 92))
        XCTAssertEqual(int(view, "taps"), 1, Self.behaviors[7])
    }

    func testScaleAndRotationMapHits() throws {
        let view = try makeView("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).background("#ff0000").scale(2).margin(leading: 100, top: 100).onTap {}.id("big")
            Rect().frame(width: 100, height: 20).background("#00ff00").rotation(90).margin(leading: 100, top: 250).onTap {}.id("turned")
            Rect().frame(width: 40, height: 40).background("#0000ff").scale(0).margin(leading: 10, top: 10).onTap {}.id("gone")
        }.fillWidth().fillHeight()
        """)
        let big = try XCTUnwrap(view.element(id: "big"))
        let turned = try XCTUnwrap(view.element(id: "turned"))
        XCTAssertTrue(tapped(view, at: CGPoint(x: 85, y: 85)) === big, Self.behaviors[8])
        XCTAssertTrue(tapped(view, at: CGPoint(x: 155, y: 155)) === big, Self.behaviors[8])
        XCTAssertNil(tapped(view, at: CGPoint(x: 75, y: 75)), Self.behaviors[8])
        XCTAssertTrue(tapped(view, at: CGPoint(x: 150, y: 220)) === turned, Self.behaviors[8])
        XCTAssertNil(tapped(view, at: CGPoint(x: 105, y: 260)), Self.behaviors[8])
        XCTAssertNil(tapped(view, at: CGPoint(x: 30, y: 30)), Self.behaviors[8])
        XCTAssertEqual(view.drawnFrameInRoot(big), CGRect(x: 80, y: 80, width: 80, height: 80), Self.behaviors[8])
    }

    func testDrawnCardLayersUnderAZeroSizeGroupHitWhereDrawn() throws {
        let view = try makeView("""
        state taps = ""
        state g = ["id": "row", "w": 0, "h": 0, "x": 0, "y": 0, "clip": false, "layers": [
            ["t": "fill", "x": 60, "y": 8, "w": 200, "h": 120, "c": "#dddddd"],
            ["t": "tap", "x": 70, "y": 20, "w": 120, "h": 40, "s": "open"],
            ["t": "hover", "x": 70, "y": 80, "w": 120, "h": 30, "c": "#00000010", "tip": "Details"]
        ]]
        component Leaf(l) {
            if l.t == "fill" {
                Rect().background(l.c).frame(width: l.w, height: l.h).offset(x: l.x, y: l.y)
            }
            if l.t == "tap" {
                Rect().background("clear").frame(width: l.w, height: l.h).offset(x: l.x, y: l.y).onTap { taps = l.s }
            }
            if l.t == "hover" {
                Rect().background("clear").hoverColor(l.c).tooltip(l.tip).frame(width: l.w, height: l.h).offset(x: l.x, y: l.y)
            }
        }
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    for l in g.layers {
                        Leaf(l: l)
                    }
                }.frame(width: g.w, height: g.h).clip(g.clip).offset(x: g.x, y: g.y)
            }
        }.frame(height: 140).fillWidth()
        """)
        try click(view, CGPoint(x: 20, y: 30))
        XCTAssertEqual(view.runtime.value(of: "taps"), .string(""), Self.behaviors[6])
        try click(view, CGPoint(x: 100, y: 40))
        XCTAssertEqual(view.runtime.value(of: "taps"), .string("open"), Self.behaviors[6])
        XCTAssertNotNil(view.hit(view.runtime.root, CGPoint(x: 100, y: 90)) { $0.style.hoverColor != nil }, Self.behaviors[6])
        XCTAssertEqual(view.tooltipRegions.first { $0.text == "Details" }?.rect, CGRect(x: 70, y: 80, width: 120, height: 30), Self.behaviors[3])
    }

    func testDragGrabIsInTheDrawnViewsCoordinates() throws {
        let view = try makeView("""
        state gx = -1
        state gy = -1
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).background("#ff0000").offset(x: 100, y: 50).onDrag { gx = x; gy = y }.id("tile")
        }.fillWidth().fillHeight()
        """)
        view.mouseDown(with: try event(.leftMouseDown, view, CGPoint(x: 110, y: 70)))
        view.mouseDragged(with: try event(.leftMouseDragged, view, CGPoint(x: 130, y: 90)))
        view.mouseUp(with: try event(.leftMouseUp, view, CGPoint(x: 130, y: 90)))
        XCTAssertEqual(int(view, "gx"), 10, Self.behaviors[10])
        XCTAssertEqual(int(view, "gy"), 20, Self.behaviors[10])
    }
}
