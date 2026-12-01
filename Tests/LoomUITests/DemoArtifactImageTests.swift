import AppKit
import XCTest
@testable import LoomTools

final class DemoArtifactImageTests: XCTestCase {
    private func image(width: Int = 3, red: CGFloat) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: 2))
        return try XCTUnwrap(context.makeImage())
    }

    func testCompareTypedImagesWithOddRowWidth() throws {
        let black = try image(red: 0)
        let red = try image(red: 1)
        XCTAssertEqual(try DemoArtifacts.compare(black, golden: black), .init(count: 0, total: 6, maximum: 0))
        XCTAssertEqual(try DemoArtifacts.compare(black, golden: red), .init(count: 6, total: 6, maximum: 255))
        XCTAssertThrowsError(try DemoArtifacts.compare(black, golden: image(width: 1, red: 0)))
    }
}
