import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class OffMainShapingTests: XCTestCase {
    private func make(_ source: String) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func settle(_ view: LoomView) {
        let limit = Date().addingTimeInterval(3)
        while view.hasPendingUpdate, Date() < limit {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
        XCTAssertFalse(view.hasPendingUpdate)
    }

    private func text(_ view: LoomView, id: String) -> (Element, TextLayer)? {
        var found: (Element, TextLayer)?
        view.runtime.root.forEachDescendant { e in
            if e.style.id == id, let l = e.renderObject as? TextLayer { found = (e, l) }
        }
        return found
    }

    private let source = """
    state info = "SMS sent. We will call you in 1:30"
    state rows = 1
    VStack(spacing: 8, alignment: .leading) {
        Text(info).id("info").color(.secondary).padding(h: 10)
        for i in range(rows) key i { Text("Row \\(i)").id("row\\(i)") }
        Spacer()
    }.padding(10)
    """

    func testSourceUpdateShapesOffMainAndRendersTheNewText() throws {
        let (view, window) = try make(source)
        defer { window.close() }
        let before = TextRasterizer.shared.rendered
        view.runtime.set("info", .string("SMS sent. We will call you in 1:29"))
        XCTAssertTrue(view.hasPendingUpdate)
        settle(view)
        guard let (e, layer) = text(view, id: "info") else { return XCTFail("no text layer") }
        XCTAssertEqual((e.textLayout as? TextBox)?.string as String?, "SMS sent. We will call you in 1:29")
        XCTAssertTrue(layer.box === e.textLayout as? TextBox)
        XCTAssertTrue(layer.hasGlyphs)
        XCTAssertEqual(TextRasterizer.shared.rendered, before, "the new text was rasterized off the main thread")
    }

    func testOffMainResultMatchesSynchronousUpdate() throws {
        let (a, wa) = try make(source)
        let (b, wb) = try make(source)
        defer { wa.close(); wb.close() }
        b.shapesOffMain = false
        for v in [a, b] {
            v.runtime.set("info", .string("A much longer text that wraps onto a second line in this narrow column, 1:29"))
            v.runtime.set("rows", .int(3))
        }
        settle(a)
        settle(b)
        for id in ["info", "row0", "row1", "row2"] {
            guard let (ea, la) = text(a, id: id), let (eb, lb) = text(b, id: id) else { return XCTFail("missing \(id)") }
            XCTAssertEqual(ea.frame, eb.frame, id)
            XCTAssertEqual(la.frame, lb.frame, id)
            XCTAssertEqual((ea.textLayout as? TextBox)?.string as String?, (eb.textLayout as? TextBox)?.string as String?, id)
        }
    }

    func testScrollDuringDeferredUpdateCompletesItFirst() throws {
        let (view, window) = try make(source)
        defer { window.close() }
        view.runtime.set("info", .string("Changed while scrolling"))
        view.runtime.set("rows", .int(0))
        RunLoop.current.run(mode: .default, before: Date())
        view.updateNow()
        XCTAssertEqual((text(view, id: "info")?.0.textLayout as? TextBox)?.string as String?, "Changed while scrolling")
        XCTAssertNil(text(view, id: "row0"))
        settle(view)
    }

    func testDeferredUpdateReleasesTheView() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let (view, window) = try make(source)
            weakView = view
            view.runtime.set("info", .string("Closing"))
            RunLoop.current.run(mode: .default, before: Date())
            window.contentView = nil
            window.close()
        }
        let limit = Date().addingTimeInterval(2)
        while weakView != nil, Date() < limit { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertNil(weakView)
    }
}
