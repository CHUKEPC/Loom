import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ImageIdentityHandoffTests: XCTestCase {
    private final class Source: LoomImageSource {
        var synchronous: Set<String> = []
        var held: [String: (CGImage?, Bool) -> Void] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("item:") }

        func contentIdentity(_ name: String) -> String { String(name.split(separator: "@").first ?? "") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if synchronous.contains(name) {
                update(FakeImageSource.image(name), false)
                return nil
            }
            held[name] = update
            return LoomImageRequest {}
        }
    }

    private let document = """
    state still = false
    state name = "item:1@a"
    VStack {
        if still {
            Image(name).frame(width: 40, height: 40)
        } else {
            ZStack(alignment: .topLeading) {
                Image(name).frame(width: 40, height: 40)
                Rect().background("#00000066").frame(width: 10, height: 10)
            }.frame(width: 40, height: 40).clip()
        }
    }
    """

    private func imageLayer(_ view: LoomView) -> CALayer? {
        var found: CALayer?
        view.runtime.root.forEachDescendant { element in
            if found == nil, element.kind == .image { found = element.renderObject as? CALayer }
        }
        return found
    }

    private func view(_ images: Source) throws -> LoomView {
        _ = NSApplication.shared
        let view = LoomView(document: try LoomCompiler.compile(document), frame: NSRect(x: 0, y: 0, width: 100, height: 100), images: images)
        view.updateNow()
        return view
    }

    func testARecreatedImageKeepsTheSameContentUntilItsNewNameLoads() throws {
        let images = Source()
        images.synchronous = ["item:1@a"]
        let view = try view(images)
        let before = try XCTUnwrap(imageLayer(view))
        XCTAssertTrue(before.contents as! CGImage === FakeImageSource.image("item:1@a"))

        view.runtime.set("still", .bool(true))
        view.runtime.set("name", .string("item:1@b"))
        view.updateNow()
        let after = try XCTUnwrap(imageLayer(view))
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:1@a"), "no blank frame while the same content reloads under its new name")
        XCTAssertTrue(ImageLayer.handoff.isEmpty)

        try XCTUnwrap(images.held["item:1@b"])(FakeImageSource.image("item:1@b"), false)
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:1@b"))
    }

    func testARecreatedImageOfOtherContentStartsEmpty() throws {
        let images = Source()
        images.synchronous = ["item:1@a"]
        let view = try view(images)
        XCTAssertNotNil(imageLayer(view)?.contents)

        view.runtime.set("still", .bool(true))
        view.runtime.set("name", .string("item:2@a"))
        view.updateNow()
        let after = try XCTUnwrap(imageLayer(view))
        XCTAssertNil(after.contents)
        try XCTUnwrap(images.held["item:2@a"])(FakeImageSource.image("item:2@a"), false)
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:2@a"))
    }
}
