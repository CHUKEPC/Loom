import AppKit
import LoomCompiler
@testable import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest

final class EditorDiagnosticRangesTests: XCTestCase {
    func testBatchRangesMatchIndividualRangesForMixedLineEndings() {
        let source = "\nCafé 👩🏽‍🚀\r\nText(\"é\")\n\nstate name = \"e\u{301}\"\n"
        let locations: [(line: Int, column: Int)] = [(6, 8), (2, 6), (0, 0), (3, 1), (12, 1), (2, 1), (4, 3), (3, -1), (1, 1)]
        let expected = locations.map { LoomSyntax.range(source, line: $0.line, column: $0.column) }
        XCTAssertEqual(LoomSyntax.diagnosticRanges(source, locations: locations), expected)
    }

    func testMarksKeepWarningOrderAndQuickFixAvailability() throws {
        _ = NSApplication.shared
        let line = "    Text(\"🧑🏽‍💻 Café\").frame(width: 24).padding(1)"
        let source = "VStack {\r\n\(line)\n}\n"
        let frame = NSRect(x: 0, y: 0, width: 1240, height: 800)
        let config = LoomEditorConfiguration(title: "Diagnostic ranges", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        let editor = LoomEditorView(config, frame: frame, backgroundCompilation: true)
        let padding = try XCTUnwrap(line.range(of: ".padding"))
        let column = line.distance(from: line.startIndex, to: padding.lowerBound) + 1
        let warning = LoomCompilation.Failure(message: "padding after a fixed .frame", line: 2, column: column)
        editor.updateDiagnostics([.init(message: "late", line: 3, column: 1), .init(message: "global"), warning,
                                  .init(message: warning.message, line: warning.line, column: warning.column, transient: true)])
        let marks = editor.codeView.diagnosticMarks
        XCTAssertEqual(marks.map(\.line), [3, 2, 2])
        XCTAssertEqual(marks.map(\.hasQuickFix), [false, true, false])
        XCTAssertEqual(marks.map(\.range), marks.map { LoomSyntax.range(source, line: $0.line, column: $0.column) })
        editor.codeView.string = "Text(\"changed\")"
        XCTAssertNil(editor.quickFix(for: warning))
    }
}
