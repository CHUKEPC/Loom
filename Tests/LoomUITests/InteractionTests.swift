import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTools
@testable import LoomUI

final class InteractionTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    private func makeView(_ source: String, window: NSWindow, images: LoomImageSource? = nil) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400), images: images)
        window.contentView = view
        view.updateNow()
        return view
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func rgba(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return data
    }

    let source = """
    state shift = 0
    VStack(spacing: 0) {
        Rect().frame(width: 100, height: 20 + shift)
        VStack(spacing: 0) {
            Rect().frame(width: 60, height: 10).fill(.red)
            Rect().frame(width: 60, height: 10).fill(.green)
        }.id("thumb")
        Rect().frame(width: 100, height: 600)
    }
    """

    private func pointerEvent(_ type: NSEvent.EventType, in view: LoomView, at point: CGPoint,
                              modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let window = try XCTUnwrap(view.window)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
            modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    func testTextDragKeepsTheRasterWhileTheSelectedRangeStaysTheSame() throws {
        let window = window()
        defer { window.close() }
        let view = try makeView("Text(\"Sphinx of black quartz, judge my vow.\").font(size: 16).selectable().id(\"body\")", window: window)
        let element = try XCTUnwrap(view.element(id: "body"))
        let text = try XCTUnwrap(element.renderObject as? TextLayer)
        let frame = view.renderedFrame(element)
        let start = CGPoint(x: frame.minX + 4, y: frame.midY)
        let end = CGPoint(x: frame.minX + 45, y: frame.midY)

        view.mouseDown(with: try pointerEvent(.leftMouseDown, in: view, at: start))
        view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: end))
        let range = try XCTUnwrap(view.selectedTextRange)
        let generation = text.generation
        XCTAssertNotNil(text.image)
        view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: end))
        XCTAssertEqual(view.selectedTextRange, range)
        XCTAssertEqual(text.generation, generation)

        text.selection = (range, NSColor.systemRed.cgColor)
        XCTAssertGreaterThan(text.generation, generation)
        let recolored = text.generation
        view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: end))
        XCTAssertGreaterThan(text.generation, recolored)

        let next = CGPoint(x: end.x + 30, y: end.y)
        let extended = text.generation
        view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: next))
        XCTAssertNotEqual(view.selectedTextRange, range)
        XCTAssertGreaterThan(text.generation, extended)
        view.mouseUp(with: try pointerEvent(.leftMouseUp, in: view, at: next))
    }

    func testPointerFocusOptInPreservesAnEditorWithinTheRegion() throws {
        let window = window()
        defer { window.close() }
        let view = try makeView("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 30).fill(.red).onTap { taps = taps + 1 }
        }.fillWidth().fillHeight()
        """, window: window)
        let container = NSView(frame: view.frame)
        window.contentView = container
        container.addSubview(view)
        let editor = NSTextView(frame: CGRect(x: 190, y: 260, width: 80, height: 80))
        editor.string = "selected text"
        container.addSubview(editor)
        let selection = NSRange(location: 0, length: 8)

        func click(_ point: CGPoint, modifiers: NSEvent.ModifierFlags = []) throws {
            view.mouseDown(with: try pointerEvent(.leftMouseDown, in: view, at: point, modifiers: modifiers))
            view.mouseUp(with: try pointerEvent(.leftMouseUp, in: view, at: point, modifiers: modifiers))
        }

        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.setSelectedRange(selection)
        try click(CGPoint(x: 20, y: 15))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))

        view.preservesPointerFocus = { $0.y < 40 }
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.setSelectedRange(selection)
        try click(CGPoint(x: 20, y: 15))
        try click(CGPoint(x: 95, y: 15))
        try click(CGPoint(x: 20, y: 15), modifiers: .control)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(2))

        try click(CGPoint(x: 95, y: 60))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(2))
    }

    func testWindowPointerFocusOptInPreservesTheEditorAndKeepsKeyboardFocus() throws {
        let app = NSApplication.shared
        let window = window()
        defer { window.close() }
        let view = try makeView("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 30).fill(.red).onTap { taps = taps + 1 }.id("gift")
        }.fillWidth().fillHeight()
        """, window: window)
        let container = NSView(frame: view.frame)
        window.contentView = container
        container.addSubview(view)
        let editor = NSTextView(frame: CGRect(x: 190, y: 260, width: 80, height: 80))
        editor.string = "selected text"
        container.addSubview(editor)
        window.orderBack(nil)
        try XCTSkipIf(window.windowNumber <= 0, "WindowServer is unavailable")

        view.preservesPointerFocus = { [weak view] point in
            guard let view, let gift = view.element(id: "gift") else { return false }
            return view.rect(of: gift).contains(point)
        }
        func enqueue(_ event: NSEvent, mask: NSEvent.EventTypeMask) throws -> NSEvent {
            app.postEvent(event, atStart: true)
            return try XCTUnwrap(app.nextEvent(matching: mask, until: .distantPast, inMode: .default, dequeue: true))
        }
        func click(at point: CGPoint) throws {
            window.sendEvent(try enqueue(pointerEvent(.leftMouseDown, in: view, at: point), mask: .leftMouseDown))
            window.sendEvent(try enqueue(pointerEvent(.leftMouseUp, in: view, at: point), mask: .leftMouseUp))
        }

        XCTAssertTrue(window.makeFirstResponder(editor))
        let selection = NSRange(location: 0, length: 8)
        editor.setSelectedRange(selection)
        try click(at: CGPoint(x: 20, y: 15))
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))

        try click(at: CGPoint(x: 95, y: 60))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertTrue(window.makeFirstResponder(editor))
        let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        let queuedTab = try enqueue(tab, mask: .keyDown)
        XCTAssertTrue(window.makeFirstResponder(view))
        view.keyDown(with: queuedTab)
        XCTAssertEqual(view.focused?.style.id, "gift")
    }

    func testStandaloneButtonKeepsItsMorphSourcePressedThroughActivation() throws {
        let frame = CGRect(x: 0, y: 0, width: 31, height: 29)
        let window = NonRetinaWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let document = try LoomCompiler.compile("""
        Rect().fill(.red).frame(width: 31, height: 29).pressScale(1.03)
            .onTap { emit("open") }.id("trigger")
        """)
        let view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), frame: frame, trust: .app, rendersInitially: false)
        view.scalesHostLayerOnPress = true
        view.adoptBacking(of: window)
        window.contentView = view
        view.updateNow()

        let source = try XCTUnwrap(view.layer)
        let trigger = try XCTUnwrap(view.element(id: "trigger")?.renderObject as? CALayer)
        var pressedAtActivation = false
        view.onEmit = { name, _ in
            if name == "open" {
                pressedAtActivation = source.animation(forKey: LoomView.pressScaleKey)?.isRemovedOnCompletion == false
            }
        }

        let point = CGPoint(x: 15, y: 15)
        view.mouseDown(with: try pointerEvent(.leftMouseDown, in: view, at: point))
        XCTAssertNil(trigger.animation(forKey: LoomView.pressScaleKey))
        let spring = try XCTUnwrap(source.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.3, accuracy: 0.0001)

        let target = try XCTUnwrap(spring.toValue as? NSValue).caTransform3DValue
        let center = CGPoint(x: 15 - source.bounds.width * source.anchorPoint.x, y: 14 - source.bounds.height * source.anchorPoint.y)
        let transformed = center.applying(CATransform3DGetAffineTransform(target))
        XCTAssertEqual(target.m11, 1.03, accuracy: 0.0001)
        XCTAssertEqual(target.m22, 1.03, accuracy: 0.0001)
        XCTAssertEqual(transformed.x, center.x, accuracy: 0.0001)
        XCTAssertEqual(transformed.y, center.y, accuracy: 0.0001)

        view.mouseUp(with: try pointerEvent(.leftMouseUp, in: view, at: point))
        XCTAssertTrue(pressedAtActivation)
        let release = try XCTUnwrap(source.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertTrue(release.isRemovedOnCompletion)
        let releasedTransform = try XCTUnwrap(release.toValue as? NSValue).caTransform3DValue
        XCTAssertTrue(CATransform3DIsIdentity(releasedTransform))
    }

    func testTopmostPressTargetOptInRejectsReleaseOverAnotherControl() throws {
        let window = window()
        defer { window.close() }
        let view = try makeView("""
        state body = 0
        state child = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .trailing) {
                Rect().frame(width: 30, height: 30).fill(.green)
                    .onTap { child = child + 1 }.id("child")
            }.background(.red).frame(width: 120, height: 50).onTap { body = body + 1 }.id("body")
        }.fillWidth().fillHeight()
        """, window: window)
        let body = try XCTUnwrap(view.element(id: "body"))
        let outer = CGPoint(x: 15, y: 25)
        let inner = CGPoint(x: 105, y: 25)

        func release(from down: CGPoint, to up: CGPoint) throws {
            view.mouseDown(with: try pointerEvent(.leftMouseDown, in: view, at: down))
            view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: up))
            view.mouseUp(with: try pointerEvent(.leftMouseUp, in: view, at: up))
        }

        try release(from: outer, to: inner)
        XCTAssertEqual(view.runtime.value(of: "body"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "child"), .int(0))

        view.requiresTopmostPressTarget = { $0 === body }
        try release(from: outer, to: inner)
        XCTAssertEqual(view.runtime.value(of: "body"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "child"), .int(0))

        try release(from: outer, to: CGPoint(x: 35, y: 25))
        try release(from: inner, to: inner)
        try release(from: inner, to: outer)
        XCTAssertEqual(view.runtime.value(of: "body"), .int(2))
        XCTAssertEqual(view.runtime.value(of: "child"), .int(1))
    }

    private final class PointerWindow: NSWindow {
        var cursor = CGPoint.zero
        override var mouseLocationOutsideOfEventStream: NSPoint { cursor }
    }

    func testWindowLongPressUsesHalfOpenNativeSlopAndCurrentTarget() throws {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        let window = PointerWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = try makeView("""
        state taps = 0
        state holds = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .trailing) {
                Rect().frame(width: 20, height: 30).fill(.green).onTap {}.id("nested")
            }.background(.red).frame(width: 80, height: 30)
                .onTap { taps = taps + 1 }.onLongPress { holds = holds + 1 }.id("target")
        }.fillWidth().fillHeight()
        """, window: window)
        let container = NSView(frame: frame)
        window.contentView = container
        container.addSubview(view)
        let savedDelay = LoomView.longPressDelay
        LoomView.longPressDelay = 0.025
        defer { LoomView.longPressDelay = savedDelay }
        let target = try XCTUnwrap(view.element(id: "target"))
        view.requiresTopmostPressTarget = { $0 === target }
        let center = CGPoint(x: 20, y: 15)
        let edge = CGPoint(x: 0.75, y: 15)
        let nestedEdge = CGPoint(x: 59.25, y: 15)

        let savedSchedule = LoomView.scheduleLongPressWork
        var pendingLongPress: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pendingLongPress = item }
        defer { LoomView.scheduleLongPressWork = savedSchedule }

        func hold(at point: CGPoint, actualDelta: CGPoint, deliverEvent: Bool,
                  coveredByNativeButton: Bool = false, coveringRelease: Bool = false, waitForDeadline: Bool = true,
                  moveWindow: Bool = false, releaseModifiers: NSEvent.ModifierFlags = [],
                  expectLongPress: Bool, expectTap: Bool? = nil) throws {
            let taps = view.runtime.value(of: "taps")?.asInt ?? 0
            let holds = view.runtime.value(of: "holds")?.asInt ?? 0
            pendingLongPress = nil
            let down = try pointerEvent(.leftMouseDown, in: view, at: point)
            window.cursor = down.locationInWindow
            view.mouseDown(with: down)
            window.cursor = CGPoint(x: down.locationInWindow.x + actualDelta.x, y: down.locationInWindow.y + actualDelta.y)
            if deliverEvent {
                let draggedPoint = view.convert(window.cursor, from: nil)
                view.mouseDragged(with: try pointerEvent(.leftMouseDragged, in: view, at: draggedPoint))
            }
            let button = coveredByNativeButton ? NSButton(frame: CGRect(origin: .zero, size: CGSize(width: 12, height: 12))) : nil
            if let button {
                let point = container.convert(window.cursor, from: nil)
                button.setFrameOrigin(CGPoint(x: point.x - 6, y: point.y - 6))
                container.addSubview(button)
                XCTAssertTrue(container.hitTest(container.convert(point, to: container.superview)) === button)
            }
            if waitForDeadline, let item = pendingLongPress, !item.isCancelled {
                item.perform()
            }
            let initialWindowOrigin = window.frame.origin
            if moveWindow {
                window.setFrameOrigin(CGPoint(x: initialWindowOrigin.x + 20, y: initialWindowOrigin.y))
            }
            if !coveringRelease { button?.removeFromSuperview() }
            window.cursor = down.locationInWindow
            view.mouseUp(with: try pointerEvent(.leftMouseUp, in: view, at: point, modifiers: releaseModifiers))
            button?.removeFromSuperview()
            if moveWindow { window.setFrameOrigin(initialWindowOrigin) }
            let shouldTap = expectTap ?? !expectLongPress
            XCTAssertEqual(view.runtime.value(of: "taps"), .int(taps + (shouldTap ? 1 : 0)))
            XCTAssertEqual(view.runtime.value(of: "holds"), .int(holds + (expectLongPress ? 1 : 0)))
        }

        try hold(at: center, actualDelta: CGPoint(x: -2, y: 0), deliverEvent: true, expectLongPress: true)
        view.usesWindowPointerForPressTarget = { $0 === target }
        try hold(at: center, actualDelta: .zero, deliverEvent: false, expectLongPress: true)
        try hold(at: center, actualDelta: CGPoint(x: 2, y: 0), deliverEvent: false, expectLongPress: true)
        try hold(at: center, actualDelta: CGPoint(x: -2, y: 0), deliverEvent: true, expectLongPress: false)
        try hold(at: center, actualDelta: CGPoint(x: 0, y: 2), deliverEvent: true, expectLongPress: true)
        try hold(at: center, actualDelta: CGPoint(x: 0, y: -2), deliverEvent: true, expectLongPress: false)
        try hold(at: center, actualDelta: CGPoint(x: 3, y: 0), deliverEvent: false, expectLongPress: false)
        try hold(at: edge, actualDelta: CGPoint(x: -1.5, y: 0), deliverEvent: true, expectLongPress: false)
        try hold(at: nestedEdge, actualDelta: CGPoint(x: 1.5, y: 0), deliverEvent: true, expectLongPress: false)
        try hold(at: center, actualDelta: .zero, deliverEvent: false, coveredByNativeButton: true, expectLongPress: false)
        try hold(at: center, actualDelta: .zero, deliverEvent: false, coveredByNativeButton: true,
                 coveringRelease: true, waitForDeadline: false, expectLongPress: false, expectTap: false)
        try hold(at: center, actualDelta: .zero, deliverEvent: false, coveredByNativeButton: true,
                 coveringRelease: true, expectLongPress: false, expectTap: false)
        try hold(at: center, actualDelta: .zero, deliverEvent: false, waitForDeadline: false, moveWindow: true,
                 expectLongPress: false, expectTap: false)
        try hold(at: center, actualDelta: .zero, deliverEvent: false, waitForDeadline: false, releaseModifiers: .control,
                 expectLongPress: false, expectTap: false)
    }

    func testWindowLongPressRejectsInactiveTargetAndChangedWindow() throws {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        let window = PointerWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let replacement = self.window()
        defer {
            window.close()
            replacement.close()
        }
        let view = try makeView("""
        state hidden = false
        state disabled = false
        state holds = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 30).fill(.red).hidden(hidden).disabled(disabled)
                .onTap {}.onLongPress { holds = holds + 1 }.id("target")
        }.fillWidth().fillHeight()
        """, window: window)
        let savedSchedule = LoomView.scheduleLongPressWork
        var pendingLongPress: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pendingLongPress = item }
        defer { LoomView.scheduleLongPressWork = savedSchedule }
        view.usesWindowPointerForPressTarget = { $0.style.id == "target" }
        let point = CGPoint(x: 20, y: 15)

        let transitions: [() -> Void] = [
            {
                view.runtime.set("hidden", .bool(true))
                view.updateNow()
            },
            {
                view.runtime.set("disabled", .bool(true))
                view.updateNow()
            },
            { view.isHidden = true },
            { window.contentView = NSView(frame: frame) },
            { replacement.contentView = view },
        ]
        for transition in transitions {
            window.contentView = view
            view.isHidden = false
            view.runtime.set("hidden", .bool(false))
            view.runtime.set("disabled", .bool(false))
            view.updateNow()
            pendingLongPress = nil
            let down = try pointerEvent(.leftMouseDown, in: view, at: point)
            window.cursor = down.locationInWindow
            view.mouseDown(with: down)
            transition()
            if let item = pendingLongPress, !item.isCancelled { item.perform() }
            XCTAssertEqual(view.runtime.value(of: "holds"), .int(0))
        }
    }

    func testProxySitsOverTheElementAndFollowsIt() throws {
        let window = window()
        let view = try makeView(source, window: window)
        let e = try XCTUnwrap(view.element(id: "thumb"))
        let proxy = try XCTUnwrap(view.interactionView(id: "thumb"))
        XCTAssertEqual(proxy.frame, view.rect(of: e))
        XCTAssertTrue(proxy.superview === view)
        XCTAssertNil(proxy.hitTest(NSPoint(x: proxy.frame.midX, y: proxy.frame.midY)))
        view.runtime.set("shift", .int(15))
        view.updateNow()
        XCTAssertTrue(view.interactionView(id: "thumb") === proxy, "one proxy per element")
        XCTAssertEqual(proxy.frame, view.rect(of: e))
        XCTAssertEqual(proxy.frame.minY, 35)
        XCTAssertNil(view.interactionView(id: "missing"))
        window.contentView = nil
        window.close()
    }

    func testModalMorphHoldsAndRestoresADrawnRowAfterItsLayoutChanges() throws {
        let reduceMotion = LoomModalMorph.reduceMotion
        LoomModalMorph.reduceMotion = { false }
        defer { LoomModalMorph.reduceMotion = reduceMotion }

        for offset in [30, 900] {
            let window = window()
            defer { window.close() }
            let view = try makeView("""
            state offset = 0
            state title = "Balance"
            VStack(spacing: 0) {
                HStack { Text("Another row"); Spacer() }
                    .frame(width: 140, height: 40).background(.blue).id("neighbor")
                Spacer().frame(height: offset)
                HStack { Text(title); Spacer() }
                    .frame(width: 140, height: 40).background(.red).cornerRadius(20).id("row")
            }
            """, window: window)
            let parent = NSView(frame: view.frame)
            window.contentView = parent
            parent.addSubview(view)
            view.updateNow()
            let source = { [weak view] in view?.interactionView(id: "row") }
            let rowLayer = try XCTUnwrap(view.element(id: "row")?.renderObject as? CALayer)
            let neighborLayer = try XCTUnwrap(view.element(id: "neighbor")?.renderObject as? CALayer)
            XCTAssertEqual(source()?.layer?.cornerRadius, 20)
            let initialFrame = try XCTUnwrap(source()?.frame)

            let modal = LoomModalView.present(NSView(), size: NSSize(width: 180, height: 120), in: parent, morphFrom: source)
            XCTAssertTrue(modal.subviews.contains { $0.layer?.animation(forKey: "modalMorph.position") != nil })
            XCTAssertTrue(rowLayer.isHidden)
            XCTAssertFalse(neighborLayer.isHidden)

            view.runtime.set("offset", .int(offset))
            view.runtime.set("title", .string("Updated balance"))
            view.updateNow()
            XCTAssertTrue(view.interactionHidden.contains("row"))

            let updatedRow = try XCTUnwrap(view.element(id: "row"))
            let updatedFrame = view.rect(of: updatedRow)
            XCTAssertNotEqual(updatedFrame, initialFrame)
            let remainsVisible = updatedFrame.intersects(view.bounds)
            XCTAssertEqual(remainsVisible, offset == 30)
            if remainsVisible {
                XCTAssertEqual(source()?.frame, updatedFrame)
                XCTAssertTrue((updatedRow.renderObject as? CALayer)?.isHidden == true)
            } else {
                XCTAssertNil(source())
                XCTAssertTrue(view.interactionProxies["row"]?.superview === view)
            }

            modal.close()
            if remainsVisible {
                let morphLayer = try XCTUnwrap(modal.subviews.first { $0.layer?.animation(forKey: "modalMorph.position") != nil }?.layer)
                let position = morphLayer.animation(forKey: "modalMorph.position") as? CAKeyframeAnimation
                let target = modal.convert(updatedFrame, from: view)
                XCTAssertEqual((position?.values?.last as? NSValue)?.pointValue, NSPoint(
                    x: target.minX + target.width * morphLayer.anchorPoint.x,
                    y: target.minY + target.height * morphLayer.anchorPoint.y
                ))
            }
            let deadline = Date().addingTimeInterval(5)
            while modal.superview != nil, Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            XCTAssertNil(modal.superview)
            XCTAssertFalse(view.interactionHidden.contains("row"))

            view.runtime.set("offset", .int(0))
            view.updateNow()
            XCTAssertEqual(source()?.frame, initialFrame)
            let restoredLayer = try XCTUnwrap(view.element(id: "row")?.renderObject as? CALayer)
            XCTAssertFalse(restoredLayer.isHidden)
            XCTAssertFalse(neighborLayer.isHidden)
        }
    }

    func testCopyIsASnapshotOfTheElementTopSideUp() throws {
        let window = window()
        let view = try makeView(source, window: window)
        let proxy = try XCTUnwrap(view.interactionView(id: "thumb"))
        let copy = try XCTUnwrap(proxy.copy() as? NSView)
        XCTAssertEqual(copy.frame.size, proxy.frame.size)
        let contents = try XCTUnwrap(copy.layer?.contents)
        XCTAssertEqual(CFGetTypeID(contents as CFTypeRef), CGImage.typeID)
        let image = contents as! CGImage
        let top = rgba(image, x: 4, y: 2)
        let bottom = rgba(image, x: 4, y: image.height - 3)
        XCTAssertGreaterThan(top[0], 200)
        XCTAssertLessThan(top[1], 120)
        XCTAssertGreaterThan(bottom[1], 120)
        XCTAssertLessThan(bottom[0], 120)
        window.contentView = nil
        window.close()
    }

    private let conditionalSource = """
    state shown = true
    VStack(spacing: 0) {
        Rect().frame(width: 100, height: 20).id("anchor")
        Rect().frame(width: 100, height: 20).id("extra")
        if shown { Rect().frame(width: 40, height: 40).fill(.red).id("tile") }
    }
    """

    private func unmountTile(_ view: LoomView) {
        view.runtime.set("shown", .bool(false))
        view.updateNow()
    }

    func testProxyIsReusedWhileItsElementExists() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let proxy = try XCTUnwrap(view.interactionView(id: "tile"))
        let other = try XCTUnwrap(view.interactionView(id: "anchor"))
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        XCTAssertTrue(view.interactionView(id: "tile") === proxy)
        XCTAssertTrue(view.interactionView(id: "anchor") === other)
        XCTAssertEqual(view.interactionProxies.count, 2)
        XCTAssertTrue(proxy.superview === view)
    }

    func testProxyIsRemovedWhenItsMissingElementIsAskedFor() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let tile = try XCTUnwrap(view.interactionView(id: "tile"))
        let anchor = try XCTUnwrap(view.interactionView(id: "anchor"))
        unmountTile(view)
        XCTAssertNotNil(view.interactionProxies["tile"], "nothing is pruned during a render")
        XCTAssertNil(view.interactionView(id: "tile"))
        XCTAssertNil(view.interactionProxies["tile"])
        XCTAssertNil(tile.superview)
        XCTAssertTrue(view.interactionProxies["anchor"] === anchor)
        XCTAssertTrue(anchor.superview === view)
    }

    func testStaleProxiesArePrunedWhenANewOneIsCreated() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let tile = try XCTUnwrap(view.interactionView(id: "tile") as? LoomInteractionView)
        let anchor = try XCTUnwrap(view.interactionView(id: "anchor"))
        unmountTile(view)
        XCTAssertTrue(view.interactionProxies["tile"] === tile)
        _ = view.interactionView(id: "extra")
        XCTAssertEqual(Set(view.interactionProxies.keys), ["anchor", "extra"])
        XCTAssertTrue(view.interactionProxies["anchor"] === anchor)
        XCTAssertNil(tile.superview)
        XCTAssertNil(tile.host)
    }

    func testHeldProxyIsKeptUntilReleasedThenPrunedByTheNextCreation() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let tile = try XCTUnwrap(view.interactionView(id: "tile"))
        tile.isHidden = true
        unmountTile(view)
        _ = view.interactionView(id: "anchor")
        XCTAssertTrue(view.interactionProxies["tile"] === tile)
        XCTAssertTrue(tile.superview === view)
        tile.isHidden = false
        _ = view.interactionView(id: "extra")
        XCTAssertNil(view.interactionProxies["tile"])
        XCTAssertNil(tile.superview)
    }

    func testOpacityHeldProxySurvivesItsUnmount() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let tile = try XCTUnwrap(view.interactionView(id: "tile"))
        tile.layer?.opacity = 0
        unmountTile(view)
        _ = view.interactionView(id: "anchor")
        _ = view.interactionView(id: "extra")
        XCTAssertTrue(view.interactionProxies["tile"] === tile)
        XCTAssertTrue(tile.superview === view)
        tile.layer?.opacity = 1
        _ = view.interactionView(id: "tile")
        XCTAssertNil(view.interactionProxies["tile"])
    }

    func testCallerHoldingAPrunedProxyDoesNotCrash() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let proxy = try XCTUnwrap(view.interactionView(id: "tile") as? LoomInteractionView)
        unmountTile(view)
        XCTAssertNil(view.interactionView(id: "tile"))
        XCTAssertNil(view.interactionProxies["tile"])
        XCTAssertNil(proxy.elementSnapshot)
        _ = proxy.copy()
        proxy.isHidden = true
        proxy.isHidden = false
        proxy.layer?.opacity = 0
        proxy.layer?.opacity = 1
        XCTAssertTrue(view.interactionHidden.isEmpty, "an orphan never holds its former element")
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let fresh = try XCTUnwrap(view.interactionView(id: "tile"))
        XCTAssertFalse(fresh === proxy)
        XCTAssertTrue(fresh.superview === view)
    }

    func testProxyOfAnElementHiddenForATransitionSurvivesItsUnmount() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView(conditionalSource, window: window)
        let proxy = try XCTUnwrap(view.interactionView(id: "tile"))
        view.setInteractionHidden(true, id: "tile")
        unmountTile(view)
        XCTAssertNil(view.interactionView(id: "tile"))
        _ = view.interactionView(id: "anchor")
        XCTAssertTrue(view.interactionProxies["tile"] === proxy)
        XCTAssertTrue(proxy.superview === view)
        view.setInteractionHidden(false, id: "tile")
        XCTAssertNil(view.interactionProxies["tile"])
    }

    func testProxyOfARetiredLazyRowIsReusedWhenTheRowIsRealisedAgain() throws {
        let window = window()
        defer { window.contentView = nil; window.close() }
        let view = try makeView("""
        state rows = map(range(200), i => ["id": i + 1])
        ScrollView {
            List { for r in rows key r.id { Text("Row \\(r.id)").frame(height: 30).fillWidth().id("r-\\(r.id)") } }
        }.id("s")
        """, window: window)
        view.lazyKeep = 0
        let scroll = try XCTUnwrap(view.element(id: "s"))
        let proxy = try XCTUnwrap(view.interactionView(id: "r-1"))
        view.scroll(scroll, toOffset: 150 * 30, animated: false)
        view.updateNow()
        XCTAssertNotNil(view.element(id: "r-151"))
        let deadline = Date().addingTimeInterval(5)
        while view.element(id: "r-1") != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(view.element(id: "r-1"))
        XCTAssertTrue(view.interactionProxies["r-1"] === proxy, "nothing is pruned while rows retire")
        view.scroll(scroll, toOffset: 0, animated: false)
        view.updateNow()
        XCTAssertTrue(view.interactionView(id: "r-1") === proxy)
        XCTAssertTrue(proxy.superview === view)
    }

    func testCopyOfLayerlessStackKeepsSquareCorners() throws {
        let window = window()
        defer { window.close() }
        let view = try makeView("""
        VStack {
            Rect().frame(width: 60, height: 40).fill(.red)
        }.cornerRadius(12).id("thumb")
        """, window: window)
        let element = try XCTUnwrap(view.element(id: "thumb"))
        XCTAssertEqual(element.style.cornerRadius, 12)
        XCTAssertNil(element.renderObject)
        let proxy = try XCTUnwrap(view.interactionView(id: "thumb"))
        let copy = try XCTUnwrap(proxy.copy() as? NSView)
        let layer = try XCTUnwrap(copy.layer)
        XCTAssertNotNil(layer.contents)
        XCTAssertEqual(layer.cornerRadius, 0)
    }

    func testHiddenElementStaysHiddenAcrossUpdatesUntilShown() throws {
        let window = window()
        let images = FakeImageSource()
        let view = try makeView("""
        state shift = 0
        VStack(spacing: 0) { Rect().frame(width: 100, height: 20 + shift); Image("peer:7").frame(width: 40, height: 40).id("thumb") }
        """, window: window, images: images)
        let layer = try XCTUnwrap(view.element(id: "thumb")?.renderObject as? CALayer)
        view.setInteractionHidden(true, id: "thumb")
        XCTAssertTrue(layer.isHidden)
        let proxy = try XCTUnwrap(view.interactionView(id: "thumb") as? LoomInteractionView)
        XCTAssertTrue(proxy.elementSnapshot === FakeImageSource.image("peer:7"), "an image element snapshots as its own contents")
        view.runtime.set("shift", .int(5))
        view.updateNow()
        XCTAssertTrue((view.element(id: "thumb")?.renderObject as? CALayer)?.isHidden == true)
        XCTAssertEqual(view.interactionView(id: "thumb")?.frame, view.rect(of: try XCTUnwrap(view.element(id: "thumb"))))
        view.setInteractionHidden(false, id: "thumb")
        XCTAssertFalse((view.element(id: "thumb")?.renderObject as? CALayer)?.isHidden ?? true)
        XCTAssertTrue(view.interactionProxies.isEmpty)
        window.contentView = nil
        window.close()
    }
}

private final class NonRetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 1 }
}
