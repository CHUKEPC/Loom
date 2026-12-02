import AppKit
import XCTest
@testable import LoomUI

final class CacheTests: XCTestCase {
    func image(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        return ctx.makeImage()!
    }

    func testBoundedByBytesOldestFirst() {
        let one = image(100, 100).bytesPerRow * 100
        let cache = LoomImageCache<Int>(byteLimit: one * 3, countLimit: 100)
        for i in 0..<5 { cache.set(i, image(100, 100)) }
        XCTAssertLessThanOrEqual(cache.bytes, one * 3)
        XCTAssertEqual(cache.count, 3)
        XCTAssertTrue(cache.get(0) == nil)
        XCTAssertTrue(cache.get(1) == nil)
        XCTAssertTrue(cache.get(4) != nil)
        for i in 5..<2000 { cache.set(i, nil) }
        XCTAssertEqual(cache.count, 100)
        cache.removeAll()
        XCTAssertEqual(cache.bytes, 0)
    }

    func testOwnerMustMatch() {
        let cache = LoomImageCache<String>(byteLimit: 1 << 20, countLimit: 10)
        let a = NSObject(), b = NSObject()
        cache.set("k", image(4, 4), owner: a)
        XCTAssertTrue(cache.get("k", owner: a) != nil)
        XCTAssertTrue(cache.get("k", owner: b) == nil)
    }

    func testEntriesOfReleasedOwnersAreDropped() {
        let cache = LoomImageCache<Int>(byteLimit: 64 << 20, countLimit: 4000)
        let kept = NSObject()
        let one = image(16, 16).bytesPerRow * 16
        cache.set(-1, image(16, 16), owner: kept)
        autoreleasepool {
            for i in 0..<300 { cache.set(i, image(16, 16), owner: NSObject()) }
        }
        XCTAssertTrue(cache.get(299) == nil)
        XCTAssertLessThan(cache.count, 300 - 200)
        XCTAssertTrue(cache.get(-1, owner: kept) != nil)
        XCTAssertEqual(cache.bytes, cache.count * one)
        cache.removeOrphans()
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.bytes, one)
    }

    func testPurgeReleasesCachedAnimationImages() throws {
        let color = CGColor(gray: 0.5, alpha: 1)
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: 24, height: 24, scale: 2)
        let colors: [[Float]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0]]
        let size = CGSize(width: 16, height: 12)
        func images() throws -> [CGImage] {
            let spinner = try XCTUnwrap(SpinnerLayer.frames(key, color: color))
            let still = try XCTUnwrap(LoomWallpaperGradient.still(size: size, colors: colors, phase: 0))
            let transition = LoomWallpaperGradient.morph(size: size, colors: colors, from: 0, to: 1, duration: 0.5)
            XCTAssertFalse(transition.isEmpty)
            return spinner + [still] + transition
        }
        let first = try images()
        XCTAssertTrue(zip(first, try images()).allSatisfy { $0 === $1 })
        LoomCaches.purge()
        let rebuilt = try images()
        XCTAssertEqual(first.count, rebuilt.count)
        for (original, new) in zip(first, rebuilt) {
            XCTAssertFalse(original === new)
            XCTAssertEqual(original.dataProvider?.data as Data?, new.dataProvider?.data as Data?)
        }
    }

    func testPurgeEmptiesSharedCaches() {
        ImageLayer.cache.set("x", image(8, 8))
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.imageBytes, 0)
        XCTAssertEqual(LoomCaches.textBytes, 0)
    }
}
