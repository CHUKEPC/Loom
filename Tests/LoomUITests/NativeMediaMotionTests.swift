import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class MotionMedia: LoomNativeControl {
    let view: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class NativeMediaMotionTests: XCTestCase {
    private var made: [String: MotionMedia] = [:]

    private func items(_ keys: [String]) -> Value {
        .list(keys.enumerated().map { .record(["k": .string($0.element), "x": .double(Double($0.offset * 24))]) })
    }

    private func view(_ transition: String = "springGrow|springShrink") throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state items = [["k": "a", "x": 0], ["k": "b", "x": 24], ["k": "c", "x": 48]]
        ZStack(alignment: .topLeading) {
            for b in items key b.k {
                Media("m:\\(b.k)").frame(width: 30, height: 30).margin(leading: b.x).transition("\(transition)").animation(duration: 0.2, curve: "easeInOut")
            }
        }
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        view.media = { [unowned self] e, _ in
            let m = MotionMedia()
            self.made[e.style.image] = m
            return m
        }
        view.updateNow()
        return view
    }

    func testFirstRenderDoesNotAnimate() throws {
        _ = try view()
        let a = try XCTUnwrap(made["m:a"])
        XCTAssertNil(a.view.layer?.animation(forKey: "loom.appear"))
    }

    func testRemovedMediaShrinksAboutItsCentreThenLeaves() throws {
        let view = try view()
        let a = try XCTUnwrap(made["m:a"])
        view.runtime.set("items", items(["b", "c"]))
        view.updateNow()
        XCTAssertTrue(a.view.superview === view, "the leaving view stays until its exit finishes")
        let layer = try XCTUnwrap(a.view.layer)
        let shrink = try XCTUnwrap(layer.animation(forKey: "loom.retireScale") as? CASpringAnimation)
        XCTAssertEqual(shrink.keyPath, "transform")
        let to = try XCTUnwrap((shrink.toValue as? NSValue)?.caTransform3DValue)
        let centre = CGPoint(x: 15, y: 15)
        let mapped = CGPoint(x: to.m11 * centre.x + to.m41, y: to.m22 * centre.y + to.m42)
        XCTAssertEqual(to.m11, 0.2, accuracy: 0.0001)
        XCTAssertEqual(mapped.x, centre.x, accuracy: 0.0001)
        XCTAssertEqual(mapped.y, centre.y, accuracy: 0.0001)
        XCTAssertNotNil(layer.animation(forKey: "loom.retire"))
        let deadline = Date().addingTimeInterval(5)
        while (a.view.superview != nil || layer.animation(forKey: "loom.retire") != nil) && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(a.view.superview)
        XCTAssertNil(layer.animation(forKey: "loom.retire"))
    }

    func testKeptMediaMovesWithTheElementAnimation() throws {
        let view = try view()
        let b = try XCTUnwrap(made["m:b"])
        let start = b.view.frame
        view.runtime.set("items", items(["b", "c"]))
        view.updateNow()
        XCTAssertNotEqual(b.view.frame.origin.x, start.origin.x)
        XCTAssertNotNil(b.view.layer?.animation(forKey: "position"))
    }

    func testInsertedMediaGrowsFromAFifthWithAFade() throws {
        let view = try view("grow|shrink")
        view.runtime.set("items", items(["a", "b", "c", "d"]))
        view.updateNow()
        let d = try XCTUnwrap(made["m:d"])
        let grow = try XCTUnwrap(d.view.layer?.animation(forKey: "loom.appear") as? CABasicAnimation)
        XCTAssertEqual((grow.fromValue as? NSValue)?.caTransform3DValue.m11 ?? 0, 0.2, accuracy: 0.0001)
        XCTAssertEqual(grow.duration, 0.2)
        XCTAssertNotNil(d.view.layer?.animation(forKey: "loom.appearOpacity"))
    }

    func testMediaWithoutAnExitIsRemovedAtOnce() throws {
        let view = try view("fade")
        let a = try XCTUnwrap(made["m:a"])
        view.runtime.set("items", items(["b", "c"]))
        view.updateNow()
        XCTAssertNil(a.view.superview)
    }
}
