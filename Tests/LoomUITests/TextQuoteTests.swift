import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextQuoteTests: XCTestCase {
    private func box(_ spans: String, limit: Int = 0, width: Int = 240) throws -> TextBox {
        let line = limit > 0 ? ".lineLimit(\(limit))" : ""
        let view = LoomView(document: try LoomCompiler.compile("ZStack { Text(spans: \(spans)).font(size: 13)\(line).frame(maxWidth: \(width)).id(\"t\") }"), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.trust = .app
        view.updateNow()
        return try XCTUnwrap(view.element(id: "t")?.textLayout as? TextBox)
    }

    private let quote = "[\"id\": \"q\", \"color\": \"accent\"]"

    func testQuotedLinesAreIndentedAndBrokenNarrowerInsideOneBlock() throws {
        let long = "A quoted paragraph that is long enough to wrap onto a few lines inside the block"
        let quoted = try box("[[\"text\": \"Before\\n\"], [\"text\": \"\(long)\", \"quote\": \(quote)], [\"text\": \"\\nAfter\"]]")
        let plain = try box("[[\"text\": \"Before\\n\(long)\\nAfter\"]]")
        XCTAssertGreaterThan(quoted.lines.count, plain.lines.count - 1)
        XCTAssertEqual(quoted.origins.first?.x, 0)
        XCTAssertEqual(quoted.origins.last?.x, 0)
        let inner = quoted.origins.dropFirst().dropLast()
        XCTAssertFalse(inner.isEmpty)
        XCTAssertTrue(inner.allSatisfy { $0.x == 8 }, "quote lines start after the 2 x 4 pt space")
        for (line, o) in zip(quoted.lines, quoted.origins) where o.x == 8 {
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            XCTAssertLessThanOrEqual(w, 240 - 28, "quote lines break 28 pt narrower")
        }
        XCTAssertEqual(quoted.quotes.count, 1, "the line rects merge into one block")
        let block = try XCTUnwrap(quoted.quotes.first).frame
        XCTAssertEqual(block.minX, 0)
        XCTAssertLessThan(block.minY, inner.first!.y)
        XCTAssertGreaterThan(block.maxY, inner.last!.y)
        XCTAssertLessThan(block.maxY, quoted.origins.last!.y - quoted.lineHeight / 2)
        let spacing = floor(quoted.lineHeight * 0.12)
        XCTAssertEqual(quoted.size.height, CGFloat(quoted.lines.count) * (quoted.lineHeight + spacing) + 4 + spacing + 6, "space + spacing before the block, 1.5 x space after")
    }

    func testOneLineLimitIndentsWithoutABlock() throws {
        let b = try box("[[\"text\": \"A quote truncated to one line in the reply panel, which is long\", \"quote\": \(quote)]]", limit: 1)
        XCTAssertEqual(b.lines.count, 1)
        XCTAssertEqual(b.origins.first?.x, 8)
        XCTAssertTrue(b.quotes.isEmpty, "TextViewLayout's last allowed line adds no block")
        XCTAssertTrue(b.truncated)
        let spacing = floor(b.lineHeight * 0.12)
        XCTAssertEqual(b.size.height, 4 + spacing + b.lineHeight + spacing)
    }

    func testTwoColourBarAndIconResolveFromTheSpan() throws {
        let b = try box("[[\"text\": \"Quoted\", \"quote\": [\"id\": \"q\", \"color\": \"accent\", \"secondary\": \"#ff9500\", \"icon\": \"missing\"]]]")
        let q = try XCTUnwrap(b.quotes.first)
        XCTAssertNotNil(q.secondary)
        XCTAssertNil(q.tertiary)
        XCTAssertNil(q.icon)
        XCTAssertEqual(q.frame.width, b.size.width)
        XCTAssertFalse(b.recolorable, "a theme switch reshapes quoted text")
    }

    func testSpansWithoutQuotesKeepTheirLayout() throws {
        let a = try box("[[\"text\": \"Plain \"], [\"text\": \"text\", \"weight\": \"bold\"]]")
        XCTAssertTrue(a.quotes.isEmpty)
        XCTAssertEqual(a.origins.first?.x, 0)
        XCTAssertEqual(LoomSpans.parse(.list([.record(["text": .string("x"), "quote": .record(["id": .string("1"), "space": .int(6)])])])).quotes.first?.quote.space, 6)
    }
}
