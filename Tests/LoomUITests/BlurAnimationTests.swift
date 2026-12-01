import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class BlurAnimationTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.trust = .app
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func radius(_ l: CALayer) -> Double? {
        (l.value(forKeyPath: LoomBlur.keyPath) as? NSNumber)?.doubleValue
    }

    private func finish(_ l: LoomLayer, key: String) throws {
        let a = try XCTUnwrap(l.animation(forKey: key))
        let delegate = try XCTUnwrap(a.delegate)
        l.removeAnimation(forKey: key)
        delegate.animationDidStop?(a, finished: true)
    }

    func testStaticBlurIsTheGaussianBlurFilterWithAnAddressableRadius() throws {
        let view = try view("ZStack { Rect().frame(width: 40, height: 40).fill(.accent).blur(5).id(\"b\") }")
        let l = try layer(view, "b")
        XCTAssertEqual(l.filters?.count, 1)
        XCTAssertEqual(radius(l), 5)
        XCTAssertNil(l.animation(forKey: LoomBlur.animationKey))
    }

    func testAnimatedBlurSpringsToZeroFromTheShownRadiusThenDropsTheFilter() throws {
        let view = try view("""
        state on = false
        ZStack { Rect().frame(width: 40, height: 40).fill(.accent).blur(on ? 0 : 5).animation(stiffness: 555.027, damping: 47.118, mass: 1).id("b") }
        """)
        let l = try layer(view, "b")
        XCTAssertEqual(radius(l), 5)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let spring = try XCTUnwrap(l.animation(forKey: LoomBlur.animationKey) as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "filters.gaussianBlur.inputRadius")
        XCTAssertEqual((spring.fromValue as? NSNumber)?.doubleValue, 5)
        XCTAssertEqual((spring.toValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual(spring.stiffness, 555.027, accuracy: 0.001)
        XCTAssertEqual(spring.damping, 47.118, accuracy: 0.001)
        XCTAssertEqual(radius(l), 0)
        XCTAssertEqual(l.filters?.count, 1, "the filter stays while the radius animates")
        try finish(l, key: LoomBlur.animationKey)
        XCTAssertNil(l.filters, "no idle filter once the blur is gone")
        XCTAssertFalse(l.hasFilters)
    }

    func testBlurFromNothingAnimatesFromZero() throws {
        let view = try view("""
        state on = false
        ZStack { Rect().frame(width: 40, height: 40).fill(.accent).blur(on ? 6 : 0).animation(duration: 0.15, curve: "easeOut").id("b") }
        """)
        let l = try layer(view, "b")
        XCTAssertNil(l.filters)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: LoomBlur.animationKey) as? CABasicAnimation)
        XCTAssertEqual((a.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((a.toValue as? NSNumber)?.doubleValue, 6)
        XCTAssertEqual(a.duration, 0.15)
        XCTAssertEqual(a.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(radius(l), 6)
        try finish(l, key: LoomBlur.animationKey)
        XCTAssertEqual(l.filters?.count, 1, "a blur that stays keeps its filter")
    }

    func testUnanimatedChangeToZeroDropsTheFilterAtOnce() throws {
        let view = try view("""
        state on = false
        ZStack { Rect().frame(width: 40, height: 40).fill(.accent).blur(on ? 0 : 5).id("b") }
        """)
        let l = try layer(view, "b")
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertNil(l.filters)
        XCTAssertNil(l.animation(forKey: LoomBlur.animationKey))
    }

    func testTransitionSidesBlurInAndOut() throws {
        let view = try view("""
        state items = ["a"]
        HStack(spacing: 0) {
            for b in items key b {
                Rect().frame(width: 20, height: 20).fill(.accent).transition("grow@0.1+blur6/0.15|shrink@0.1+blur6").animation(duration: 0.2, curve: "easeInOut").id(b)
            }
        }
        """)
        let a = try layer(view, "a")
        if a.animation(forKey: LoomBlur.animationKey) != nil { try finish(a, key: LoomBlur.animationKey) }
        XCTAssertNil(a.filters)
        view.runtime.set("items", .list([.string("b")]))
        view.updateNow()
        let b = try layer(view, "b")
        let grow = try XCTUnwrap(b.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(grow.fromValue as? CGFloat, 0.1)
        let blurIn = try XCTUnwrap(b.animation(forKey: LoomBlur.animationKey) as? CABasicAnimation)
        XCTAssertEqual((blurIn.fromValue as? NSNumber)?.doubleValue, 6)
        XCTAssertEqual((blurIn.toValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual(blurIn.duration, 0.15)
        XCTAssertEqual(blurIn.timingFunction, CAMediaTimingFunction(name: .easeOut))
        try finish(b, key: LoomBlur.animationKey)
        XCTAssertNil(b.filters)
        let shrink = try XCTUnwrap(a.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertEqual(shrink.toValue as? CGFloat, 0.1)
        let blurOut = try XCTUnwrap(a.animation(forKey: LoomBlur.animationKey) as? CABasicAnimation)
        XCTAssertEqual((blurOut.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((blurOut.toValue as? NSNumber)?.doubleValue, 6)
        XCTAssertEqual(blurOut.duration, 0.2)
        XCTAssertEqual(blurOut.fillMode, .forwards)
    }

    func testTransitionSuffixParsing() throws {
        let owner = try XCTUnwrap(view("ZStack { Rect().frame(width: 4, height: 4) }").runtime.root)
        XCTAssertEqual(Renderer.scaled(Renderer.motion("grow@0.1+blur6", owner: owner).kind).scale, 0.1)
        let (base, radius, duration) = LoomBlur.transition("springShrink@0.5/0.3+blur4/0.1")
        XCTAssertEqual(base, "springShrink@0.5/0.3")
        XCTAssertEqual(radius, 4)
        XCTAssertEqual(duration, 0.1)
        XCTAssertEqual(Renderer.motion("springShrink@0.5/0.3+blur4/0.1", owner: owner).duration, 0.3)
        XCTAssertNil(LoomBlur.transition("grow").radius)
    }

    func testKeyframeBlurTrackAddsTheFilterForItsRunAndDropsItAfter() throws {
        let view = try view("""
        state on = true
        ZStack { Rect().frame(width: 40, height: 40).fill(.accent).keyframes(blur: on ? [0, 4, 0] : [], duration: 0.5).id("b") }
        """)
        let l = try layer(view, "b")
        let kf = try XCTUnwrap(l.animation(forKey: LoomBlur.keyframeKey) as? CAKeyframeAnimation)
        XCTAssertEqual(kf.keyPath, LoomBlur.keyPath)
        XCTAssertEqual(kf.values?.compactMap { ($0 as? NSNumber)?.doubleValue }, [0, 4, 0])
        XCTAssertEqual(radius(l), 0)
        try finish(l, key: LoomBlur.keyframeKey)
        XCTAssertNil(l.filters)
        XCTAssertEqual(LoomKeyframes.parse(.record(["blur": .list([.int(0), .int(3)])]))?.values["blur"], [0, 3])
    }
}
