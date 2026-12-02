import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class EditorLineIndexTests: XCTestCase {
    func testRealEditsKeepUTF16LineOffsetsInSync() throws {
        let source = "VStack {\r\n  Text(\"👩🏽‍💻abc\")\r\n  Text(\"Other\")\n}\n"
        let suite = "EditorLineIndexTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Example", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.compilesSource = false
        let editor = LoomEditorView(config)

        for (old, new) in [("abc", "a"), ("👩🏽‍💻", "é"), ("Other", "abc"), ("\r\n", ""),
                           ("abc", "abc\r\nnew"), ("}\n", "}")] {
            let range = (editor.source as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound)
            editor.codeView.insertText(new, replacementRange: range)
            var fresh = LineOffsetIndex()
            fresh.rebuild(editor.source)
            XCTAssertEqual(editor.codeView.lineIndex.starts, fresh.starts)
            XCTAssertEqual(editor.codeView.lineIndex.totalLength, fresh.totalLength)
        }
    }
}
