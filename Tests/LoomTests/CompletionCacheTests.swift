import XCTest
import LoomCompiler

final class CompletionCacheTests: XCTestCase {
    func testCompletionSymbolCacheUsesExactSourcePositionsAndRefreshesAfterEdits() throws {
        let session = LoomCompletionSession()
        let uncached = LoomCompletionData()
        var cached = LoomCompletionData()
        cached.enableDocumentSymbolCaching()

        func stateEntry(_ source: String, data: LoomCompletionData) throws -> LoomDocEntry {
            let entries = LoomCompletion.browserSections(source: source, data: data, query: "picked").flatMap(\.items)
            return try XCTUnwrap(entries.first { $0.name == "picked" && $0.kind == .state })
        }

        let suffix = "\r\nstate picked: int = 0\r\nText(picked)"
        let composed = "// Café 👩🏽‍💻" + suffix
        let decomposed = "// Cafe\u{301} 👩🏽‍💻" + suffix
        XCTAssertEqual(composed, decomposed)

        let original = try stateEntry(composed, data: cached)
        XCTAssertEqual(try stateEntry(composed, data: cached), original)
        let fresh = try stateEntry(decomposed, data: uncached)
        XCTAssertNotEqual(fresh.sourceLocation, original.sourceLocation)
        XCTAssertEqual(try stateEntry(decomposed, data: cached), fresh)

        let edited = decomposed.replacingOccurrences(of: "int = 0", with: "string = \"sample\"")
        let updated = try stateEntry(edited, data: cached)
        XCTAssertEqual(updated, try stateEntry(edited, data: uncached))
        XCTAssertEqual(updated.signature, "state picked: string")
        withExtendedLifetime(session) {}
    }
}
