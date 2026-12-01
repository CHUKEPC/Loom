import AppKit
import LoomUI
import XCTest

final class EmbeddedHostTextTests: XCTestCase {
    func testEmbeddedRectanglePreservesGlyphGeometryAndRejectsInvalidRanges() async throws {
        try await MainActor.run {
            let text = NSAttributedString(string: "🤡", attributes: [.font: NSFont.systemFont(ofSize: 13)])
            let range = NSRange(location: 0, length: text.length)
            let layout = try XCTUnwrap(TextSystem.shapeAttributedText(text, maxWidth: 60, alignment: .center, lineLimit: 1))
            let rect = try XCTUnwrap(layout.embeddedRect(for: range))
            XCTAssertGreaterThan(rect.width, layout.size.width)
            XCTAssertGreaterThan(rect.height, 0)
            XCTAssertEqual(Int(rect.width) % 2, 0)
            XCTAssertNil(layout.embeddedRect(for: NSRange(location: NSNotFound, length: 1)))
            XCTAssertNil(layout.embeddedRect(for: NSRange(location: 0, length: 0)))
            XCTAssertNil(layout.embeddedRect(for: NSRange(location: 0, length: Int.max)))

            let origin = try XCTUnwrap(layout.origins.first)
            let translated = try XCTUnwrap(LoomHostTextLayout(
                lines: layout.lines,
                origins: [CGPoint(x: origin.x + 4, y: origin.y + 3.5)],
                size: layout.size,
                lineHeight: layout.lineHeight,
                string: text,
                paletteIdentity: 0,
                supported: true
            ))
            XCTAssertEqual(translated.embeddedRect(for: range), rect.offsetBy(dx: 4, dy: 3.5))
        }
    }
}
