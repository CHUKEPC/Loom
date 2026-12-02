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

    func testComparePixelsAcrossBlocksAndInTheFinalPartialBlock() throws {
        let width = 4_097
        let height = 5
        let pixelCount = width * height
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func image(_ bytes: [UInt8]) throws -> CGImage {
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                         space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        }

        var original = [UInt8](repeating: 0, count: pixelCount * 4)
        for pixel in 0..<pixelCount { original[pixel * 4 + 3] = 255 }
        var modified = original
        modified[4_095 * 4] = 17
        modified[4_096 * 4 + 1] = 200
        modified[(pixelCount - 1) * 4] = 1
        modified[(pixelCount - 1) * 4 + 2] = 9
        modified[(pixelCount - 2) * 4 + 3] = 191

        let golden = try image(original)
        let current = try image(modified)
        XCTAssertEqual(try DemoArtifacts.compare(try image(original), golden: golden), .init(count: 0, total: pixelCount, maximum: 0))
        XCTAssertEqual(try DemoArtifacts.compare(current, golden: golden), .init(count: 4, total: pixelCount, maximum: 200))
        XCTAssertEqual(try DemoArtifacts.compare(golden, golden: current), .init(count: 4, total: pixelCount, maximum: 200))
    }
}
