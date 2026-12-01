import AppKit
import CoreText
import LoomUI
import XCTest

final class AttributedParagraphDefaultFontTests: XCTestCase {
    func testDefaultFontSetsVerticalMetricsWithoutChangingFontlessLineBreaks() {
        let text = NSAttributedString(string: "Wider words keep the original CoreText font and line breaks")
        let defaultFont = NSFont.boldSystemFont(ofSize: 24)
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        XCTAssertTrue(TextSystem.shapeAttributedParagraph(text, width: 114).lines.isEmpty)

        for width: CGFloat in [25, 78, 114] {
            var expected: [NSRange] = []
            var cursor = 0
            while cursor < text.length {
                let count = CTTypesetterSuggestLineBreak(typesetter, cursor, width)
                guard count > 0 else { break }
                expected.append(NSRange(location: cursor, length: count))
                cursor += count
            }
            let shape = TextSystem.shapeAttributedParagraph(text, width: width, defaultFont: defaultFont)
            XCTAssertEqual(shape.lines.map(\.range), expected)
            XCTAssertEqual(shape.lineHeight, floor(CTFontGetAscent(defaultFont) + CTFontGetDescent(defaultFont)))
            XCTAssertGreaterThan(shape.size.height, 0)
        }
    }

    func testAttributedFontTakesPrecedenceOverDefaultMetrics() {
        let font = NSFont.systemFont(ofSize: 13)
        let text = NSAttributedString(string: "An explicit font stays authoritative", attributes: [.font: font])
        let shape = TextSystem.shapeAttributedParagraph(text, width: 114)
        let withDefault = TextSystem.shapeAttributedParagraph(text, width: 114, defaultFont: NSFont.systemFont(ofSize: 26))
        XCTAssertEqual(withDefault.lineHeight, shape.lineHeight)
        XCTAssertEqual(withDefault.size, shape.size)
        XCTAssertEqual(withDefault.lines.map(\.range), shape.lines.map(\.range))
    }
}
