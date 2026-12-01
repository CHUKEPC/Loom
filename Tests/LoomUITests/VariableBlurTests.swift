import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class VariableBlurTests: XCTestCase {
    private func render(_ source: String) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func layer(_ view: LoomView, id: String) throws -> LoomLayer {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found?.renderObject as? LoomLayer)
    }

    private func alpha(_ image: CGImage, row: Int) -> CGFloat {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: -CGFloat(image.height - 1 - row), width: CGFloat(image.width), height: CGFloat(image.height)))
        return CGFloat(pixel[3]) / 255
    }

    func testMaskIsSolidThenFadesOverTheEdge() throws {
        let image = try XCTUnwrap(LoomVariableBlur.maskImage(height: 100, edgeSize: 40, fade: .bottom, scale: 1))
        XCTAssertEqual(image.height, 100)
        XCTAssertEqual(alpha(image, row: 0), 1, accuracy: 0.01)
        XCTAssertEqual(alpha(image, row: 59), 1, accuracy: 0.01)
        XCTAssertLessThan(alpha(image, row: 99), 0.05)
        let up = try XCTUnwrap(LoomVariableBlur.maskImage(height: 100, edgeSize: 40, fade: .top, scale: 1))
        XCTAssertLessThan(alpha(up, row: 0), 0.05)
        XCTAssertEqual(alpha(up, row: 99), 1, accuracy: 0.01)
    }

    func testMaskHeightIsCappedLikeEdgeEffectView() throws {
        let image = try XCTUnwrap(LoomVariableBlur.maskImage(height: 5000, edgeSize: 60, fade: .bottom, scale: 2))
        XCTAssertEqual(image.height, Int(LoomVariableBlur.maxMaskHeight * 2))
        XCTAssertEqual(LoomVariableBlur.alphas.count, LoomVariableBlur.locations.count)
    }

    func testBackdropMaterialHostsOneVariableBlurLayer() throws {
        let (view, window) = try render("""
        ZStack {
            Rect().frame(width: 200, height: 120).backdrop(material: "variableBlur", blur: 1, fade: "bottom", edgeSize: 80).id("edge")
        }
        """)
        let host = try layer(view, id: "edge")
        let blurs = (host.sublayers ?? []).filter { $0.name == LoomVariableBlur.layerName }
        if NSClassFromString("CABackdropLayer") != nil {
            XCTAssertEqual(blurs.count, 1)
            XCTAssertEqual(blurs.first?.bounds.size, CGSize(width: 200, height: 120))
            XCTAssertNil(host.backgroundFilters?.first)
        }
        _ = window
    }
}

final class GlassAncestorPressTests: XCTestCase {
    private func root(_ source: String) throws -> Element {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let runtime = LoomRuntime(document: doc, trust: .app)
        _ = runtime.flush()
        return runtime.root
    }

    private func find(_ root: Element, _ id: String) -> Element? {
        var found: Element?
        root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testFlaggedChildGlassTakesTheHitAreaPress() throws {
        let root = try root("""
        ZStack {
            ZStack {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true, ancestorPress: true).id("glass")
            }.frame(width: 64, height: 64).onTap { emit("tap") }.id("hit")
            ZStack {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true).id("plain")
            }.frame(width: 64, height: 64).onTap { emit("tap") }.id("row")
        }
        """)
        let hit = try XCTUnwrap(find(root, "hit"))
        XCTAssertTrue(LoomGlassTouch.target(hit) === find(root, "glass"))
        let row = try XCTUnwrap(find(root, "row"))
        XCTAssertNil(LoomGlassTouch.target(row))
        let glass = try XCTUnwrap(find(root, "glass"))
        XCTAssertTrue(LoomGlassTouch.target(glass) === glass)
    }
}

final class BounceScaleTests: XCTestCase {
    func testBounceStartsAtTheGivenScale() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        state on = false
        on show() { on = true }
        ZStack {
            if on {
                Rect().frame(width: 40, height: 40).transition("bounce@0.5").id("pill")
            }
        }
        """).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        XCTAssertTrue(view.handle("show"))
        view.updateNow()
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == "pill" { found = $0 } }
        let layer = try XCTUnwrap(found?.renderObject as? CALayer)
        let appear = try XCTUnwrap(layer.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertEqual((appear.fromValue as? NSNumber)?.doubleValue ?? 0, 0.5, accuracy: 0.0001)
        let opacity = try XCTUnwrap(layer.animation(forKey: "appearOpacity") as? CABasicAnimation)
        XCTAssertEqual(opacity.duration, 0.2, accuracy: 0.0001)
        _ = window
    }
}
