import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class FakeInput: LoomNativeTextInput {
    static var created = 0
    let field = NSTextField()
    var shakes = 0
    var onSubmit: ((String) -> Void)?
    var view: NSView { field }
    var responder: NSResponder? { field }

    init() { FakeInput.created += 1 }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if field.stringValue != element.style.text { field.stringValue = element.style.text }
    }

    func frame(for rect: CGRect) -> CGRect { rect.insetBy(dx: -5, dy: -8) }

    func shake() { shakes += 1 }
}

final class LazyTextFieldTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    private let source = """
    state a = "hello"
    state b = ""
    VStack {
        Text("x")
        TextField("first", text: $a).id("a").frame(height: 16).onTap { emit("submit", "a") }
        TextField("second", text: $b).id("b").frame(height: 16)
    }
    """

    private var previews: [String] = []

    private func context(lazy: Bool) -> LoomUIContext {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.nativeControls = [.textField]
        context.makeNativeControl = { element, _ in element.kind == .textField ? FakeInput() : nil }
        if lazy {
            context.previewNativeControl = { [weak self] element, size, scale in
                self?.previews.append(element.style.text.isEmpty ? element.style.placeholder : element.style.text)
                if element.style.text == "declined" { return nil }
                let frame = CGRect(origin: .zero, size: size).insetBy(dx: -5, dy: -8)
                let ctx = CGContext(data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
                return LoomNativePreview(frame: frame, image: ctx?.makeImage())
            }
        }
        return context
    }

    func makeView(lazy: Bool = true) throws -> (LoomView, NSWindow) {
        let doc = try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: context(lazy: lazy), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func fieldLayer(_ view: LoomView, _ id: String) -> FieldLayer? {
        view.element(id: id)?.renderObject as? FieldLayer
    }

    func testAFieldWhosePreviewIsDeclinedGetsTheNativeControlAndLosesItsOldPreview() throws {
        FakeInput.created = 0
        let (view, window) = try makeView()
        defer { window.close() }
        XCTAssertNotNil(fieldLayer(view, "a")?.previewFrame)
        view.runtime.set("a", .string("declined"))
        view.updateNow()
        XCTAssertNil(fieldLayer(view, "a")?.previewFrame, "a preview the control can't match is removed, not left under the native view")
        XCTAssertNil(fieldLayer(view, "a")?.preview)
        XCTAssertEqual(FakeInput.created, 1, "the field falls back to its native control")
        XCTAssertNotNil(fieldLayer(view, "b")?.previewFrame, "other fields keep their previews")
    }

    func testFieldsAreDrawnUntilFocused() throws {
        FakeInput.created = 0
        let (view, window) = try makeView()
        defer { window.close() }
        XCTAssertEqual(FakeInput.created, 0)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertEqual(previews.sorted(), ["hello", "second"])
        XCTAssertNotNil(fieldLayer(view, "a")?.previewFrame)
        XCTAssertTrue(view.hasTextInput)
        XCTAssertEqual(FakeInput.created, 0)
        view.runtime.set("a", .string("changed"))
        view.updateNow()
        XCTAssertEqual(previews.last, "changed")
        XCTAssertEqual(FakeInput.created, 0)
    }

    func testHasEnteredTextFollowsFieldText() throws {
        let (view, window) = try makeView()
        defer { window.close() }
        XCTAssertTrue(view.hasEnteredText)
        view.runtime.set("a", .string(""))
        view.updateNow()
        XCTAssertFalse(view.hasEnteredText)
        XCTAssertTrue(view.focusField(id: "b"))
        view.runtime.set("b", .string("typed"))
        view.updateNow()
        XCTAssertTrue(view.hasEnteredText)
    }

    func testFocusFieldCreatesOnlyThatField() throws {
        FakeInput.created = 0
        let (view, window) = try makeView()
        defer { window.close() }
        XCTAssertTrue(view.focusField(id: "b"))
        XCTAssertEqual(FakeInput.created, 1)
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertNil(fieldLayer(view, "b")?.previewFrame)
        XCTAssertNotNil(fieldLayer(view, "a")?.previewFrame)
        let field = try XCTUnwrap(view.subviews.first as? NSTextField)
        XCTAssertTrue(window.firstResponder === field || window.firstResponder === field.currentEditor())
        view.runtime.set("b", .string("typed"))
        view.updateNow()
        XCTAssertEqual(field.stringValue, "typed")
        XCTAssertEqual(FakeInput.created, 1)
        XCTAssertNil(fieldLayer(view, "b")?.previewFrame)
    }

    func testFirstResponderShakeAndThemeKeepCreatedFields() throws {
        FakeInput.created = 0
        let (view, window) = try makeView()
        defer { window.close() }
        let first = try XCTUnwrap(view.firstTextInputResponder() as? NSTextField)
        XCTAssertEqual(first.stringValue, "hello")
        XCTAssertEqual(FakeInput.created, 1)
        view.shake(id: "b")
        XCTAssertEqual(FakeInput.created, 2)
        view.theme = .dark
        XCTAssertEqual(FakeInput.created, 2)
        XCTAssertNil(fieldLayer(view, "a")?.previewFrame)
        XCTAssertNil(fieldLayer(view, "b")?.previewFrame)
    }

    func testClickOnDrawnFieldCreatesItWithoutSubmitting() throws {
        FakeInput.created = 0
        let (view, window) = try makeView()
        defer { window.close() }
        var emitted: [String] = []
        view.onEmit = { name, _ in emitted.append(name) }
        let layer = try XCTUnwrap(fieldLayer(view, "a"))
        let frame = try XCTUnwrap(layer.previewFrame)
        let p = layer.convert(CGPoint(x: frame.midX, y: frame.midY), to: view.content)
        XCTAssertNotNil(view.lazyField(at: p))
        XCTAssertEqual(view.textCursor(at: p), .iBeam)
        let location = view.convert(p, to: nil)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: false)
        view.mouseDown(with: down)
        XCTAssertEqual(FakeInput.created, 1)
        XCTAssertEqual(emitted, [])
        XCTAssertNil(view.lazyField(at: p))
    }

    func testWithoutPreviewFieldsAreCreatedAtOnce() throws {
        FakeInput.created = 0
        let (view, window) = try makeView(lazy: false)
        defer { window.close() }
        XCTAssertEqual(FakeInput.created, 2)
        XCTAssertEqual(view.subviews.count, 2)
    }

    func testPreviewUpdatesWhenForegroundColorChanges() throws {
        FakeInput.created = 0
        let colored = """
        state a = "150"
        state bad = false
        VStack {
            TextField("amount", text: $a).id("a").color(bad ? "red" : "text").frame(height: 16)
        }
        """
        let doc = try LoomCompiler.compile(colored)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var seen: [ColorRef?] = []
        var ctx = context(lazy: true)
        ctx.previewNativeControl = { element, size, scale in
            seen.append(element.effectiveForeground)
            let frame = CGRect(origin: .zero, size: size).insetBy(dx: -5, dy: -8)
            let cg = CGContext(data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
            return LoomNativePreview(frame: frame, image: cg?.makeImage())
        }
        let view = LoomView(document: doc, context: ctx, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = view
        view.updateNow()
        defer { window.close() }
        XCTAssertEqual(seen, [.token("text")])
        XCTAssertEqual(FakeInput.created, 0)
        view.runtime.set("bad", .bool(true))
        view.updateNow()
        XCTAssertEqual(seen, [.token("text"), .token("red")])
        XCTAssertEqual(FakeInput.created, 0)
    }
}

extension EngineLeakTests {
    func testLazyTextFieldsAndTheirNativeControlsAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakField: NSView?
        weak var weakLayer: FieldLayer?
        try autoreleasepool {
            let lab = LazyTextFieldTests()
            let (view, window) = try lab.makeView()
            XCTAssertTrue(view.focusField(id: "a"))
            weakView = view
            weakField = view.subviews.first
            weakLayer = lab.fieldLayer(view, "b")
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while (weakView != nil || weakField != nil || weakLayer != nil) && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakField)
        XCTAssertNil(weakLayer)
    }
}
