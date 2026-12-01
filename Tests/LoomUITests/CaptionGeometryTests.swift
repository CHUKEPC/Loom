import AppKit
import CoreText
import XCTest
@testable import LoomCore
@testable import LoomUI

final class CaptionGeometryTests: XCTestCase {
    func testFinalLineReservationPreservesFitAndOnlyTruncatesFinalLine() {
        let font = NSFont.systemFont(ofSize: 13)
        func content(_ value: String) -> NSAttributedString {
            NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: NSColor.white])
        }
        let fitting = TextSystem.shapeAttributedParagraph(content("First line\nSecond"), width: 100, lineLimit: 2, truncationReserve: 75)
        XCTAssertFalse(fitting.truncated)
        XCTAssertEqual(fitting.lines.count, 2)
        XCTAssertGreaterThan(fitting.lines[1].frame.width, 25)
        let long = content("First line\nSecond line has enough words for the ending to overflow the maximum width.")
        let full = TextSystem.shapeAttributedParagraph(long, width: 100, lineLimit: 2)
        let reserved = TextSystem.shapeAttributedParagraph(long, width: 100, lineLimit: 2, truncationReserve: 35)
        XCTAssertTrue(full.truncated)
        XCTAssertTrue(reserved.truncated)
        XCTAssertEqual(full.lines[0].frame, reserved.lines[0].frame)
        XCTAssertEqual(full.lines[0].range, reserved.lines[0].range)
        XCTAssertGreaterThan(full.lines[1].frame.width, reserved.lines[1].frame.width)
        XCTAssertLessThanOrEqual(reserved.lines[1].frame.width, 65)
    }

    func testOptedInLeadingCutoutReservesOnlyIntersectingLines() throws {
        let font = NSFont.systemFont(ofSize: 13)
        let text = NSAttributedString(string: "one two three four five six seven eight nine ten", attributes: [.font: font])
        let standard = TextSystem.shapeAttributedParagraph(text, width: 125)
        let noCutout = TextSystem.shapeAttributedParagraph(text, width: 125, topLeadingCutout: nil)
        XCTAssertEqual(noCutout.size, standard.size)
        XCTAssertEqual(noCutout.lines.map(\.range), standard.lines.map(\.range))
        XCTAssertEqual(noCutout.lines.map(\.frame), standard.lines.map(\.frame))

        let reserve = CGSize(width: 72, height: 20)
        let shaped = TextSystem.shapeAttributedParagraph(text, width: 125, topLeadingCutout: reserve)
        let first = try XCTUnwrap(shaped.lines.first)
        XCTAssertEqual(first.frame.minX, reserve.width)
        XCTAssertEqual(first.frame.minY, standard.lines.first?.frame.minY)
        XCTAssertLessThan(first.range.length, try XCTUnwrap(standard.lines.first).range.length)
        XCTAssertTrue(shaped.lines.dropFirst().allSatisfy { $0.frame.minX == 0 })
        XCTAssertGreaterThanOrEqual(shaped.size.width, first.frame.maxX)
        XCTAssertEqual(shaped.lines.reduce(0) { $0 + $1.range.length }, text.length)
    }

    func testQuoteHeaderAndInsetsApplyBeforeDrawingLines() {
        let text = NSAttributedString(string: "First\nQuoted line\nAfter", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let quote = TextSystem.AttributedParagraphBlock(range: NSRange(location: 6, length: 12), padding: 4,
                                                        trailingInset: 20, headerSize: CGSize(width: 38, height: 20))
        let bare = TextSystem.shapeAttributedParagraph(text, width: 120)
        let quoted = TextSystem.shapeAttributedParagraph(text, width: 120, blocks: [quote])
        XCTAssertEqual(quoted.lines[0].frame, bare.lines[0].frame)
        XCTAssertEqual(quoted.lines[1].frame.minX, 8)
        XCTAssertEqual(quoted.lines[1].frame.minY - bare.lines[1].frame.minY, 25)
        XCTAssertEqual(quoted.lines[2].frame.minX, 0)
        XCTAssertEqual(quoted.blocks.first?.firstLine, NSRange(location: 6, length: 12))
    }

    func testOnlyOptedInHostDecorationMovesSelection() throws {
        let text = NSAttributedString(string: "normal selection", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let prepared = try XCTUnwrap(TextSystem.shapeAttributedText(text, maxWidth: 150, alignment: .leading))
        let key = TextKey(text: text.string, font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false)
        let box = TextBox(key: key, width: prepared.size.width, lines: prepared.lines, origins: prepared.origins.map { CGPoint(x: $0.x + 8, y: $0.y) }, size: prepared.size)
        box.string = text.string as NSString
        box.lineHeight = prepared.lineHeight
        let range = NSRange(location: 1, length: 6)
        let expected = try XCTUnwrap(box.selectionRects(range).first)
        let start = CGPoint(x: 12, y: 7)
        let end = CGPoint(x: 75, y: 7)
        let existingDrag = box.selectedRange(start: start, current: end, byWord: false)
        let bounds = CGRect(origin: .zero, size: prepared.size)
        box.hostDecoration = LoomHostTextDecoration(bounds: bounds) { _, _, glyphs in glyphs() }
        XCTAssertEqual(box.selectionRects(range), [expected])
        XCTAssertEqual(box.selectedRange(start: start, current: end, byWord: false), existingDrag)
        let leading = CGPoint(x: 2, y: 7)
        XCTAssertTrue(box.isOutsideText(leading, line: 0, nativeParagraph: true))
        let geometry = LoomHostTextDecoration.SelectionGeometry(paintX: { line, point in
            XCTAssertEqual(line, 0)
            return point.x + 19
        }, dragX: { line in
            XCTAssertEqual(line, 0)
            return 18
        }, constrainsLeadingEdge: { _ in false })
        box.hostDecoration = LoomHostTextDecoration(bounds: bounds, selectionGeometry: geometry) { _, _, glyphs in glyphs() }
        XCTAssertEqual(box.selectionRects(range), [expected.offsetBy(dx: 19, dy: 0)])
        XCTAssertFalse(box.isOutsideText(leading, line: 0, nativeParagraph: true))
        XCTAssertNotEqual(box.selectedRange(start: start, current: end, byWord: false), existingDrag)
    }
}
