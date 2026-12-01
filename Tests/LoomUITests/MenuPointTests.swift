import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class MenuPointTests: XCTestCase {
    func make(_ source: String, width: CGFloat = 400, height: CGFloat = 600) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.updateNow()
        return view
    }

    func slot(_ view: LoomView, _ name: String) -> Value {
        view.runtime.value(of: name) ?? .null
    }

    func field(_ view: LoomView, _ name: String, _ key: String) -> Double? {
        guard case let .record(r) = slot(view, name) else { return nil }
        return r[key]?.asDouble
    }

    func testMenuReceivesThePointer() throws {
        let view = try make("""
        state at = [0, 0, 0, 0]
        state x = 7
        state hits = 0
        VStack(spacing: 0) {
            Rect().frame(height: 100).fillWidth()
            Rect().frame(height: 60).fillWidth().onMenu { at = [x, y, rootX, rootY] }.id("row")
            Rect().frame(height: 60).fillWidth().onMenu { hits += 1 }.id("plain")
        }
        """)
        let row = try XCTUnwrap(view.element(id: "row"))
        XCTAssertTrue(row.style.menuPoint)
        XCTAssertFalse(try XCTUnwrap(view.element(id: "plain")).style.menuPoint)
        XCTAssertTrue(view.automationMenu(row, at: CGPoint(x: 30, y: 12)))
        view.updateNow()
        let frame = view.absoluteFrame(row)
        XCTAssertEqual(slot(view, "at"), .list([.int(7), .double(12), .double(Double(frame.minX + 30)), .double(Double(frame.minY + 12))]))
        XCTAssertTrue(view.automationMenu(try XCTUnwrap(view.element(id: "plain"))))
        view.updateNow()
        XCTAssertEqual(slot(view, "hits").asInt, 1)
    }

    func testMenuPointKeepsBytecodeOfPlainMenus() throws {
        let plain = try LoomCompiler.compile("""
        state n = 0
        Text("a").onMenu { let k = n + 1; n = k }
        """)
        let pointer = try LoomCompiler.compile("""
        state n = 0
        Text("a").onMenu { let k = n + 1; n = k + rootX }
        """)
        XCTAssertFalse(plain.nodes.contains { $0.prop(.menuPoint) != nil })
        XCTAssertTrue(pointer.nodes.contains { $0.prop(.menuPoint) != nil })
    }
}
