import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTools
@_spi(LoomTools) @testable import LoomUI

final class MultilineTextFieldTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private let source = """
    state draft = ""
    state sent = ""
    VStack(spacing: 0) {
        TextField("Message", text: $draft).lineLimit(lines).fillWidth().onTap { sent = draft; draft = "" }.id("composer")
        TextField("Name", text: $draft).fillWidth().id("plain")
        Spacer()
    }
    """

    private func make(lines: Int) throws -> LoomView {
        let doc = try LoomCompiler.compile("state lines = \(lines)\n" + source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func height(_ view: LoomView, _ id: String) throws -> CGFloat {
        try XCTUnwrap(view.element(id: id)).frame.height
    }

    func testHeightGrowsWithLinesAndStopsAtTheLimit() throws {
        let view = try make(lines: 4)
        XCTAssertEqual(try height(view, "composer"), 28)
        view.runtime.set("draft", .string("one\ntwo"))
        view.updateNow()
        let two = try height(view, "composer")
        XCTAssertGreaterThan(two, 28)
        view.runtime.set("draft", .string("one\ntwo\nthree\nfour"))
        view.updateNow()
        let four = try height(view, "composer")
        XCTAssertEqual(four - 28, (two - 28) * 3, accuracy: 0.5)
        view.runtime.set("draft", .string("1\n2\n3\n4\n5\n6\n7\n8"))
        view.updateNow()
        XCTAssertEqual(try height(view, "composer"), four)
        XCTAssertEqual(try height(view, "plain"), 28)
    }

    func testLongTextWrapsInsteadOfScrollingSideways() throws {
        let view = try make(lines: 5)
        view.runtime.set("draft", .string(String(repeating: "wrapping words ", count: 20)))
        view.updateNow()
        XCTAssertGreaterThan(try height(view, "composer"), 28)
        let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "composer"))))
        XCTAssertEqual(field.cell?.wraps, true)
        XCTAssertEqual(field.cell?.usesSingleLineMode, false)
        let plain = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "plain"))))
        XCTAssertEqual(plain.cell?.usesSingleLineMode, true)
        XCTAssertEqual(plain.cell?.isScrollable, true)
    }

    func testLineLimitOfOneKeepsTheSingleLineField() throws {
        let view = try make(lines: 1)
        view.runtime.set("draft", .string("one\ntwo"))
        view.updateNow()
        XCTAssertEqual(try height(view, "composer"), 28)
        let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "composer"))))
        XCTAssertEqual(field.cell?.usesSingleLineMode, true)
    }

    func testShiftOrOptionReturnAddsALineAndReturnRunsOnTap() throws {
        let view = try make(lines: 5)
        let element = try XCTUnwrap(view.element(id: "composer"))
        let field = try XCTUnwrap(view.textField(for: element))
        view.runtime.set("draft", .string("hello"))
        view.updateNow()
        XCTAssertTrue(view.window?.makeFirstResponder(field) == true)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        XCTAssertEqual(view.runtime.value(of: "draft"), .string("hello\n"))
        XCTAssertEqual(view.runtime.value(of: "sent"), .string(""))
        editor.insertText("world", replacementRange: editor.selectedRange())
        XCTAssertEqual(view.runtime.value(of: "draft"), .string("hello\nworld"))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(view.runtime.value(of: "sent"), .string("hello\nworld"))
        XCTAssertTrue(LoomMultilineField.insertsNewline(#selector(NSResponder.insertNewline(_:)), modifiers: .shift))
        XCTAssertTrue(LoomMultilineField.insertsNewline(#selector(NSResponder.insertLineBreak(_:)), modifiers: []))
        XCTAssertFalse(LoomMultilineField.insertsNewline(#selector(NSResponder.insertNewline(_:)), modifiers: []))
    }

    func testTestRunnerSeesTheHeight() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("multiline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try ("state lines = 3\n" + source).write(to: dir.appendingPathComponent("composer.loom"), atomically: true, encoding: .utf8)
        try """
        test "grows to three lines" {
            expect(element("composer").frame.height == 28)
            type("composer", "a\\nb")
            expect(element("composer").frame.height > 28)
            type("composer", "\\nc\\nd\\ne")
            expect(element("composer").frame.height < 80)
            focus("composer")
            key("return")
            expect(state("sent") == "a\\nb\\nc\\nd\\ne" && element("composer").frame.height == 28)
        }
        """.write(to: dir.appendingPathComponent("composer.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(dir.appendingPathComponent("composer.test.loom"))
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertEqual(report.passed, 1)
    }
}
