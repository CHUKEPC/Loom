import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NestedCullingTests: XCTestCase {
    func makeView(_ source: String, height: CGFloat = 600) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: height))
        view.updateNow()
        return view
    }

    func pumpIdle(_ view: LoomView) {
        for _ in 0..<20 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
    }

    func texts(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden { return }
            if e.kind == .text { out.append(e) }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return out
    }

    func shown(_ e: Element) -> Bool {
        guard let l = e.renderObject as? CALayer, l.superlayer != nil else { return false }
        var x: CALayer? = l
        while let y = x {
            if y.isHidden { return false }
            x = y.superlayer
        }
        return true
    }

    func assertVisibleTextsShown(_ view: LoomView, drawnOffset: CGFloat = 0, file: StaticString = #filePath, line: UInt = #line) -> (shown: Int, culled: Int) {
        let scroll = view.firstScroll()!
        let viewport = view.absoluteFrame(scroll)
        var visible = 0, culled = 0
        for t in texts(view) {
            let f = view.absoluteFrame(t).offsetBy(dx: 0, dy: drawnOffset)
            if f.intersects(viewport) {
                visible += 1
                XCTAssertTrue(shown(t), "\(t.style.text) at \(f) is visible in \(viewport) but has no layer", file: file, line: line)
            } else if t.renderObject == nil {
                culled += 1
            }
        }
        XCTAssertGreaterThan(visible, 5, file: file, line: line)
        return (visible, culled)
    }

    let grid = """
    ScrollView {
        VStack(spacing: 0) {
            Text("Header").font(size: 13)
            Grid(columns: 4) {
                for i in range(800) {
                    HStack(spacing: 4) {
                        Circle().frame(width: 8, height: 8).fill(.accent)
                        Text("Item \\(i)").font(size: 11)
                    }.padding(2).background(.surface).cornerRadius(4)
                }
            }
        }.padding(4)
    }.fillHeight()
    """

    func testNestedGridCellsAreCulledAndVisibleOnesStayComplete() throws {
        let view = try makeView(grid)
        let first = assertVisibleTextsShown(view)
        XCTAssertGreaterThan(first.culled, 500, "cells far below the viewport get no layers")
        let scroll = view.firstScroll()!
        for step in [37.0, 400, 400, 1200, -900, 2500, -2400, 4000, -100, -6000] {
            view.scroll(scroll, by: CGFloat(step))
            _ = assertVisibleTextsShown(view)
            pumpIdle(view)
            _ = assertVisibleTextsShown(view)
        }
        XCTAssertLessThan(view.metrics.liveLayers, 900, "far cells are released again")
    }

    func testMovedContainerRevealsCulledRowsWithoutScrolling() throws {
        let source = """
        state top = 0
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: top)
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        for i in range(300) { Text("Row \\(i)").frame(height: 20) }
                    }.background(.surface)
                }.background(.secondary)
                Spacer().frame(height: 3000 - top)
            }
        }.fillHeight()
        """
        let view = try makeView(source)
        let scroll = view.firstScroll()!
        view.scroll(scroll, by: 3000)
        pumpIdle(view)
        _ = assertVisibleTextsShown(view)
        view.runtime.set("top", .int(1500))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, 3000)
        _ = assertVisibleTextsShown(view)
        view.runtime.set("top", .int(2900))
        view.updateNow()
        _ = assertVisibleTextsShown(view)
        pumpIdle(view)
        _ = assertVisibleTextsShown(view)
    }

    func testContainerGainingATransformCreatesItsCulledChildren() throws {
        let source = """
        state shift = 0
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    for i in range(300) { Text("Row \\(i)").frame(height: 20) }
                }.background(.surface).offset(y: shift)
            }
        }.fillHeight()
        """
        let view = try makeView(source)
        XCTAssertGreaterThan(assertVisibleTextsShown(view).culled, 200)
        view.runtime.set("shift", .int(-3000))
        view.updateNow()
        _ = assertVisibleTextsShown(view, drawnOffset: -3000)
        XCTAssertTrue(texts(view).allSatisfy(shown), "a transformed container keeps every child")
    }

    func testAncestorGainingATransformCreatesCulledGrandchildren() throws {
        let source = """
        state shift = 0
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        for i in range(300) { Text("Row \\(i)").frame(height: 20) }
                    }.background(.surface)
                }.background(.secondary).offset(y: shift)
            }
        }.fillHeight()
        """
        let view = try makeView(source)
        XCTAssertGreaterThan(assertVisibleTextsShown(view).culled, 200)
        view.runtime.set("shift", .int(-3000))
        view.updateNow()
        _ = assertVisibleTextsShown(view, drawnOffset: -3000)
        XCTAssertTrue(texts(view).allSatisfy(shown))
    }

    func testGrowingTheViewportCreatesCulledRows() throws {
        let view = try makeView(grid)
        _ = assertVisibleTextsShown(view)
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 2400)
        view.updateNow()
        _ = assertVisibleTextsShown(view)
    }

    func testTextFieldsAndTheirContainersAreNeverCulled() throws {
        let source = """
        state name = ""
        ScrollView {
            VStack(spacing: 0) {
                for i in range(200) {
                    VStack(spacing: 0) { Text("Field \\(i)"); TextField(text: $name) }.padding(4)
                }
            }
        }.fillHeight()
        """
        let view = try makeView(source)
        var fields = 0
        view.runtime.root.forEachDescendant { d in if d.kind == .textField { fields += 1 } }
        XCTAssertEqual(fields, 200)
        XCTAssertEqual(view.renderer.controls.values.filter { $0.kind == .textField }.count, 200)
    }

    func testSelectedTextIsNotCulled() throws {
        let view = try makeView(grid)
        let target = texts(view).first { $0.style.text == "Item 3" }!
        view.setTextSelection(target, NSRange(location: 0, length: 4))
        let scroll = view.firstScroll()!
        view.scroll(scroll, by: 4000)
        pumpIdle(view)
        XCTAssertNotNil(target.renderObject, "the element holding the selection keeps its layer")
        let far = texts(view).first { $0.style.text == "Item 5" }!
        XCTAssertNil(far.renderObject)
    }

    func testARowWhoseChildGainsATransformAfterItWasJudgedPlainIsCreated() throws {
        let source = """
        state moved = -1
        ScrollView {
            VStack(spacing: 0) {
                for i in range(300) {
                    VStack(spacing: 0) { Text("Row \\(i)").frame(height: 20).offset(x: moved == i ? 4 : 0) }.id("row\\(i)")
                }
            }
        }.fillHeight()
        """
        let view = try makeView(source)
        let scroll = view.firstScroll()!
        view.scroll(scroll, by: 37)
        pumpIdle(view)
        let row = try XCTUnwrap(view.element(id: "row250"))
        XCTAssertNil(row.children.first?.renderObject, "far rows are culled once judged plain")
        XCTAssertEqual(row.cullPlain & 1, 1, "the verdict is cached")
        view.runtime.set("moved", .int(250))
        view.updateNow()
        XCTAssertEqual(row.cullPlain & 1, 0, "a style change below the row drops its cached verdict and the row is judged again")
        view.scroll(scroll, by: 37)
        pumpIdle(view)
        XCTAssertNotNil(row.children.first?.renderObject, "a row holding a transformed view is never culled")
    }
}
