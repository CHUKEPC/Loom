import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class KeyedExitMoveTests: XCTestCase {
    private func view(_ source: String, structural: Double = 0) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.structuralAnimation = structural
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private let cluster = """
    state items = ["a", "b", "c"]
    HStack(spacing: 0) {
        for b in items key b {
            ZStack { Rect().frame(width: 20, height: 20).fill(.accent) }.frame(width: 40, height: 40).transition("grow|shrink").animation(duration: 0.2, curve: "easeInOut").id(b)
        }
    }
    """

    func testRemovedKeyedChildShrinksAndFadesWithoutStructuralAnimation() throws {
        let view = try view(cluster)
        let a = try layer(view, "a")
        let host = try XCTUnwrap(a.superlayer)
        view.runtime.set("items", .list([.string("b"), .string("c")]))
        view.updateNow()
        XCTAssertTrue(a.superlayer === host, "the leaving child stays until its exit finishes")
        let scale = try XCTUnwrap(a.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertEqual(scale.keyPath, "transform.scale")
        XCTAssertEqual(scale.fromValue as? CGFloat, 1)
        XCTAssertEqual(scale.toValue as? CGFloat, 0.2)
        XCTAssertEqual(scale.duration, 0.2)
        XCTAssertEqual(scale.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
        let fade = try XCTUnwrap(a.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2)
        XCTAssertEqual(a.opacity, 0)
    }

    func testRemainingKeyedChildrenMoveInsteadOfJumping() throws {
        let view = try view(cluster)
        let b = try layer(view, "b")
        let start = b.position
        view.runtime.set("items", .list([.string("b"), .string("c")]))
        view.updateNow()
        XCTAssertNotEqual(b.position, start)
        let move = try XCTUnwrap(b.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(move.duration, 0.2)
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue, start)
    }

    func testInsertedKeyedChildGrowsFromAFifth() throws {
        let view = try view(cluster)
        view.runtime.set("items", .list([.string("a"), .string("b"), .string("c"), .string("d")]))
        view.updateNow()
        let d = try layer(view, "d")
        let grow = try XCTUnwrap(d.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(grow.keyPath, "transform.scale")
        XCTAssertEqual(grow.fromValue as? CGFloat, 0.2)
        XCTAssertEqual(grow.duration, 0.2)
        XCTAssertNotNil(d.animation(forKey: "appearOpacity"))
    }

    func testSpringExitUsesTheBounceSpringOverTheGivenDuration() throws {
        let view = try view("""
        state items = ["a", "b"]
        ZStack(alignment: .topLeading) {
            for b in items key b {
                Rect().frame(width: 30, height: 30).fill(.accent).margin(leading: b == "a" ? 0 : 27).transition("springGrow|springShrink").animation(duration: 0.4, curve: "easeInOut").id(b)
            }
        }
        """)
        let a = try layer(view, "a")
        view.runtime.set("items", .list([.string("b")]))
        view.updateNow()
        let scale = try XCTUnwrap(a.animation(forKey: "retireScale") as? CASpringAnimation)
        XCTAssertEqual(scale.toValue as? CGFloat, 0.2)
        XCTAssertEqual(scale.damping, 88)
        XCTAssertEqual(Double(scale.speed) * 0.4, scale.duration, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(a.animation(forKey: "retire")).duration, 0.4)
    }

    func testPlainRemovalWithoutExitStillVanishes() throws {
        let view = try view("""
        state items = ["a", "b"]
        HStack(spacing: 0) { for b in items key b { Rect().frame(width: 20, height: 20).fill(.accent).id(b) } }
        """)
        let a = try layer(view, "a")
        view.runtime.set("items", .list([.string("b")]))
        view.updateNow()
        XCTAssertNil(a.superlayer)
        XCTAssertNil(a.animation(forKey: "retire"))
    }

    func testBounceAppearIsUnchanged() throws {
        let view = try view("""
        state show = false
        HStack(spacing: 0) { if show { Rect().frame(width: 20, height: 20).fill(.accent).transition("bounce").id("x") } }
        """)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let x = try layer(view, "x")
        let a = try XCTUnwrap(x.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertEqual(a.fromValue as? CGFloat, 0.1)
        XCTAssertEqual(a.damping, 88)
    }

    func testClusterShapedSegmentsMoveAndShrinkTheirIcon() throws {
        let view = try view("""
        state width = 128
        state items = ["a", "b", "c"]
        func segment() = width / max(1, count(items))
        HStack(spacing: 0) {
            for b, i in items key b {
                HStack(spacing: 0) {
                    ZStack {
                        for k in [b] key k { Rect().frame(width: 20, height: 20).fill(.accent).transition("grow|shrink").id("icon" + k) }
                    }.frame(width: 40, height: 40).offset(x: 4 + i * 40 - floor(i * segment())).transition("|shrink").animation(duration: 0.2, curve: "easeInOut").id("z" + b)
                    Spacer()
                }.frame(width: floor((i + 1) * segment()) - floor(i * segment()), height: 40).id(b).accessibility(b, role: "button").onTap { width = width }
            }
        }
        """)
        let za = try layer(view, "za")
        let zb = try layer(view, "zb")
        let start = zb.convert(CGPoint(x: zb.bounds.midX, y: zb.bounds.midY), to: view.layer)
        view.runtime.set("items", .list([.string("b"), .string("c")]))
        view.runtime.set("width", .double(88))
        view.updateNow()
        XCTAssertNotNil(za.animation(forKey: "retireScale"), "the leaving icon shrinks")
        XCTAssertNotNil(za.superlayer)
        let end = zb.convert(CGPoint(x: zb.bounds.midX, y: zb.bounds.midY), to: view.layer)
        XCTAssertNotEqual(start, end)
        var animated = false
        var l: CALayer? = zb
        while let x = l, x !== view.layer {
            if x.animation(forKey: "position") != nil { animated = true }
            l = x.superlayer
        }
        XCTAssertTrue(animated, "a remaining icon moves to its new place")
        view.runtime.set("items", .list([.string("b"), .string("c"), .string("d")]))
        view.updateNow()
        XCTAssertNil(try layer(view, "zd").animation(forKey: "appear"), "a new segment grows only through its icon")
        XCTAssertNotNil(try layer(view, "icond").animation(forKey: "appear"))
    }

    func testScaleSuffixSetsTheAppearAndExitScale() throws {
        let view = try view("""
        state items = ["a", "b"]
        HStack(spacing: 0) {
            for b in items key b {
                Rect().frame(width: 20, height: 20).fill(.accent).transition("springGrow@0.5|shrink@0").animation(duration: 0.3, curve: "easeOut").id(b)
            }
        }
        """)
        let a = try layer(view, "a")
        view.runtime.set("items", .list([.string("b"), .string("c")]))
        view.updateNow()
        let exit = try XCTUnwrap(a.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertEqual(exit.toValue as? CGFloat, 0)
        XCTAssertEqual(exit.duration, 0.3)
        XCTAssertEqual(exit.timingFunction, CAMediaTimingFunction(name: .easeOut))
        let appear = try XCTUnwrap(try layer(view, "c").animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertEqual(appear.fromValue as? CGFloat, 0.5)
        XCTAssertNotNil(try layer(view, "b").animation(forKey: "position"))
    }

    func testExitDurationSuffixSeparatesTheExitFromTheMove() throws {
        let view = try view("""
        state items = ["a", "b"]
        HStack(spacing: 0) {
            for b in items key b {
                ZStack { Rect().frame(width: 20, height: 20).fill(.accent) }.frame(width: 40, height: 40).transition("|shrink/0.2").animation(duration: 0.22, curve: "easeOut").id(b)
            }
        }
        """)
        let a = try layer(view, "a")
        let b = try layer(view, "b")
        view.runtime.set("items", .list([.string("b")]))
        view.updateNow()
        let scale = try XCTUnwrap(a.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertEqual(scale.duration, 0.2)
        XCTAssertEqual(scale.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
        let move = try XCTUnwrap(b.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(move.duration, 0.22, accuracy: 0.0001)
    }

    func testDriftSuffixMovesTheExitingChildSidewaysWhileItLeaves() throws {
        let view = try view("""
        state items = ["a", "b"]
        HStack(spacing: 0) {
            for b in items key b {
                Rect().frame(width: 20, height: 20).fill(.accent).transition("fade|shrink@0.01+x20").animation(duration: 0.2, curve: "easeOut").id(b)
            }
        }
        """)
        let a = try layer(view, "a")
        view.runtime.set("items", .list([.string("b")]))
        view.updateNow()
        let scale = try XCTUnwrap(a.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertEqual(scale.toValue as? CGFloat, 0.01)
        let drift = try XCTUnwrap(a.animation(forKey: "retireDrift") as? CABasicAnimation)
        XCTAssertEqual(drift.keyPath, "position")
        XCTAssertTrue(drift.isAdditive)
        XCTAssertEqual((drift.toValue as? NSValue)?.pointValue, NSPoint(x: 20, y: 0))
        XCTAssertEqual(drift.duration, 0.2)
        XCTAssertEqual(drift.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertFalse(drift.isRemovedOnCompletion)
        XCTAssertNil(Renderer.drift("shrink@0.1+blur6"))
    }
}
