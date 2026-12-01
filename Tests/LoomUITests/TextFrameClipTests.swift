import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class TextFrameClipTests: XCTestCase {
    static let legacyBehaviors = [
        "1. A legacy view sets cornerRadius 10 with the continuous curve on every direct sublayer, so its text views clip glyph ink at their frame corners; CA clamps the radius to half the frame height",
        "2. A Loom Text expresses that clip with .cornerRadius(10, curve: \"continuous\").clip(): the text layer clips to its own frame with the clamped continuous corner, and the glyph raster itself is unchanged",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func render(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testCentredTextClipsToItsFrameWithTheClampedContinuousCorner() throws {
        let view = try render("""
        VStack {
            Text("This call is end-to-end encrypted").font(size: 14, weight: .medium).textAlign(.center).frame(maxWidth: 260).cornerRadius(10, curve: "continuous").clip().id("clipped")
            Text("This call is end-to-end encrypted").font(size: 14, weight: .medium).textAlign(.center).frame(maxWidth: 260).id("plain")
        }
        """)
        let clipped = try XCTUnwrap(view.element(id: "clipped")?.renderObject as? TextLayer)
        let plain = try XCTUnwrap(view.element(id: "plain")?.renderObject as? TextLayer)
        XCTAssertTrue(clipped.masksToBounds, Self.legacyBehaviors[0])
        XCTAssertEqual(clipped.cornerRadius, min(10, clipped.bounds.height / 2), Self.legacyBehaviors[0])
        XCTAssertEqual(clipped.cornerCurve, .continuous, Self.legacyBehaviors[0])
        XCTAssertFalse(plain.masksToBounds)
        XCTAssertEqual(plain.cornerRadius, 0)
        XCTAssertEqual(clipped.bounds.size, plain.bounds.size, Self.legacyBehaviors[1])
        XCTAssertEqual(clipped.box?.size, plain.box?.size, Self.legacyBehaviors[1])
        XCTAssertEqual(clipped.box?.origins, plain.box?.origins, Self.legacyBehaviors[1])
    }

    func testOnlySelectedLayersPreserveFractionalFrameOnResize() throws {
        let view = try render("""
        state cardWidth = 49.25
        VStack(alignment: .leading) {
            Rect().frame(width: cardWidth, height: 20).background(.white).cornerRadius(10, curve: "continuous").clip().hardEdges()
                .margin(leading: 0.25).id("native-card")
            Rect().frame(width: cardWidth, height: 20).background(.white).cornerRadius(10, curve: "continuous").clip().hardEdges()
                .margin(leading: 0.25).id("ordinary-card")
        }
        """)
        let native = try XCTUnwrap(view.element(id: "native-card"))
        let ordinary = try XCTUnwrap(view.element(id: "ordinary-card"))
        for scale: CGFloat in [1, 2] {
            view.setDeveloperRasterScale(scale)
            view.fractionalLayerFrameIDs = ["native-card"]
            for width: CGFloat in [49.25, 63.625] {
                view.runtime.set("cardWidth", .double(width))
                view.renderDeveloperFrame()
                let nativeLayer = try XCTUnwrap(native.renderObject as? CALayer)
                let ordinaryLayer = try XCTUnwrap(ordinary.renderObject as? CALayer)
                let ordinaryFrame = view.frameInRoot(ordinary)
                let snappedLeading = (ordinaryFrame.minX * scale).rounded() / scale
                let snappedTrailing = (ordinaryFrame.maxX * scale).rounded() / scale
                XCTAssertEqual(view.rect(of: native).minX, view.frameInRoot(native).minX, accuracy: 0.0001)
                XCTAssertEqual(nativeLayer.bounds.width, width, accuracy: 0.0001)
                XCTAssertEqual(view.rect(of: ordinary).minX, snappedLeading, accuracy: 0.0001)
                XCTAssertEqual(ordinaryLayer.bounds.width, snappedTrailing - snappedLeading, accuracy: 0.0001)
                XCTAssertTrue(nativeLayer.masksToBounds)
                XCTAssertEqual(nativeLayer.cornerCurve, .continuous)
            }
            view.fractionalLayerFrameIDs = []
            view.renderDeveloperFrame()
            XCTAssertEqual((native.renderObject as? CALayer)?.bounds.width, (ordinary.renderObject as? CALayer)?.bounds.width)
        }
    }
}
