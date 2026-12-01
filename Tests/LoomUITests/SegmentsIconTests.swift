import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class IconSource: LoomImageSource {
    struct Load {
        let name: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
    }

    var loads: [Load] = []
    var cancelled: [String] = []
    var live = 0

    func handles(_ name: String) -> Bool { name.hasPrefix("icon:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loads.append(Load(name: name, size: size, scale: scale, update: update))
        live += 1
        return LoomImageRequest { [weak self] in
            self?.cancelled.append(name)
            self?.live -= 1
        }
    }

    static func image() -> CGImage {
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return ctx.makeImage()!
    }
}

final class SegmentsIconTests: XCTestCase {
    private func view(_ source: String, images: LoomImageSource? = nil, width: CGFloat = 600) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: 200), images: images)
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil }
        return view
    }

    private func layer(_ view: LoomView, _ id: String = "s") throws -> SegmentsLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? SegmentsLayer)
    }

    func testTitlesOnlySegmentsKeepTheirLayersAndWidths() throws {
        let images = IconSource()
        let v = try view("""
        VStack(alignment: .leading) { Segments(titles: ["All", "Missed", "Channels"], selected: 0).id("s") }
        """, images: images)
        let l = try layer(v)
        XCTAssertEqual(l.labelLayers.count, 3)
        XCTAssertTrue(l.labelLayers.allSatisfy { $0.sublayers == nil && $0.contents != nil })
        XCTAssertTrue(l.accessories.allSatisfy { $0 == nil })
        XCTAssertTrue(images.loads.isEmpty)
        let plain = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "All"], ["id": "b", "title": "Missed"], ["id": "c", "title": "Channels"]], selected: 0).id("s") }
        """, images: images)
        XCTAssertEqual(try layer(plain).slotFrames, l.slotFrames)
        XCTAssertTrue(images.loads.isEmpty)
    }

    func testAnIconIsEighteenPointsAfterTheTitleAndWidensItsSlot() throws {
        let images = IconSource()
        let plain = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "My gifts"], ["id": "b", "title": "Plush Pepe"]], selected: 0).id("s") }
        """, images: images)
        let withIcon = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "My gifts"], ["id": "b", "title": "Plush Pepe", "icon": "icon:b"]], selected: 0).id("s") }
        """, images: images)
        let a = try layer(plain)
        let b = try layer(withIcon)
        let accessory = try XCTUnwrap(b.accessories[1])
        XCTAssertNil(b.accessories[0])
        XCTAssertEqual(b.slotFrames[0].width, a.slotFrames[0].width)
        XCTAssertEqual(b.slotFrames[1].width, a.slotFrames[1].width + LoomSegmentsGeometry.iconExtent)
        XCTAssertEqual(b.labelLayers[1].bounds.width, a.labelLayers[1].bounds.width + LoomSegmentsGeometry.iconExtent)
        XCTAssertEqual(accessory.icon.frame.size, CGSize(width: 18, height: 18))
        XCTAssertEqual(accessory.icon.frame.minX, accessory.text.frame.width + 2)
        XCTAssertEqual(accessory.text.frame.minX, 0)
        XCTAssertEqual(accessory.icon.frame.midY, b.labelLayers[1].bounds.midY, accuracy: 0.5)
        XCTAssertEqual(accessory.text.frame.midY, b.labelLayers[1].bounds.midY, accuracy: 0.5)
        XCTAssertNil(b.labelLayers[1].contents)
        XCTAssertNotNil(accessory.text.contents)
        XCTAssertEqual(images.loads.map(\.name), ["icon:b"])
        XCTAssertEqual(images.loads.first?.size, CGSize(width: 18, height: 18))
    }

    func testIconSegmentsAreAsWideAsTheirContentWithoutTheTitlesOnlyFloor() throws {
        let images = IconSource()
        let v = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "A", "icon": "icon:a"], ["id": "b", "title": "B"]], selected: 0).id("s") }
        """, images: images)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try layer(v)
        let content = l.labelLayers.reduce(CGFloat(6)) { $0 + ceil($1.bounds.width) + 32 }
        XCTAssertEqual(e.frame.width, content)
        XCTAssertLessThan(e.frame.width, 2 * 68 + 6)
    }

    func testTheIconImageArrivesAndFollowsTheRequest() throws {
        let images = IconSource()
        let v = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "b", "title": "Plush", "icon": "icon:b"]], selected: 0).id("s") }
        """, images: images)
        let accessory = try XCTUnwrap(try layer(v).accessories[0])
        XCTAssertNil(accessory.icon.contents)
        let image = IconSource.image()
        images.loads[0].update(image, false)
        XCTAssertTrue(accessory.icon.contents as AnyObject === image)
        let second = IconSource.image()
        images.loads[0].update(second, false)
        XCTAssertTrue(accessory.icon.contents as AnyObject === second)
    }

    func testChangingOrRemovingAnIconCancelsItsRequest() throws {
        let images = IconSource()
        let v = try view("""
        state icon = "icon:one"
        state show = true
        VStack(alignment: .leading) {
            if show { Segments(titles: [["id": "b", "title": "Plush", "icon": icon]], selected: 0).id("s") }
        }
        """, images: images)
        XCTAssertEqual(images.loads.map(\.name), ["icon:one"])
        v.runtime.set("icon", .string("icon:two"))
        v.updateNow()
        XCTAssertEqual(images.loads.map(\.name), ["icon:one", "icon:two"])
        XCTAssertEqual(images.cancelled, ["icon:one"])
        v.runtime.set("icon", .string(""))
        v.updateNow()
        XCTAssertNil(try layer(v).accessories[0])
        XCTAssertEqual(images.live, 0)
        XCTAssertNotNil(try layer(v).labelLayers[0].contents)
        v.runtime.set("icon", .string("icon:three"))
        v.updateNow()
        XCTAssertEqual(images.live, 1)
        v.runtime.set("show", .bool(false))
        v.updateNow()
        XCTAssertEqual(images.live, 0)
    }

    func testOverlappingSegmentsIncludeTheIconInTheirFrames() throws {
        let plain = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "One"], ["id": "b", "title": "Two"]], selected: 0, overlapping: true).id("s") }
        """)
        let icons = try view("""
        VStack(alignment: .leading) { Segments(titles: [["id": "a", "title": "One", "icon": "icon:a"], ["id": "b", "title": "Two"]], selected: 0, overlapping: true).id("s") }
        """, images: IconSource())
        XCTAssertEqual(icons.segmentFrames(id: "s")[0].width, plain.segmentFrames(id: "s")[0].width + LoomSegmentsGeometry.iconExtent)
        XCTAssertEqual(icons.segmentFrames(id: "s")[1].width, plain.segmentFrames(id: "s")[1].width)
    }
}
