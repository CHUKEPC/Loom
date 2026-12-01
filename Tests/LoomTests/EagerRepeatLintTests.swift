import LoomCompiler
import LoomCore
import XCTest

final class EagerRepeatLintTests: XCTestCase {
    func testWarningUsesTheRenderedListParent() throws {
        let source = """
        state items = []
        state visible = true
        component Rows(items) {
            for row in items { Text(row) }
        }
        VStack {
            List { if visible { Rows(items: items) } }
            HList { Rows(items: items) }
            List { VStack { Rows(items: items) } }
            for row in [1, 2] { Text(row) }
            for row in slice(items, 0, 5) { Text(row) }
        }
        """
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile(source, warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warnings.first?.line, 4)
        XCTAssertEqual(warnings.first?.message.hasPrefix("This for loop builds every row at once and its collection has no compile-time bound."), true)
        XCTAssertEqual(warnings.first?.message.contains("slice(items, 0, 50)"), true)
    }

    func testUserCodeIsToldThatABareListDoesNotScroll() throws {
        let source = """
        state items = []
        VStack {
            List { for row in items key row { Text(row) } }.grow()
            ScrollView { List { for row in items key row { Text(row) } } }.grow()
            ScrollView { VStack { List { for row in items key row { Text(row) } } } }.grow()
        }
        """
        var user: [CompileError] = []
        _ = try LoomCompiler.compile(source, trust: .user, warnings: { user.append($0) })
        let unscrolled = user.filter { $0.message.hasPrefix("This List doesn't scroll by itself") }
        XCTAssertEqual(unscrolled.map(\.line), [3])
        XCTAssertEqual(unscrolled.first?.strict, false)
        var app: [CompileError] = []
        _ = try LoomCompiler.compile(source, warnings: { app.append($0) })
        XCTAssertTrue(app.allSatisfy { !$0.message.hasPrefix("This List doesn't scroll by itself") })
    }

    func testATopLevelLetListThatNoActionWritesIsBounded() throws {
        func warnings(_ source: String) throws -> [Int] {
            var found: [CompileError] = []
            _ = try LoomCompiler.compile(source, warnings: { found.append($0) })
            return found.filter { $0.message.hasPrefix("This for loop builds every row at once") }.map(\.line)
        }
        XCTAssertEqual(try warnings("let names = [\"All\", \"Missed\", \"Outgoing\"]\nVStack { for n in names { Text(n) } }"), [])
        XCTAssertEqual(try warnings("let names = [\"All\"]\nVStack { for n in names { Text(n) }\n Button(\"x\") { names.append(\"y\") } }"), [2])
        XCTAssertEqual(try warnings("let names = [\"All\"]\non add() { names = names + [\"z\"] }\nVStack { for n in names { Text(n) } }"), [3])
        XCTAssertEqual(try warnings("let names = [\"All\"]\nstate t = nil\nVStack { for n in names { Text(n) }\n Button(\"x\") { names = after(1) { emit(\"done\") } } }"), [3])
        XCTAssertEqual(try warnings("state names = [\"All\"]\nVStack { for n in names { Text(n) } }"), [2])
        XCTAssertEqual(try warnings("let names = []\nVStack { for n in names { Text(n) } }"), [])
    }

    func testWarningIdentifiesTheModuleFile() throws {
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile("""
        import "./rows.loom"
        state items = []
        VStack { Rows(items: items) }
        """, modules: { _, _ in
            LoomModuleSource(id: "/modules/rows.loom", text: "component Rows(items) { for row in items { Text(row) } }")
        }, warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warnings.first?.file, "/modules/rows.loom")
        XCTAssertEqual(warnings.first?.line, 1)
    }
}
