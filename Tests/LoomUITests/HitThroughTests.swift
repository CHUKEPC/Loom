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

final class HitThroughTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> (LoomView, NSView, FlippedContainer) {
        let size = NSSize(width: 300, height: 200)
        let doc = try LoomCompiler.compile(source)
        let container = FlippedContainer(frame: NSRect(origin: .zero, size: size))
        let below = NSView(frame: container.bounds)
        container.addSubview(below)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: container.bounds, trust: .app)
        view.backgroundToken = "clear"
        view.passesThroughUnpainted = true
        view.media = { _, _ in Box() }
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

    func testAHitThroughViewAndItsSubtreeLetClicksReachTheViewBelow() throws {
        let (view, below, container) = try makeView("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).background("#ff0000").margin(leading: 10, top: 10).id("solid")
            Rect().frame(width: 40, height: 40).background("#00ff00").hitThrough().margin(leading: 60, top: 10).id("through")
            ZStack(alignment: .topLeading) {
                Rect().frame(width: 40, height: 40).background("#0000ff")
            }.hitThrough().margin(leading: 110, top: 10).id("group")
            Rect().frame(width: 40, height: 40).background("#ff00ff").hitThrough(false).margin(leading: 160, top: 10).id("off")
        }.frame(width: 300, height: 200)
        """)
        XCTAssertTrue(hit(container, CGPoint(x: 30, y: 30)) === view)
        XCTAssertTrue(hit(container, CGPoint(x: 80, y: 30)) === below)
        XCTAssertTrue(hit(container, CGPoint(x: 130, y: 30)) === below)
        XCTAssertTrue(hit(container, CGPoint(x: 180, y: 30)) === view)
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 80, y: 30)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 130, y: 30)))
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 180, y: 30)))
    }

    func testARaisedHitThroughSubtreeIsNotPainted() throws {
        let (view, _, _) = try makeView("""
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rect().frame(width: 100, height: 40).background("#000000").hitThrough().margin(top: 10)
                Rect().frame(width: 40, height: 40).background("#000000").margin(leading: 150, top: 10)
            }.frame(width: 300, height: 60).aboveNatives().id("raised")
        }.frame(width: 300, height: 200)
        """)
        var raised: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "raised" { raised = $0 } }
        let root = try XCTUnwrap(raised)
        XCTAssertFalse(Renderer.paintedHit(root, CGPoint(x: 50, y: 30)))
        XCTAssertTrue(Renderer.paintedHit(root, CGPoint(x: 170, y: 30)))
    }
}
