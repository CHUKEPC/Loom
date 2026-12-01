import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class SoftMedia: LoomNativeControl {
    let view: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class NativeSoftTransitionTests: XCTestCase {
    static let behaviors = [
        "1. nativeSoftGrow@1.15/0.3 grows a hosted view from 1.15 on the TGUIKit soft spring (mass 3, stiffness 1000, damping 500, 0.5 s stretched to 0.3 s) with a 0.2 s fade-in",
        "2. nativeSoftGrow without a scale starts from 0.1",
        "3. shrink@0.75/0.2/easeOut leaves a hosted view with a 0.2 s fade and scale to 0.75 and removes it afterwards",
        "4. nativeSoftShrink leaves a hosted view on the soft spring with the 0.2 s fade",
        "5. springGrow and grow keep their own animations",
        "6. softGrow and softShrink on a hosted view keep their old behaviour: no appear animation and a plain fade out",
    ]

    private var made: [String: SoftMedia] = [:]
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func view(_ transition: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open {
                Media("page").frame(width: 120, height: 80).transition("\(transition)").id("page")
            }
        }.frame(width: 300, height: 300)
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.media = { [unowned self] e, _ in
            let m = SoftMedia()
            self.made[e.style.image] = m
            return m
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func open(_ view: LoomView) {
        view.runtime.set("open", .bool(true))
        view.updateNow()
    }

    private func close(_ view: LoomView) {
        view.runtime.set("open", .bool(false))
        view.updateNow()
    }

    private func scale(_ value: Any?) throws -> CGFloat {
        let transform = try XCTUnwrap((value as? NSValue)?.caTransform3DValue)
        return transform.m11
    }

    func testSoftGrowStartsFromTheScaleOnTheSoftSpring() throws {
        let view = try view("nativeSoftGrow@1.15/0.3|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CASpringAnimation, Self.behaviors[0])
        XCTAssertEqual(spring.keyPath, "transform", Self.behaviors[0])
        XCTAssertEqual(spring.mass, 3, Self.behaviors[0])
        XCTAssertEqual(spring.stiffness, 1000, Self.behaviors[0])
        XCTAssertEqual(spring.damping, 500, Self.behaviors[0])
        XCTAssertEqual(spring.duration, 0.5, Self.behaviors[0])
        XCTAssertEqual(spring.speed, Float(0.5 / 0.3), accuracy: 0.0001, Self.behaviors[0])
        XCTAssertEqual(try scale(spring.fromValue), 1.15, accuracy: 0.0001, Self.behaviors[0])
        XCTAssertEqual(try scale(spring.toValue), 1, accuracy: 0.0001, Self.behaviors[0])
        let fade = try XCTUnwrap(layer.animation(forKey: "loom.appearOpacity") as? CABasicAnimation, Self.behaviors[0])
        XCTAssertEqual(fade.fromValue as? Float, 0, Self.behaviors[0])
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001, Self.behaviors[0])
    }

    func testSoftGrowDefaultsToTenPercent() throws {
        let view = try view("nativeSoftGrow|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CASpringAnimation, Self.behaviors[1])
        XCTAssertEqual(try scale(spring.fromValue), 0.1, accuracy: 0.0001, Self.behaviors[1])
    }

    func testShrinkLeavesWithTheBetaFadeAndScale() throws {
        let view = try view("nativeSoftGrow@1.15/0.3|shrink@0.75/0.2/easeOut")
        open(view)
        let page = try XCTUnwrap(made["page"])
        close(view)
        XCTAssertTrue(page.view.superview === view, Self.behaviors[2])
        let layer = try XCTUnwrap(page.view.layer)
        let fade = try XCTUnwrap(layer.animation(forKey: "loom.retire") as? CABasicAnimation, Self.behaviors[2])
        XCTAssertEqual(fade.toValue as? Float, 0, Self.behaviors[2])
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001, Self.behaviors[2])
        let shrink = try XCTUnwrap(layer.animation(forKey: "loom.retireScale") as? CABasicAnimation, Self.behaviors[2])
        XCTAssertEqual(try scale(shrink.toValue), 0.75, accuracy: 0.0001, Self.behaviors[2])
        XCTAssertEqual(shrink.duration, 0.2, accuracy: 0.0001, Self.behaviors[2])
        let deadline = Date().addingTimeInterval(5)
        while page.view.superview != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(page.view.superview, Self.behaviors[2])
        XCTAssertNil(layer.animation(forKey: "loom.retire"), Self.behaviors[2])
        XCTAssertNil(layer.animation(forKey: "loom.retireScale"), Self.behaviors[2])
    }

    func testSoftShrinkLeavesOnTheSoftSpring() throws {
        let view = try view("|nativeSoftShrink@0.75/0.3")
        open(view)
        let page = try XCTUnwrap(made["page"])
        close(view)
        let layer = try XCTUnwrap(page.view.layer)
        let fade = try XCTUnwrap(layer.animation(forKey: "loom.retire") as? CABasicAnimation, Self.behaviors[3])
        XCTAssertEqual(fade.toValue as? Float, 0, Self.behaviors[3])
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001, Self.behaviors[3])
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.retireScale") as? CASpringAnimation, Self.behaviors[3])
        XCTAssertEqual(spring.mass, 3, Self.behaviors[3])
        XCTAssertEqual(spring.stiffness, 1000, Self.behaviors[3])
        XCTAssertEqual(spring.damping, 500, Self.behaviors[3])
        XCTAssertEqual(spring.speed, Float(0.5 / 0.3), accuracy: 0.0001, Self.behaviors[3])
        XCTAssertEqual(try scale(spring.toValue), 0.75, accuracy: 0.0001, Self.behaviors[3])
    }

    func testSpringGrowKeepsItsSpring() throws {
        let view = try view("springGrow@1.15/0.3|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CASpringAnimation, Self.behaviors[4])
        XCTAssertEqual(spring.mass, 5, Self.behaviors[4])
        XCTAssertEqual(spring.stiffness, 900, Self.behaviors[4])
        XCTAssertEqual(spring.damping, 88, Self.behaviors[4])
    }

    func testPlainSoftGrowStaysANoOpForHostedViews() throws {
        let view = try view("softGrow@1.15/0.3|softShrink@0.75/0.3")
        open(view)
        let page = try XCTUnwrap(made["page"])
        let layer = try XCTUnwrap(page.view.layer)
        XCTAssertNil(layer.animation(forKey: "loom.appear"), Self.behaviors[5])
        XCTAssertNil(layer.animation(forKey: "loom.appearOpacity"), Self.behaviors[5])
        close(view)
        XCTAssertNotNil(layer.animation(forKey: "loom.retire") as? CABasicAnimation, Self.behaviors[5])
        XCTAssertNil(layer.animation(forKey: "loom.retireScale"), Self.behaviors[5])
    }
}
