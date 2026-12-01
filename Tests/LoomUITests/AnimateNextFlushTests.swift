import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class ProbeControl: LoomNativeControl {
    let view: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class AnimateNextFlushTests: XCTestCase {
    private func make() throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile(#"""
        state first = 40
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: first).fillWidth().id("first")
                Rect().frame(height: 40).fillWidth().id("second")
            }
        }
        """#).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    func testTheNextFlushAnimatesWithTheGivenDurationOnly() throws {
        let view = try make()
        view.runtime.set("first", .int(80))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0)
        view.runtime.animateNextFlush(0.3)
        view.runtime.set("first", .int(120))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0.3)
        XCTAssertNotNil(view.element(id: "second")?.renderObject?.animationKeys())
        view.runtime.set("first", .int(40))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0)
    }

    func testTheNextFlushSlidesSiblingsOnTheGivenSpring() throws {
        let view = try make()
        let spring = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0.5), duration: 0.5, delay: 0)
        view.runtime.animateNextFlush(0.5, curve: spring)
        view.runtime.set("first", .int(120))
        view.updateNow()
        XCTAssertEqual(view.renderer.flushCurve, spring)
        let layer = try XCTUnwrap(view.element(id: "second")?.renderObject as? CALayer)
        let slides = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
        XCTAssertTrue(slides.contains { $0 is CASpringAnimation }, "keys \(layer.animationKeys() ?? [])")
        view.runtime.set("first", .int(40))
        view.updateNow()
        XCTAssertNil(view.renderer.flushCurve)
    }

    func testTheNextFlushMovesHostedViewsOnTheGivenSpring() throws {
        let probe = ProbeControl()
        let view = LoomView(document: try Document(data: LoomCompiler.compile(#"""
        state first = 40
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: first).fillWidth().id("first")
                Media("probe").frame(width: 100, height: 40).id("second")
            }
        }
        """#).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        view.media = { _, _ in probe }
        view.structuralAnimation = 0
        view.updateNow()
        let spring = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0.5), duration: 0.5, delay: 0)
        view.runtime.animateNextFlush(0.5, curve: spring)
        view.runtime.set("first", .int(120))
        view.updateNow()
        let layer = try XCTUnwrap(probe.view.layer)
        let animations = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) }
        XCTAssertTrue(animations.contains { $0 is CASpringAnimation }, "keys \(layer.animationKeys() ?? [])")
    }

    func testTheCurveFollowsTheLongestDurationRequestedForTheFlush() throws {
        let view = try make()
        let spring = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0.5), duration: 0.5, delay: 0)
        view.runtime.animateNextFlush(0.5, curve: spring)
        view.runtime.animateNextFlush(0.8)
        view.runtime.set("first", .int(120))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0.8)
        XCTAssertEqual(view.renderer.flushCurve?.duration, 0.8)
        XCTAssertEqual(view.renderer.flushCurve?.kind, spring.kind)
    }

    func testAFlushWithoutACurveSlidesOnEaseOut() throws {
        let view = try make()
        view.runtime.animateNextFlush(0.3)
        view.runtime.set("first", .int(120))
        view.updateNow()
        XCTAssertNil(view.renderer.flushCurve)
        let layer = try XCTUnwrap(view.element(id: "second")?.renderObject as? CALayer)
        let slides = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
        XCTAssertFalse(slides.isEmpty)
        XCTAssertFalse(slides.contains { $0 is CASpringAnimation })
    }

    func testNonPositiveDurationsAreIgnored() throws {
        let view = try make()
        view.runtime.animateNextFlush(0)
        view.runtime.animateNextFlush(-1)
        view.runtime.animateNextFlush(.nan)
        view.runtime.set("first", .int(80))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0)
    }

    func testAFlushWithoutChangesClearsIt() throws {
        let view = try make()
        view.runtime.animateNextFlush(0.3)
        view.updateNow()
        view.runtime.set("first", .int(80))
        view.updateNow()
        XCTAssertEqual(view.renderer.animation, 0)
    }
}
