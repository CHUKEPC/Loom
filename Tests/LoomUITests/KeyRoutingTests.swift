import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class KeyRoutingTests: XCTestCase {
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

    let keys = """
    state log = []
    state index = 0
    VStack { Text("\\(index)").id("index") }
    on key(name, mods) { log.append(count(mods) > 0 ? name + "+" + mods[0] : name); if name == "right" { index += 1 } }
    """

    func testKeysReachTheDocument() throws {
        let view = try make(keys)
        view.routesKeys = true
        for name in ["right", "left", "escape", "pageup", "pagedown", "home", "end", "shift+up", "cmd+down"] {
            XCTAssertTrue(view.automationKey(name), name)
        }
        view.updateNow()
        XCTAssertEqual(slot(view, "log"), .list(["right", "left", "escape", "pageUp", "pageDown", "home", "end", "up+shift", "down+cmd"].map { .string($0) }))
        XCTAssertEqual(slot(view, "index").asInt, 1)
    }

    func testKeysStayWithTheHostUnlessItTurnsRoutingOn() throws {
        let view = try make(keys)
        XCTAssertFalse(view.routesKeys)
        XCTAssertTrue(view.automationKey("right"))
        view.updateNow()
        XCTAssertEqual(slot(view, "index").asInt, 0)
    }

    func testFocusedSliderKeepsArrows() throws {
        let view = try make("""
        state v = 0.5
        state log = []
        VStack { Slider(value: $v).frame(width: 200).id("slider") }
        on key(name) { log.append(name) }
        """)
        view.routesKeys = true
        view.focus(try XCTUnwrap(view.element(id: "slider")))
        XCTAssertTrue(view.automationKey("right"))
        XCTAssertTrue(view.automationKey("up"))
        view.updateNow()
        XCTAssertEqual(slot(view, "log"), .list([.string("up")]))
        XCTAssertGreaterThan(slot(view, "v").asDouble ?? 0, 0.5)
    }
}
