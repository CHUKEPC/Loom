import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NativeControlRetireTests: XCTestCase {
    private final class ReentrantInput: LoomNativeTextInput {
        static var onDeinit: (() -> Void)?
        let field = NSTextField()
        var onSubmit: ((String) -> Void)?
        var view: NSView { field }
        var responder: NSResponder? { field }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func frame(for rect: CGRect) -> CGRect { rect }
        func shake() {}
        deinit { ReentrantInput.onDeinit?() }
    }

    override func tearDown() {
        ReentrantInput.onDeinit = nil
        super.tearDown()
    }

    func testAControlWhoseDeinitUpdatesTheViewIsReleasedAfterTheUpdate() throws {
        let source = """
        state show = true
        state typed = "a"
        VStack {
            if show {
                TextField("first", text: $typed).id("first").frame(height: 16)
            }
            Text("tail").id("tail")
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.nativeControls = [.textField]
        context.makeNativeControl = { element, _ in element.kind == .textField ? ReentrantInput() : nil }
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        XCTAssertEqual(view.natives.count, 1)

        var reentered = 0
        ReentrantInput.onDeinit = { [weak view] in
            reentered += 1
            view?.updateNow()
        }
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertEqual(view.natives.count, 0)
        XCTAssertEqual(reentered, 0)

        let drained = expectation(description: "retired controls released on the next turn")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(reentered, 1)
        window.close()
    }
}
