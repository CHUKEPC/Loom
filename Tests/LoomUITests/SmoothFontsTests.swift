import XCTest
@testable import LoomCore
@testable import LoomUI

final class SmoothFontsTests: XCTestCase {
    func ink(_ box: TextBox, smooth: Bool) -> Int {
        let w = Int(ceil(box.size.width)) * 2 + 4, h = Int(ceil(box.size.height)) * 2 + 4
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        box.draw(in: ctx, color: CGColor(gray: 0, alpha: 1), height: box.size.height)
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        for i in 0..<(ctx.bytesPerRow * h / 4) { sum += Int(data[i * 4 + 3]) }
        return sum
    }

    func testSmoothFontsKeepsTheLayoutAndThickensTheStrokes() {
        let system = TextSystem(theme: .light)
        let plain = TextKey(text: "Copy Text ⌘C", font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false)
        var smooth = plain
        smooth.smooth = true
        XCTAssertNotEqual(plain, smooth)
        let a = system.layout(plain, width: 300, generation: nil)!
        let b = system.layout(smooth, width: 300, generation: nil)!
        XCTAssertEqual(a.size, b.size)
        XCTAssertEqual(a.origins, b.origins)
        XCTAssertGreaterThan(ink(b, smooth: true), ink(a, smooth: false))
    }

    func testCentredSmoothTextKeepsItsFractionalOffsetLikeAnAppKitLabel() {
        let system = TextSystem(theme: .light)
        let plain = TextKey(text: "Sidebar", font: FontSpec(), lineLimit: 1, align: .center, strike: false, underline: false)
        var smooth = plain
        smooth.smooth = true
        let a = system.layout(plain, width: 300, generation: nil)!
        let b = system.layout(smooth, width: 300, generation: nil)!
        let bounds = CGRect(x: 0, y: 0, width: 100.5, height: 20)
        let rounded = TextLayer.origin(a, bounds: bounds, inset: Insets(), align: .center)
        let exact = TextLayer.origin(b, bounds: bounds, inset: Insets(), align: .center)
        XCTAssertEqual(rounded.x, rounded.x.rounded())
        XCTAssertEqual(exact.x, (100.5 - b.size.width) / 2, accuracy: 0.0001)
        XCTAssertEqual(rounded.y, exact.y)
    }

    func testSmoothFontsModifierReachesTheStyle() {
        var style = Style()
        XCTAssertFalse(style.smoothFonts)
        style.apply(.smoothFonts, .bool(true))
        XCTAssertTrue(style.smoothFonts)
        XCTAssertEqual(PropKey.named("smoothFonts"), .smoothFonts)
    }
}
