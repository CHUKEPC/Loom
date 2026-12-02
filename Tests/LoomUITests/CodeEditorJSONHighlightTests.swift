import AppKit
import XCTest
@testable import LoomTools

final class CodeEditorJSONHighlightTests: XCTestCase {
    func testJSONEditsMatchFullHighlight() throws {
        let source = "{\r\n  \"name\": \"Sample 👋\",\r\n  \"active\": true,\n  \"count\": 7\n}\n"
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        editor.setText(source, language: .json)
        let textView = try XCTUnwrap(editor.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? LoomCodeTextView }.first)
        func replace(_ old: String, with new: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let range = (editor.text as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound, file: file, line: line)
            textView.insertText(new, replacementRange: range)
            let full = LoomCodeEditorView(frame: editor.frame)
            full.setText(editor.text, language: .json)
            let fullTextView = try XCTUnwrap(full.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? LoomCodeTextView }.first)
            let actual = try XCTUnwrap(textView.textStorage)
            let expected = try XCTUnwrap(fullTextView.textStorage)
            XCTAssertEqual(textView.lineIndex.starts, fullTextView.lineIndex.starts, file: file, line: line)
            XCTAssertEqual(actual, expected, file: file, line: line)
        }
        try replace("Sample 👋", with: "cafe\u{301}")
        try replace("\"name\":", with: "\"title\" ")
        try replace("true", with: "null")
        try replace("7", with: "17\n")
        try replace("\"title\" ", with: "\"title\\\n")
        try replace("null", with: "false")
        try replace("\\\n", with: "\": ")
        try replace("false", with: "true")
    }
}
