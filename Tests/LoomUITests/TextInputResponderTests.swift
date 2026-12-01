import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextInputResponderTests: XCTestCase {
    func testFirstTextInputResponderIsTheFirstFieldInDocumentOrder() throws {
        let doc = try LoomCompiler.compile("""
        state a = ""
        state b = ""
        VStack { Text("x"); TextField("first", text: $a); TextField("second", text: $b) }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        let field = view.firstTextInputResponder() as? NSTextField
        XCTAssertNotNil(field)
        XCTAssertEqual(field?.placeholderAttributedString?.string, "first")
    }

    func testScreensWithoutFieldsHaveNoTextInputResponder() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        VStack { Text("x"); Toggle(isOn: $on); Button("A") { on.toggle() } }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        XCTAssertNil(view.firstTextInputResponder())
    }

    func testHiddenFieldIsSkipped() throws {
        let doc = try LoomCompiler.compile("""
        state a = ""
        state b = ""
        state show = false
        VStack { if show { TextField("first", text: $a) }; TextField("second", text: $b) }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "second")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "first")
    }
}
