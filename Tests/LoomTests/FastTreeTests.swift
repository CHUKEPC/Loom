import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class FastTreeTests: XCTestCase {
    static let expressions = [
        "(phase + i) % 3 == 0 ? 1 : 0.4",
        "\"\\(tick + i) s\"",
        "\"\\(it.name) — \\(it.status) \\(n + it.id * 2)\"",
        "it.online ? (it.id > 3 ? \"a\" : \"b\") : \"\\(it.name)!\"",
        "!(it.online) ? -it.id : -(n * 2.5)",
        "s + \" \" + t",
        "it.tags.count > 1 ? it.tags.first : it.missing ?? \"none\"",
        "rec.inner.value * 2 + (flag ? 1 : 0)",
        "t.count == 0 ? \"empty\" : t",
        "n / 0 == 0 ? n % 0 : -n",
        "flag && it.online || !flag ? \"\\(phase)\\(tick)\\(s)\\(t)\" : \"x\"",
        "list.count > 2 ? list.last : list.first",
        "upper(it.name ?? \"x\")",
        "count(list) > 2 ? lower(\"\\(s)A\") : str(n)",
        "\"\\(count(items)) of \\(max(n, phase)) \\(fixed(n, 2))\"",
        "l10n(\"Key.\\(phase)\")",
        "join(list, \", \") + \" / \" + padStart(str(tick), 4, \"0\")",
        "(tick * 9223372036854775807 + 1) % (phase - 2) == 0 ? -flag : !n",
        "it.id * 2.5 - (flag ? tick : n) / 3 >= 1 ? it.id % 0 : (t ?? 4) * 2",
        "(flag + 1) * (phase > 2 ? 1.5 : 2) - -tick",
        "rec.inner.value + it.id * (phase % 2 == 0 ? 1 : -1) + (it.missing ?? 0)",
        "\"\\(phase * 3 % 4)/\\(it.id + n) \\(!flag)\"",
        "rec.inner == it.id ? s.count : rec.missing ?? t.count",
        "s.count > 40 && rec.inner != nil ? -s.count : list.count * 2",
        "rec.num + it.id * (rec.flag ? 1 : -1) + (rec.missing ?? 0)",
    ]

    func values() -> [(slots: [String: Value], item: Value)] {
        let item: (Int) -> Value = { k in
            .record(["id": .int(k), "name": .string("Name \(k)"), "status": .string(k % 2 == 0 ? "online" : "away"), "online": .bool(k % 2 == 0), "tags": .list(k > 1 ? [.string("t\(k)"), .int(k)] : [])])
        }
        var out: [(slots: [String: Value], item: Value)] = []
        for k in 0..<6 {
            out.append((["phase": .int(k), "tick": .int(k * 7 - 3), "n": k == 4 ? .double(2.5) : .int(k), "s": .string(String(repeating: "ab", count: k * 40)), "t": k == 3 ? .null : .string("t\(k)"), "flag": .bool(k % 3 == 0), "rec": .record(["inner": .record(["value": .int(k)]), "num": k == 2 ? .double(1.5) : .int(k * 3), "flag": .bool(k % 2 == 0)]), "list": .list((0..<k).map { .int($0) })], k == 5 ? .string("plain") : item(k)))
        }
        return out
    }

    func testTreesEvaluateLikeTheInterpreterWithTheSameSteps() throws {
        let body = FastTreeTests.expressions.map { "Text(\($0))" }.joined(separator: "\n        ")
        let doc = try LoomCompiler.compile("""
        state phase = 0
        state tick = 0
        state n = 1
        state s = ""
        state t = ""
        state flag = false
        state rec = ["inner": ["value": 1], "num": 0, "flag": false]
        state list = []
        state items = []
        VStack {
            for it, i in items {
                \(body)
            }
        }
        """)
        var trees = 0
        for (k, ex) in doc.exprs.enumerated() {
            guard case .none = ex.fast, let tree = FastTree.build(ex.code) else { continue }
            trees += 1
            for (slots, item) in values() {
                let s = doc.state.map { slots[$0.name] ?? $0.initial }
                let locals: [Value] = [item, .int(k)]
                var a = 0, b = 0
                let x = VM.interpret(ex, s, locals, DefaultEnvironment(strings: ["Key.2": "two"]), doc.exprs, 0, &a, VMStack.current)
                let y = tree.eval(s, locals, DefaultEnvironment(strings: ["Key.2": "two"]), &b)
                XCTAssertEqual(x, y, "expr \(k): \(ex.code)")
                XCTAssertEqual(a, b, "steps of expr \(k): \(ex.code)")
            }
        }
        XCTAssertGreaterThanOrEqual(trees, 15)
    }

    func testTreeStopsAtTheStepLimitLikeTheInterpreter() throws {
        let doc = try LoomCompiler.compile("""
        state s = ""
        Text(s.count + s.count + s.count + s.count > 0 ? "a" : "b")
        Text(s.count > 0 ? "\\(s)\\(s)\\(s)\\(s)" + s : "")
        """)
        var limited = 0
        let big = Value.string(String(repeating: "x", count: 900_000))
        for ex in doc.exprs {
            guard case .none = ex.fast, let tree = FastTree.build(ex.code) else { continue }
            var a = 0, b = 0
            let x = VM.interpret(ex, [big], [], nil, doc.exprs, 0, &a, VMStack.current)
            let y = tree.eval([big], [], nil, &b)
            XCTAssertEqual(x, y)
            XCTAssertEqual(a, b)
            if a > VM.stepLimit { limited += 1 }
        }
        XCTAssertGreaterThanOrEqual(limited, 1)
    }

    func testCallsAndUnknownShapesStayInTheInterpreter() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        Text(items.map(x => x + 1).count > 0 ? "y" : "n")
        Text("\\(items[0])")
        """)
        var checked = 0
        for ex in doc.exprs where ex.calls || ex.code.contains(where: { if case .index = $0 { return true } else { return false } }) {
            XCTAssertNil(FastTree.build(ex.code))
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 2)
    }

    func testRuntimeUsesTreesAfterWarmUpAndKeepsResults() throws {
        let doc = try LoomCompiler.compile("""
        state phase = 0
        VStack(spacing: 2) {
            for i in range(400) {
                Text("\\((phase + i) % 3 == 0 ? "on" : "off") \\(i)")
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        for p in 1...12 {
            rt.set("phase", .int(p))
            _ = rt.flush()
            let fresh = LoomRuntime(document: doc, initialState: ["phase": .int(p)])
            var a: [String] = [], b: [String] = []
            rt.root.forEachDescendant { if $0.kind == .text { a.append($0.style.text) } }
            fresh.root.forEachDescendant { if $0.kind == .text { b.append($0.style.text) } }
            XCTAssertEqual(a, b, "phase \(p)")
        }
    }

    func testIntegerFastPathMatchesTheGeneralOperators() {
        let edge = [0, 1, -1, 2, 3, -3, 7, -7, Int.max, Int.min, Int.max - 1, Int.min + 1, (1 << 53) + 1, (1 << 53), -(1 << 53) - 1, 1 << 62]
        let ops: [BinaryOp] = [.add, .sub, .mul, .div, .mod, .eq, .ne, .lt, .le, .gt, .ge, .and, .or, .coalesce]
        for op in ops {
            for x in edge {
                for y in edge {
                    XCTAssertEqual(VM.binary(op, .int(x), .int(y)), VM.mixed(op, .int(x), .int(y)), "\(op) \(x) \(y)")
                }
            }
        }
    }
}
