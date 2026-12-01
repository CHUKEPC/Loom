@testable import LoomCompiler
import LoomCore
import XCTest

final class TransparentModifierLintTests: XCTestCase {
    private func warnings(_ source: String, modules: [String: String] = [:]) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, modules: modules.isEmpty ? nil : { path, _ in
            guard let text = modules[path] else { throw CompileError(message: "missing", line: 1, column: 1) }
            return LoomModuleSource(id: "/modules/" + path.dropFirst(2), text: text)
        }, warnings: { found.append($0) })
        return found.filter { $0.message.contains("dropped") }
    }

    func testModifiersOnAComponentWhoseBodyIsAnIfWarnAtTheCallSite() throws {
        let found = try warnings("""
        state on = true
        component Badge(on) {
            if on {
                Rect().frame(width: 4, height: 4)
            } else {
                Circle().frame(width: 4, height: 4)
            }
        }
        VStack {
            Badge(on: on).offset(x: 3, y: 4).frame(width: 10, height: 10).color("#ff0000ff")
        }
        """)
        XCTAssertEqual(found.count, 1, "\(found)")
        XCTAssertEqual(found.first?.line, 10)
        XCTAssertNil(found.first?.file)
        let message = try XCTUnwrap(found.first?.message)
        XCTAssertTrue(message.hasPrefix(".offset, .frame on Badge are dropped"), message)
        XCTAssertFalse(message.contains(".color"), message)
    }

    func testModifiersOnAComponentWhoseBodyIsAForLoopWarn() throws {
        let found = try warnings("""
        state items = [1, 2]
        component Dots(items) {
            for i in items {
                Circle().frame(width: 4, height: 4)
            }
        }
        HStack {
            Dots(items: items).padding(4)
        }
        """)
        XCTAssertEqual(found.count, 1, "\(found)")
        XCTAssertTrue(found[0].message.contains("a for loop"), found[0].message)
    }

    func testHitsInsideAModuleNameTheModuleFile() throws {
        let module = """
        component Inner(on) {
            if on {
                Rect().frame(width: 4, height: 4)
            }
        }

        component Outer(on) {
            ZStack {
                Inner(on: on).offset(x: 2, y: 2).id("inner")
            }
        }
        """
        let found = try warnings("""
        import "./parts.loom"
        state on = true
        VStack {
            Outer(on: on)
        }
        """, modules: ["./parts.loom": module])
        XCTAssertEqual(found.count, 1, "\(found)")
        XCTAssertEqual(found.first?.file, "/modules/parts.loom")
        XCTAssertEqual(found.first?.line, 9)
        XCTAssertTrue(found.first?.message.hasPrefix(".offset, .id on Inner are dropped") == true, "\(found)")
    }

    func testRenderedRootsFoldedConditionsAndHonouredModifiersDoNotWarn() throws {
        let found = try warnings("""
        state on = true
        component Boxed(on) {
            ZStack {
                if on {
                    Rect().frame(width: 4, height: 4)
                }
            }
        }
        component Folded(wide) {
            if wide {
                Rect().frame(width: 8, height: 4)
            } else {
                Rect().frame(width: 4, height: 4)
            }
        }
        component Label(on) {
            if on {
                Text("a")
            } else {
                Text("b")
            }
        }
        component Leaving(on) {
            if on {
                Text("c")
            }
        }
        VStack {
            Boxed(on: on).offset(x: 3, y: 4).frame(width: 10, height: 10)
            Folded(wide: true).offset(x: 3, y: 4).id("folded")
            Label(on: on).font(size: 13, weight: "medium").color("#ff0000ff").hidden(!on)
            Leaving(on: on).transition("|fade").animation(duration: 0.2, curve: "easeOut")
        }
        """)
        XCTAssertTrue(found.isEmpty, "\(found)")
    }

    func testTransitionWithAnAppearSideWarns() throws {
        let found = try warnings("""
        state on = true
        component Leaving(on) {
            if on {
                Text("c")
            }
        }
        VStack {
            Leaving(on: on).transition("fade|fade").animation(duration: 0.2, curve: "easeOut")
        }
        """)
        XCTAssertEqual(found.count, 1, "\(found)")
        XCTAssertTrue(found[0].message.hasPrefix(".transition on Leaving is dropped (.transition keeps only its exit side)"), found[0].message)
    }
}
