import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class TextBlockTests: XCTestCase {
    func testSpansParseTheBlockFlag() {
        let rich = LoomSpans.parse(.list([
            .record(["text": .string("Topic\n"), "background": .string("#00000020"), "block": .bool(true)]),
            .record(["text": .string("Bob: hi"), "background": .string("#00000020")]),
        ]))
        XCTAssertEqual(rich.runs.map(\.block), [true, false])
        XCTAssertFalse(rich.runs[0].sameStyle(rich.runs[1]))
    }

    func testCloseLineWidthsMergeAndEveryLineIsPadded() {
        let merged = TextBox.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 120, height: 15)])
        XCTAssertEqual(merged, [CGRect(x: -5, y: -3, width: 130, height: 20), CGRect(x: -5, y: 13, width: 130, height: 20)])
        let apart = TextBox.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 200, height: 15)])
        XCTAssertEqual(apart.map(\.width), [110, 210])
        XCTAssertTrue(TextBox.blockShape([]).isEmpty)
    }

    private func render(_ rects: [CGRect]) -> (Int, Int) -> UInt8 {
        let width = 260, height = 60
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 10, y: CGFloat(height) - 10)
            ctx.scaleBy(x: 1, y: -1)
            TextBox.fillBlock(rects, color: CGColor(gray: 0, alpha: 0.5), in: ctx)
        }
        return { x, y in pixels[(y + 10) * width * 4 + (x + 10) * 4 + 3] }
    }

    func testTheBlockIsOneShapeWithRoundedOuterAndConcaveInnerCorners() {
        let rects = TextBox.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 200, height: 15)])
        let alpha = render(rects)
        XCTAssertEqual(Int(alpha(50, 2)), 128, accuracy: 2)
        XCTAssertEqual(Int(alpha(50, 15)), 128, accuracy: 2)
        XCTAssertEqual(Int(alpha(150, 25)), 128, accuracy: 2)
        XCTAssertEqual(alpha(-5, -3), 0)
        XCTAssertEqual(alpha(204, 32), 0)
        XCTAssertEqual(Int(alpha(106, 12)), 128, accuracy: 2)
        XCTAssertEqual(alpha(109, 9), 0)
        XCTAssertEqual(alpha(150, 5), 0)
        XCTAssertEqual(alpha(-7, 11), 0)
    }

    func testASingleLineIsAPill() {
        let rects = TextBox.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15)])
        let alpha = render(rects)
        XCTAssertEqual(Int(alpha(50, 7)), 128, accuracy: 2)
        XCTAssertEqual(alpha(-4, -2), 0)
        XCTAssertEqual(Int(alpha(-4, 7)), 128, accuracy: 30)
    }
}
