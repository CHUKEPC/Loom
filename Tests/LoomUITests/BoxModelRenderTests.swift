import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class BoxModelRenderTests: XCTestCase {
    func render(_ source: String, trust: LoomTrust = .untrusted) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: trust)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func element(_ view: LoomView, id: String) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found!
    }

    func testLineHeightMatchesWebKit() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading) {
            Text("Ag\\nAg\\nAg").font(size: 15).lineHeight(1.3).id("a")
            Text("Ag\\nAg\\nAg").font(size: 14).lineHeight(1.6).id("b")
            Text("Ag").font(size: 12).lineHeight(points: 20).id("c")
            Text("Ag").font(size: 14).id("plain")
        }
        """)
        let fonts = TextSystem(theme: .light)
        let a = element(view, id: "a"), b = element(view, id: "b"), c = element(view, id: "c")
        XCTAssertEqual(a.frame.height, 58.5, accuracy: 0.01)
        XCTAssertEqual(b.frame.height, 67.2, accuracy: 0.01)
        XCTAssertEqual(c.frame.height, 20, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(fonts.box(a, maxWidth: 300).origins.first?.y), 15.41, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(fonts.box(b, maxWidth: 300).origins.first?.y), 16.48, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(fonts.box(c, maxWidth: 300).origins.first?.y), 14.53, accuracy: 0.5)
        XCTAssertEqual(element(view, id: "plain").frame.height, 17)
        _ = window
    }

    func testFirstLineIndentReservesRoomForChatPreviewMedia() throws {
        let (view, window) = try render("""
        VStack {
            Text("one two three four five six")
                .font(size: 13).firstLineIndent(39).lineLimit(2).frame(width: 108).id("indented")
            Text("one two three four five six")
                .font(size: 13).lineLimit(2).frame(width: 108).id("plain")
        }
        """)
        let fonts = TextSystem(theme: .light)
        let indented = fonts.box(element(view, id: "indented"), maxWidth: 108)
        let plain = fonts.box(element(view, id: "plain"), maxWidth: 108)

        XCTAssertEqual(indented.origins.map { $0.x }, [39, 0])
        XCTAssertEqual(plain.origins.map { $0.x }, [0, 0])
        let indentedFirst = try XCTUnwrap(indented.lines.first)
        let plainFirst = try XCTUnwrap(plain.lines.first)
        XCTAssertLessThan(CTLineGetStringRange(indentedFirst).length, CTLineGetStringRange(plainFirst).length)
        let indentedLast = try XCTUnwrap(indented.lines.last)
        XCTAssertGreaterThan(CTLineGetTypographicBounds(indentedLast, nil, nil, nil), 69)
        XCTAssertLessThanOrEqual(indented.size.width, 108)
        _ = window
    }

    func testCornersBordersAndDash() throws {
        let (view, window) = try render("""
        VStack {
            Rect().frame(width: 40, height: 20).fill(.blue).cornerRadius(topLeading: 6, topTrailing: 6).id("top")
            Rect().frame(width: 40, height: 20).fill(.blue).cornerRadius(10).cornerRadius(bottomLeading: 2).id("bubble")
            Text("q").border(.blue, leading: 4).id("side")
            Rect().frame(width: 40, height: 20).border(.separator, 1, dash: [4, 2]).cornerRadius(4).id("dash")
            Rect().frame(width: 40, height: 20).fill(.blue).cornerRadius(8).id("plain")
        }
        """)
        let top = try XCTUnwrap(element(view, id: "top").renderObject as? LoomLayer)
        XCTAssertEqual(top.cornerRadius, 6)
        XCTAssertEqual(top.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        XCTAssertNil(top.sublayers?.first { $0 is LoomBoxFillLayer })
        let bubble = try XCTUnwrap(element(view, id: "bubble").renderObject as? LoomLayer)
        XCTAssertNotNil(bubble.sublayers?.first { $0 is LoomBoxFillLayer })
        XCTAssertNil(bubble.backgroundColor)
        let side = try XCTUnwrap(element(view, id: "side").renderObject as? LoomLayer)
        let sideBorder = try XCTUnwrap(side.sublayers?.first { $0 is LoomBorderLayer } as? LoomBorderLayer)
        XCTAssertEqual(sideBorder.path?.boundingBox.width, 4)
        XCTAssertEqual(side.borderWidth, 0)
        let dash = try XCTUnwrap(element(view, id: "dash").renderObject as? LoomLayer)
        let dashBorder = try XCTUnwrap(dash.sublayers?.first { $0 is LoomBorderLayer } as? LoomBorderLayer)
        XCTAssertEqual(dashBorder.lineDashPattern, [4, 2])
        let plain = try XCTUnwrap(element(view, id: "plain").renderObject as? LoomLayer)
        XCTAssertEqual(plain.maskedCorners, LoomCornerRadii.all)
        XCTAssertNil(plain.sublayers?.first { $0 is LoomBorderLayer || $0 is LoomBoxFillLayer })
        _ = window
    }

    func testMarginLeavesTheHitAreaAlone() throws {
        let (view, window) = try render("""
        state taps = 0
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 100, height: 30).fill(.blue).margin(top: 20, leading: 20).onTap { taps += 1 }.id("r")
        }
        """)
        let r = element(view, id: "r")
        XCTAssertEqual(r.frame.minX, 20)
        XCTAssertEqual(r.frame.size, CGSize(width: 100, height: 30))
        _ = window
    }

    func testOversizedCornerRadiusClampsToACapsule() throws {
        let (view, window) = try render("""
        VStack(spacing: 4) {
            HStack { Text("a") }.frame(width: 60, height: 26).background("#ff0000").cornerRadius(999).id("plain")
            HStack { Text("b") }.frame(width: 60, height: 26).background("#ff0000").cornerRadius(999, curve: "continuous").clip().id("continuous")
            Rect().frame(width: 40, height: 20).background("#ff0000").cornerRadius(999).id("rect")
            Rect().frame(width: 40, height: 20).background("#ff0000").cornerRadius(6).id("small")
        }
        """)
        func layer(_ id: String) -> CALayer? { element(view, id: id).renderObject as? CALayer }
        XCTAssertEqual(layer("plain")?.cornerRadius, 13)
        XCTAssertEqual(layer("continuous")?.cornerRadius, 13)
        XCTAssertEqual(layer("continuous")?.cornerCurve, .continuous)
        XCTAssertEqual(layer("rect")?.cornerRadius, 10)
        XCTAssertEqual(layer("small")?.cornerRadius, 6)
        _ = window
    }

    func testAppLayerCanKeepAnUnclampedContinuousRadius() throws {
        let source = """
        state clamp = false
        VStack { Rect().frame(width: 100, height: 19).background("#ff0000").cornerRadius(10, curve: "continuous", clamp: clamp).clip().id("card") }
        """
        let (app, appWindow) = try render(source, trust: .app)
        let (untrusted, untrustedWindow) = try render(source)
        defer {
            appWindow.close()
            untrustedWindow.close()
        }
        let layer = try XCTUnwrap(element(app, id: "card").renderObject as? CALayer)
        XCTAssertEqual(layer.cornerRadius, 10)
        XCTAssertEqual(layer.cornerCurve, .continuous)
        XCTAssertEqual((element(untrusted, id: "card").renderObject as? CALayer)?.cornerRadius, 9.5)

        app.runtime.set("clamp", .bool(true))
        app.updateNow()
        XCTAssertEqual(layer.cornerRadius, 9.5)
    }
}
