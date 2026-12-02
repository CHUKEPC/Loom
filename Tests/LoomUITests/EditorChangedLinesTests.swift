import AppKit
import LoomTools
import XCTest

final class EditorChangedLinesTests: XCTestCase {
    func testTrailingDeletionKeepsTheLastSurvivingGutterMark() throws {
        let document = #"Text("Example")"#
        let original = document + "\n// Temporary note\n// Another note"
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.setText(original, language: .loom)
        editor.onChange = { [weak editor] draft in
            editor?.changedLines = LoomCodeEditorView.changedLines(from: original, to: draft)
        }
        let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
        let textView = try XCTUnwrap(scroll.documentView as? NSTextView)
        let start = (document as NSString).length
        let end = (original as NSString).length
        textView.insertText("", replacementRange: NSRange(location: start, length: end - start))
        XCTAssertEqual(editor.text, document)
        XCTAssertEqual(editor.changedLines, [1])
    }

    func testGutterMarksAcrossDraftEdits() {
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "a\nb\nc", to: "a\nc"), [2])
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "a\nb", to: "a\nb\nc"), [3])
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "a\nb", to: "a\nc"), [2])
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "a\n", to: "a"), [1])
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "\n", to: ""), [1])
        XCTAssertEqual(LoomCodeEditorView.changedLines(from: "a", to: "a"), [])
    }
}
