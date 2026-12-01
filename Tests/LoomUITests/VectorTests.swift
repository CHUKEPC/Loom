import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class VectorTests: XCTestCase {
    func render(_ source: String, theme: LoomTheme = .light, size: CGSize = CGSize(width: 300, height: 300)) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: theme, frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func host(_ view: LoomView, id: String) throws -> LoomVectorLayer {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        let layer = try XCTUnwrap(found?.renderObject as? LoomLayer)
        return try XCTUnwrap(layer.sublayers?.first { $0 is LoomVectorLayer } as? LoomVectorLayer)
    }

    func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return buf
    }

    static let icon = ##"<svg viewBox="0 0 24 24"><path d="M4 12l5 5L20 6" fill="none" stroke="currentColor" stroke-width="2"/><circle cx="12" cy="12" r="3" fill="#ff0000"/></svg>"##

    func testSmallIconsAreShapeLayersThatFollowTheForeground() throws {
        let (view, window) = try render("VStack { Svg(\"\"\"\(VectorTests.icon)\"\"\").frame(width: 48, height: 48).color(.accent).id(\"icon\") }")
        let h = try host(view, id: "icon")
        XCTAssertTrue(h.builtLayers)
        XCTAssertNil(h.contents)
        let shapes = h.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        XCTAssertEqual(shapes.count, 2)
        XCTAssertEqual(shapes[0].strokeColor, LoomTheme.light.colors["accent"])
        XCTAssertEqual(shapes[0].lineWidth, 4, accuracy: 0.001)
        XCTAssertEqual(shapes[1].path?.boundingBoxOfPath.width ?? 0, 12, accuracy: 0.01)
        _ = window
    }

    func testStrokeModifierDrawsEveryStroke() throws {
        let (view, window) = try render("state p = 0.25\nVStack { Svg(\"\"\"\(VectorTests.icon)\"\"\").frame(width: 24, height: 24).stroke(end: p).animation(0.3).id(\"icon\") }")
        let h = try host(view, id: "icon")
        XCTAssertEqual(h.strokeLayers.count, 1)
        XCTAssertEqual(h.strokeLayers[0].strokeEnd, 0.25, accuracy: 0.001)
        view.runtime.set("p", .double(1))
        view.updateNow()
        XCTAssertEqual(h.strokeLayers[0].strokeEnd, 1, accuracy: 0.001)
        XCTAssertNotNil(h.strokeLayers[0].animation(forKey: "strokeEnd"))
        _ = window
    }

    func testRasterModeIsExactAndShared() throws {
        LoomVectorRender.cache.removeAll()
        let svg = ##"<svg viewBox="0 0 10 10"><defs><linearGradient id="g"><stop stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs><rect width="10" height="10" fill="url(#g)"/></svg>"##
        let (view, window) = try render("VStack { Svg(\"\"\"\(svg)\"\"\").frame(width: 50, height: 50).id(\"a\"); Svg(\"\"\"\(svg)\"\"\").frame(width: 50, height: 50).id(\"b\") }")
        let a = try host(view, id: "a"), b = try host(view, id: "b")
        XCTAssertFalse(a.builtLayers)
        let image = try XCTUnwrap(a.contents as! CGImage?)
        XCTAssertTrue((b.contents as! CGImage?) === image)
        XCTAssertEqual(LoomVectorRender.cache.count, 1)
        XCTAssertEqual(image.width, Int(50 * view.renderer.scale))
        let left = pixel(image, 1, image.height / 2), right = pixel(image, image.width - 2, image.height / 2)
        XCTAssertGreaterThan(left[0], 240)
        XCTAssertLessThan(left[2], 15)
        XCTAssertGreaterThan(right[2], 240)
        XCTAssertGreaterThan(LoomCaches.vectorBytes, 0)
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.vectorBytes, 0)
        _ = window
    }

    func testTintAndThemeChangeRedraw() throws {
        let svg = ##"<svg viewBox="0 0 4 4"><rect width="4" height="4" fill="#00ff00"/></svg>"##
        let (view, window) = try render("VStack { Svg(\"\"\"\(svg)\"\"\").frame(width: 20, height: 20).tint(.red).rasterize(true).id(\"t\") }")
        let h = try host(view, id: "t")
        let image = try XCTUnwrap(h.contents as! CGImage?)
        let p = pixel(image, image.width / 2, image.height / 2)
        XCTAssertGreaterThan(p[0], 240)
        XCTAssertLessThan(p[1], 80)
        view.theme = .dark
        view.updateNow()
        let dark = try XCTUnwrap(try host(view, id: "t").contents as! CGImage?)
        XCTAssertFalse(dark === image)
        _ = window
    }

    func testSvgInAFlattenedRowDrawsIntoTheRowBitmap() throws {
        let svg = ##"<svg viewBox="0 0 4 4"><rect width="4" height="4" fill="#0000ff"/></svg>"##
        let doc = try LoomCompiler.compile("VStack { HStack { Svg(\"\"\"\(svg)\"\"\").frame(width: 20, height: 20); Text(\"row\") } }")
        let runtime = LoomRuntime(document: doc)
        let ts = TextSystem(theme: .light)
        let engine = LayoutEngine(measurer: ts)
        engine.layout(runtime.root, in: CGSize(width: 200, height: 200))
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.kind == .hstack { found = $0 } }
        let row = try XCTUnwrap(found)
        XCTAssertTrue(Flattener.isFlattenable(row))
        let ops = Flattener.ops(row, theme: .light, scale: 2)
        XCTAssertTrue(ops.contains { if case .vector = $0 { return true } else { return false } })
        let image = try XCTUnwrap(Flattener.draw(ops, size: row.frame.size, scale: 2, space: LoomRasterSpace.sRGB))
        let p = pixel(image, 10, 10)
        XCTAssertGreaterThan(p[2], 240)
        XCTAssertLessThan(p[0], 15)
    }
}
