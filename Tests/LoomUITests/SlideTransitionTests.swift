import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class SlideMedia: LoomNativeControl {
    let view: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class SlideTransitionTests: XCTestCase {
    static let behaviors = [
        "1. slideRight enters a hosted view from its own width on the right, additively, with no fade",
        "2. The /duration/spring suffix plays the TGUIKit spring (mass 3, stiffness 1000, damping 500, 0.5 s stretched to the duration)",
        "3. @distance sets the travel and slideBottomFade fades in too, entering from below in the flipped view",
        "4. A hosted view leaves by sliding out opaque and is removed when the slide ends",
        "5. A drawn view slides in and out with the same kinds",
        "6. slideLeft and slideTop travel to the other edges and kinds that are not slides are unchanged",
        "7. A page and its dim in an aboveNatives subtree draw over the other hosted views, and the page keeps its view while it slides out",
    ]

    private var made: [String: SlideMedia] = [:]
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func view(_ transition: String, drawn: Bool = false) throws -> LoomView {
        let body = drawn
            ? "Rect().background(\"#ff0000\").frame(width: 120, height: 80).transition(\"\(transition)\").id(\"page\")"
            : "Media(\"page\").frame(width: 120, height: 80).transition(\"\(transition)\").id(\"page\")"
        let view = LoomView(document: try LoomCompiler.compile("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open {
                \(body)
            }
        }.frame(width: 300, height: 300)
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.media = { [unowned self] e, _ in
            let m = SlideMedia()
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

    private func point(_ value: Any?) throws -> CGPoint {
        try XCTUnwrap((value as? NSValue)?.pointValue)
    }

    func testNativeEntersFromItsWidthWithoutAFade() throws {
        let view = try view("slideRight/0.4|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let slide = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CABasicAnimation, Self.behaviors[0])
        XCTAssertEqual(slide.keyPath, "position", Self.behaviors[0])
        XCTAssertTrue(slide.isAdditive, Self.behaviors[0])
        XCTAssertEqual(try point(slide.fromValue), CGPoint(x: 120, y: 0), Self.behaviors[0])
        XCTAssertEqual(try point(slide.toValue), .zero, Self.behaviors[0])
        XCTAssertEqual(slide.duration, 0.4, Self.behaviors[0])
        XCTAssertNil(layer.animation(forKey: "loom.appearOpacity"), Self.behaviors[0])
    }

    func testSpringSuffixIsTheTGUIKitSpring() throws {
        let view = try view("slideRight/0.4/spring|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CASpringAnimation, Self.behaviors[1])
        XCTAssertEqual(spring.mass, 3, Self.behaviors[1])
        XCTAssertEqual(spring.stiffness, 1000, Self.behaviors[1])
        XCTAssertEqual(spring.damping, 500, Self.behaviors[1])
        XCTAssertEqual(spring.duration, 0.5, Self.behaviors[1])
        XCTAssertEqual(spring.speed, Float(0.5 / 0.4), accuracy: 0.0001, Self.behaviors[1])
    }

    func testDistanceAndFadeFromBelow() throws {
        let view = try view("slideBottomFade@250/0.2/spring|")
        open(view)
        let layer = try XCTUnwrap(made["page"]?.view.layer)
        let slide = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CABasicAnimation, Self.behaviors[2])
        XCTAssertEqual(try point(slide.fromValue), CGPoint(x: 0, y: 250), Self.behaviors[2])
        let fade = try XCTUnwrap(layer.animation(forKey: "loom.appearOpacity") as? CABasicAnimation, Self.behaviors[2])
        XCTAssertEqual(fade.fromValue as? Float, 0, Self.behaviors[2])
    }

    func testNativeLeavesOpaqueAndIsRemovedAfterTheSlide() throws {
        let view = try view("slideRight/0.1|slideRight@200/0.1")
        open(view)
        let page = try XCTUnwrap(made["page"])
        close(view)
        XCTAssertTrue(page.view.superview === view, Self.behaviors[3])
        let layer = try XCTUnwrap(page.view.layer)
        let slide = try XCTUnwrap(layer.animation(forKey: "loom.retireSlide") as? CABasicAnimation, Self.behaviors[3])
        XCTAssertEqual(try point(slide.fromValue), .zero, Self.behaviors[3])
        XCTAssertEqual(try point(slide.toValue), CGPoint(x: 200, y: 0), Self.behaviors[3])
        XCTAssertNil(layer.animation(forKey: "loom.retire"), Self.behaviors[3])
        let deadline = Date().addingTimeInterval(5)
        while page.view.superview != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(page.view.superview, Self.behaviors[3])
        XCTAssertNil(layer.animation(forKey: "loom.retireSlide"), Self.behaviors[3])
    }

    func testDrawnViewSlidesInAndOut() throws {
        let view = try view("slideRight/0.4/spring|slideRight/0.4/spring", drawn: true)
        open(view)
        let layer = try XCTUnwrap(view.element(id: "page")?.renderObject as? LoomLayer)
        let slide = try XCTUnwrap(layer.animation(forKey: "appear") as? CASpringAnimation, Self.behaviors[4])
        XCTAssertEqual(slide.keyPath, "position", Self.behaviors[4])
        XCTAssertEqual(try point(slide.fromValue), CGPoint(x: 120, y: 0), Self.behaviors[4])
        XCTAssertNil(layer.animation(forKey: "appearOpacity"), Self.behaviors[4])
        close(view)
        let leaving = try XCTUnwrap(layer.animation(forKey: "retire") as? CASpringAnimation, Self.behaviors[4])
        XCTAssertEqual(try point(leaving.toValue), CGPoint(x: 120, y: 0), Self.behaviors[4])
        XCTAssertEqual(layer.opacity, 1, Self.behaviors[4])
        let deadline = Date().addingTimeInterval(5)
        while layer.superlayer != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(layer.superlayer, Self.behaviors[4])
    }

    func testOtherEdgesAndUnchangedKinds() throws {
        let left = try view("slideLeft/0.2|")
        open(left)
        let leftSlide = try XCTUnwrap(made["page"]?.view.layer?.animation(forKey: "loom.appear") as? CABasicAnimation, Self.behaviors[5])
        XCTAssertEqual(try point(leftSlide.fromValue), CGPoint(x: -120, y: 0), Self.behaviors[5])
        made = [:]
        let top = try view("slideTop/0.2|")
        open(top)
        let topSlide = try XCTUnwrap(made["page"]?.view.layer?.animation(forKey: "loom.appear") as? CABasicAnimation, Self.behaviors[5])
        XCTAssertEqual(try point(topSlide.fromValue), CGPoint(x: 0, y: -80), Self.behaviors[5])
        made = [:]
        let grow = try view("grow/0.2|")
        open(grow)
        let scale = try XCTUnwrap(made["page"]?.view.layer?.animation(forKey: "loom.appear") as? CABasicAnimation, Self.behaviors[5])
        XCTAssertEqual(scale.keyPath, "transform", Self.behaviors[5])
        XCTAssertNotNil(made["page"]?.view.layer?.animation(forKey: "loom.appearOpacity"), Self.behaviors[5])
    }

    func testRaisedPageSlidesOutAboveTheOtherNativesAndKeepsItsViewUntilTheSlideEnds() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state open = false
        ZStack(alignment: .topLeading) {
            Media("scene").frame(width: 300, height: 100)
            if open {
                ZStack(alignment: .topLeading) {
                    Rect().background("#000000").opacity(0.5).fillWidth().fillHeight().transition("fade/0.1/easeOut|fade/0.1/easeOut").id("dim")
                    Media("page").fillWidth().fillHeight().transition("slideRight/0.1/spring|slideRight/0.1/spring").id("page")
                }.fillWidth().fillHeight().aboveNatives()
            }
        }.frame(width: 300, height: 300)
        """), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.media = { [unowned self] e, _ in
            let m = SlideMedia()
            self.made[e.style.image] = m
            return m
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        open(view)
        let page = try XCTUnwrap(made["page"])
        let scene = try XCTUnwrap(made["scene"])
        XCTAssertTrue(page.view.superview is LoomRaisedView, Self.behaviors[6])
        XCTAssertTrue(view.subviews.firstIndex(of: scene.view)! < view.subviews.firstIndex(of: try XCTUnwrap(page.view.superview))!, Self.behaviors[6])
        XCTAssertEqual(page.view.frame.size, CGSize(width: 300, height: 300), Self.behaviors[6])
        let enter = try XCTUnwrap(page.view.layer?.animation(forKey: "loom.appear") as? CASpringAnimation, Self.behaviors[6])
        XCTAssertEqual(try point(enter.fromValue), CGPoint(x: 300, y: 0), Self.behaviors[6])
        close(view)
        XCTAssertNotNil(page.view.superview, Self.behaviors[6])
        XCTAssertNotNil(page.view.layer?.animation(forKey: "loom.retireSlide"), Self.behaviors[6])
        let deadline = Date().addingTimeInterval(5)
        while page.view.superview != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(page.view.superview, Self.behaviors[6])
    }
}
