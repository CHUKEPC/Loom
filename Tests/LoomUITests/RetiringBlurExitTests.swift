import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RetiringBlurExitTests: XCTestCase {
    private func make(blockTransition: String, labelTransition: String) throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            if big {
                Rect().fill(.blue).frame(width: 80, height: 80).id("new")
            } else {
                ZStack(alignment: .topLeading) {
                    Rect().fill(.red).frame(width: 100, height: 100)
                    Text("Label").font(size: 13).margin(leading: 10, top: 20)\(labelTransition).id("label")
                }.frame(width: 100, height: 100)\(blockTransition).id("block")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    private func flipped(_ view: LoomView) throws -> (block: LoomLayer, label: LoomLayer) {
        let block = try XCTUnwrap(view.element(id: "block")?.renderObject as? LoomLayer)
        let label = try XCTUnwrap(view.element(id: "label")?.renderObject as? LoomLayer)
        view.runtime.set("big", .bool(true))
        view.updateNow()
        return (block, label)
    }

    func testABlurredExitInsideARetiringBlockPlaysOnItsOwnLayer() throws {
        let view = try make(blockTransition: #".transition("fade/0.2|fade/0.2")"#, labelTransition: #".transition("fade/0.5+blur8+lift|fade/0.5+blur8+lift")"#)
        let (block, label) = try flipped(view)
        XCTAssertNotNil(block.animation(forKey: "retire"))
        XCTAssertTrue(label.superlayer === block.superlayer)
        XCTAssertFalse(label.superlayer === block)
        let fade = try XCTUnwrap(label.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.5)
        XCTAssertNotNil(label.animation(forKey: LoomBlur.animationKey))
    }

    func testTheLiftedLayerKeepsItsPlaceInTheHost() throws {
        let view = try make(blockTransition: #".transition("fade/0.2|fade/0.2")"#, labelTransition: #".transition("fade/0.5+blur8+lift|fade/0.5+blur8+lift")"#)
        let block = try XCTUnwrap(view.element(id: "block")?.renderObject as? LoomLayer)
        let label = try XCTUnwrap(view.element(id: "label")?.renderObject as? LoomLayer)
        let host = try XCTUnwrap(block.superlayer)
        let before = host.convert(label.position, from: label.superlayer)
        view.runtime.set("big", .bool(true))
        view.updateNow()
        XCTAssertEqual(label.position.x, before.x, accuracy: 0.01)
        XCTAssertEqual(label.position.y, before.y, accuracy: 0.01)
    }

    func testABlurredExitWithoutLiftStaysInsideTheRetiringBlock() throws {
        let view = try make(blockTransition: #".transition("fade/0.2|fade/0.2")"#, labelTransition: #".transition("fade/0.5+blur8|fade/0.5+blur8")"#)
        let (block, label) = try flipped(view)
        XCTAssertTrue(label.superlayer === block)
        XCTAssertNil(label.animation(forKey: "retire"))
    }

    func testAnExitWithoutBlurStaysInsideTheRetiringBlock() throws {
        let view = try make(blockTransition: #".transition("fade/0.2|fade/0.2")"#, labelTransition: #".transition("fade/0.5|fade/0.5")"#)
        let (block, label) = try flipped(view)
        XCTAssertTrue(label.superlayer === block)
        XCTAssertNil(label.animation(forKey: "retire"))
    }

    func testABlurredExitInsideABlockWithoutAnExitStaysInsideIt() throws {
        let view = try make(blockTransition: ".background(.green)", labelTransition: #".transition("fade/0.5+blur8+lift|fade/0.5+blur8+lift")"#)
        let block = try XCTUnwrap(view.element(id: "block")?.renderObject as? LoomLayer)
        let label = try XCTUnwrap(view.element(id: "label")?.renderObject as? LoomLayer)
        view.runtime.animateNextFlush(0.3)
        view.runtime.set("big", .bool(true))
        view.updateNow()
        XCTAssertNotNil(block.animation(forKey: "retire"))
        XCTAssertTrue(label.superlayer === block)
    }
}
