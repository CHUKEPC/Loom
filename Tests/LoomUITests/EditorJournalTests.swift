import Foundation
import LoomUI
import XCTest
@testable import LoomTools

final class EditorJournalTests: XCTestCase {
    func testJournalTailKeepsOrderAfterEvictionAndReplacement() throws {
        let suite = "EditorJournalTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Example", source: #"Text("Example")"#,
                                             context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.compilesSource = false
        let editor = LoomEditorView(config)
        editor.journal = LoomJournal(limit: 520)

        for i in 0..<500 { editor.journal.diagnostics.record("event", "entry\(i)") }
        editor.showJournal()
        let original = (0..<500).map { "event  entry\($0)" }.joined(separator: "\n")
        XCTAssertEqual(editor.journalText, original)
        editor.showJournal()
        XCTAssertEqual(editor.journalText, original)

        editor.journal.diagnostics.record("event", "entry500")
        editor.showJournal()
        XCTAssertEqual(editor.journalText, (1...500).map { "event  entry\($0)" }.joined(separator: "\n"))

        for i in 501..<521 { editor.journal.diagnostics.record("event", "entry\(i)") }
        editor.showJournal()
        XCTAssertEqual(editor.journalText, (130..<521).map { "event  entry\($0)" }.joined(separator: "\n"))

        editor.journal = LoomJournal(limit: 3)
        editor.journal.diagnostics.record("event", "replacement", arguments: [.int(3)], value: .string("Example"))
        editor.showJournal()
        XCTAssertEqual(editor.journalText, #"event  replacement(3) → "Example""#)
    }
}
