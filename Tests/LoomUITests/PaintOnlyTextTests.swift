import XCTest
import AppKit
import LoomCore
import LoomCompiler
@testable import LoomUI

final class PaintOnlyTextTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        view.updateNow()
        return view
    }

    private func box(_ view: LoomView, _ id: String) throws -> TextBox {
        let e = try XCTUnwrap(view.element(id: id))
        return try XCTUnwrap(e.textLayout as? TextBox)
    }

    private func layerBox(_ view: LoomView, _ id: String) throws -> TextBox? {
        let e = try XCTUnwrap(view.element(id: id))
        return (e.renderObject as? TextLayer)?.box
    }

    private func attribute(_ box: TextBox, _ name: NSAttributedString.Key) -> Any? {
        for line in box.lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let v = attributes[name.rawValue as NSString] { return v }
            }
        }
        return nil
    }

    private func colors(_ box: TextBox) -> [CGColor] {
        var out: [CGColor] = []
        for line in box.lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let value = attributes[NSAttributedString.Key.foregroundColor.rawValue as NSString] ?? attributes[kCTForegroundColorAttributeName as NSString]
                if let c = value as? NSColor { out.append(c.cgColor) } else if let value, CFGetTypeID(value as CFTypeRef) == CGColor.typeID { out.append(value as! CGColor) }
            }
        }
        return out
    }

    func testStrikethroughToggleRebuildsTheBox() throws {
        let view = try view("""
        state done = false
        VStack { Text("Buy milk").strikethrough(done).id("t") }
        """)
        let before = try box(view, "t")
        XCTAssertFalse(before.key.strike)
        let measures = view.layoutEngine.measureCount
        view.runtime.set("done", .bool(true))
        view.updateNow()
        let after = try box(view, "t")
        XCTAssertTrue(after.key.strike)
        XCTAssertNotNil(attribute(after, .strikethroughStyle))
        XCTAssertEqual(after.size, before.size)
        XCTAssertTrue(try layerBox(view, "t") === after)
        XCTAssertEqual(view.layoutEngine.measureCount, measures)
        view.runtime.set("done", .bool(false))
        view.updateNow()
        XCTAssertFalse(try box(view, "t").key.strike)
        XCTAssertNil(attribute(try box(view, "t"), .strikethroughStyle))
    }

    func testUnderlineToggleRebuildsTheBox() throws {
        let view = try view("""
        state on = false
        VStack { Text("Read the terms").underline(on).id("t") }
        """)
        XCTAssertFalse(try box(view, "t").key.underline)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let after = try box(view, "t")
        XCTAssertTrue(after.key.underline)
        XCTAssertNotNil(attribute(after, TextBox.underlineKey))
        XCTAssertTrue(try layerBox(view, "t") === after)
    }

    func testSpanColourChangeRebuildsTheBox() throws {
        let view = try view("""
        state hot = false
        VStack { Text { Span("Run "); Span("now").color(hot ? .red : .blue) }.id("t") }
        """)
        let before = colors(try box(view, "t"))
        view.runtime.set("hot", .bool(true))
        view.updateNow()
        let after = try box(view, "t")
        XCTAssertNotEqual(colors(after), before)
        XCTAssertTrue(try layerBox(view, "t") === after)
    }

    func testSpanColourFollowsAForegroundChange() throws {
        let view = try view("""
        state hot = false
        VStack { Text { Span("Run "); Span("now").color(.green) }.foreground(hot ? .red : .blue).id("t") }
        """)
        let before = colors(try box(view, "t"))
        view.runtime.set("hot", .bool(true))
        view.updateNow()
        let after = try box(view, "t")
        XCTAssertNotEqual(colors(after), before)
        XCTAssertTrue(try layerBox(view, "t") === after)
    }

    func testMarkdownColourChangeRebuildsTheBox() throws {
        let view = try view("""
        state hot = false
        VStack { Text("Open [the docs](https://example.com) now").markdown().foreground(hot ? .red : .blue).id("t") }
        """)
        let first = try box(view, "t")
        XCTAssertNotNil(first.key.ink)
        let before = colors(first)
        view.runtime.set("hot", .bool(true))
        view.updateNow()
        let after = try box(view, "t")
        XCTAssertNotEqual(after.key.ink, first.key.ink)
        XCTAssertNotEqual(colors(after), before)
        XCTAssertTrue(try layerBox(view, "t") === after)
    }

    func testFlattenedListRowRepaintsAStrikethroughToggle() throws {
        let view = try view("""
        state done = false
        List { for i in range(30) key i { HStack { Text("Item \\(i)").strikethrough(done).id("t\\(i)") }.padding(8) } }
        """)
        view.runtime.set("done", .bool(true))
        view.updateNow()
        XCTAssertTrue(try box(view, "t0").key.strike)
    }
}
