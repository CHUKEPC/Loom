import AppKit
@testable import LoomCore
@testable import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class TestToolsTrialTests: XCTestCase {
    private let screen = """
    state items = [["id": 1, "t": "A", "missed": true], ["id": 2, "t": "B", "missed": false], ["id": 3, "t": "C", "missed": true], ["id": 4, "t": "D", "missed": false]]
    state moves = []
    func moved(l, from, to) {
        let rest = slice(l, 0, from) + slice(l, from + 1, count(l))
        return slice(rest, 0, to) + [l[from]] + slice(rest, to, count(rest))
    }
    func visible(l, q) = l
    on move(from, to) { items = moved(items, from, to); moves.append([from, to]) }
    ScrollView {
        List {
            for it in items key it.id {
                Text(it.t).padding(12).fillWidth().moveDisabled(it.id == 4).id("row-\\(it.id)")
            }.onMove { emit("move", from, to) }
        }
    }.grow()
    """

    private func folder(tests: String, mock: String? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-trial-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try screen.write(to: url.appendingPathComponent("r.loom"), atomically: true, encoding: .utf8)
        try tests.write(to: url.appendingPathComponent("r.test.loom"), atomically: true, encoding: .utf8)
        if let mock { try mock.write(to: url.appendingPathComponent("r.mock.json"), atomically: true, encoding: .utf8) }
        return url
    }

    private func results(_ tests: String) throws -> [String: String?] {
        let url = try folder(tests: tests)
        let report = try LoomDeveloperTools().test(url.appendingPathComponent("r.loom"))
        return Dictionary(uniqueKeysWithValues: report.tests.map { ($0.name, $0.error) })
    }

    func testMoveDrivesOnMoveWithTheRowsFinalIndex() throws {
        let found = try results("""
        test "down" {
            move("row-1", to: 2)
            expect(state("items")[2].id == 1 && state("items")[0].id == 2 && state("items")[1].id == 3)
            expect(state("moves")[0] == [0, 2])
            expect(element("row-1").frame.y > element("row-3").frame.y)
        }
        test "up" {
            move("row-3", to: 0)
            expect(state("items")[0].id == 3)
        }
        test "out of range" { move("row-1", to: 9) }
        test "fixed" { move("row-4", to: 0) }
        test "no loop" { move("nothing", to: 0) }
        test "form" { move("row-1") }
        """)
        XCTAssertEqual(found["down"], .some(nil))
        XCTAssertEqual(found["up"], .some(nil))
        XCTAssertEqual(found["out of range"] ?? nil, "cannot move #row-1: index 9 is outside 0…2, where its row can move")
        XCTAssertEqual(found["fixed"] ?? nil, "cannot move #row-4: its row cannot move (.moveDisabled)")
        XCTAssertEqual(found["no loop"]??.hasPrefix("cannot move #nothing: no element has this id"), true)
        XCTAssertEqual(found["form"] ?? nil, "move takes a row id and its new index: move(\"row-id\", to: 2)")
    }

    func testTestExpressionsNameWhatTheyCanHold() throws {
        let found = try results("""
        test "document function" {
            expect(count(visible(state("items"), "cat")) == 2)
        }
        test "unknown" {
            expect(shownCount() == 3)
        }
        test "each op" {
            expect(count(filter(state("items"), "missed")) == 2)
        }
        test "lambda" {
            expect(count(where(state("items"), x => x.missed, true)) == 2)
        }
        test "where" {
            expect(count(where(state("items"), "missed", true)) == 2)
        }
        """)
        XCTAssertEqual(found["document function"]??.hasPrefix("unknown function visible in a test. A test expression holds literals"), true, "\(String(describing: found["document function"]))")
        XCTAssertEqual(found["unknown"]??.hasPrefix("unknown function shownCount in a test."), true)
        XCTAssertEqual(found["each op"]??.hasPrefix("8:18: filter takes a lambda (x => …), which a test expression cannot hold; count matching records with count(where(list, \"field\", value))"), true, "\(String(describing: found["each op"]))")
        XCTAssertEqual(found["lambda"]??.hasPrefix("11:40: a test expression cannot hold a lambda"), true, "\(String(describing: found["lambda"]))")
        XCTAssertEqual(found["where"], .some(nil))
        for (_, error) in found { XCTAssertFalse(error?.contains("positional arguments") ?? false) }
    }

    func testUnknownTestCommandsAndScenarioActionsListTheCommands() throws {
        let found = try results("test \"drag\" { drag(\"row-1\") }\n")
        XCTAssertEqual(found["drag"] ?? nil, "unknown test command drag; commands: scenario, set, tap, select, menu, type, focus, key, scroll, swipe, move, handle, advance, expect, expectEvent, expectCall")
        let url = try folder(tests: "test \"t\" { expect(true) }\n", mock: """
        {"scenarios": {"moved": {"actions": [{"move": ["row-2", 2]}, {"focus": "row-1"}, {"key": "down"}, {"expect": true}]},
                       "bad": {"actions": [{"handle": "move", "args": [1, 2]}]}}}
        """)
        let check = LoomDeveloperCommand(currentDirectory: url).run(["check", "r.mock.json"])
        XCTAssertTrue(check.message.contains("bad: each scenario action is one command, such as {\"tap\": \"id\"}, {\"key\": \"down\"} or {\"handle\": {\"name\": \"move\", \"args\": [2, 5]}}; actions: advance, expect, expectCall, expectEvent, focus, handle, key, menu, move, scroll, select, set, swipe, tap, type"), check.message)
        try "{\"scenarios\": {\"moved\": {\"actions\": [{\"move\": [\"row-2\", 2]}, {\"key\": \"down\"}, {\"expect\": true}]}}}".write(to: url.appendingPathComponent("r.mock.json"), atomically: true, encoding: .utf8)
        let tree = try LoomDeveloperTools().tree(url.appendingPathComponent("r.loom"), scenario: "moved")
        let rows = tree.compactMap { $0["id"] as? String }.filter { $0.hasPrefix("row-") }
        XCTAssertEqual(rows, ["row-1", "row-3", "row-2", "row-4"])
    }

    func testDocsLookupFindsHandlersTestCommandsAndConcepts() throws {
        let expectations: [(String, String)] = [
            ("scroll.to", "lists topic"), ("scroll.to", "`scroll.to("), ("binding", "state topic, Bindings"), ("binding", "$slot"),
            ("keyboard", "input topic"), ("focus", "input topic, Focus"), ("on key", "input topic, on key"),
            ("handle", "`handle(\"name\""), ("expect", "testing topic"), ("move", "`move(\"row-id\", to: 2)`"),
        ]
        for (query, needle) in expectations {
            let text = try XCTUnwrap(LoomDocs.lookup(query), query)
            XCTAssertTrue(text.contains(needle), "\(query): \(text.prefix(300))")
        }
        XCTAssertTrue(try XCTUnwrap(LoomDocs.lookup("on key")).hasPrefix("input topic"))
        XCTAssertTrue(try XCTUnwrap(LoomDocs.lookup("handle")).hasPrefix("testing topic"))
        XCTAssertNil(LoomDocs.lookup("NoSuchSymbol"))
    }
}
