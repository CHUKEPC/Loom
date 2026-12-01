import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ExpressionLanguageTests: XCTestCase {
    func texts(_ e: Element) -> [String] {
        var out: [String] = []
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { out += texts(c) }
        return out
    }

    func elements(_ e: Element, _ kind: NodeKind) -> [Element] {
        var out: [Element] = []
        if e.kind == kind { out.append(e) }
        for c in e.children { out += elements(c, kind) }
        return out
    }

    func tap(_ rt: LoomRuntime, _ id: String) throws {
        var found: Element?
        func visit(_ e: Element) { if e.style.id == id { found = e }; e.children.forEach(visit) }
        visit(rt.root)
        let e = try XCTUnwrap(found, "no element \(id)")
        rt.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = rt.flush()
    }

    func roundTrip(_ doc: Document) throws -> Document {
        let back = try Document(data: doc.encoded())
        XCTAssertEqual(back, doc)
        return back
    }

    func testViewLetIsEvaluatedOnceAndShared() throws {
        let doc = try LoomCompiler.compile("""
        state m = 2
        state pick = 0
        VStack {
            let lead = m * 100 + 7
            let twice = lead * 2
            for c in range(3) key c {
                let k = lead + c
                Text("\\(k)/\\(twice)").background(k == pick ? .accent : .clear)
            }
        }
        """)
        let rt = LoomRuntime(document: try roundTrip(doc))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["207/414", "208/414", "209/414"])
        XCTAssertEqual(elements(rt.root, .bind).count, 4)
        let leadUses = doc.exprs.filter { $0.code.contains(.push(.int(100))) }
        XCTAssertEqual(leadUses.count, 1)

        let before = rt.stats.evaluations
        rt.set("pick", .int(208))
        _ = rt.flush()
        XCTAssertLessThanOrEqual(rt.stats.evaluations - before, 3)

        rt.set("m", .int(3))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["307/614", "308/614", "309/614"])
    }

    func testPureFuncLetsLiveInFrameSlots() throws {
        let doc = try LoomCompiler.compile("""
        state n = 3
        func spread(x: int, k: int) -> [int] {
            let a = x * 2
            let b = a + k
            let a2 = b - 1
            return map(range(x), i => i + a + b + a2)
        }
        func fact(x: int) -> int {
            let below = x - 1
            let rest = x <= 1 ? 1 : fact(below)
            return x * rest
        }
        VStack { Text("\\(spread(n, 10))|\\(fact(n + 2))") }
        """)
        XCTAssertTrue(doc.exprs.contains { $0.code.first == .frame(5) })
        XCTAssertTrue(doc.exprs.contains { $0.code.first == .frame(3) })
        let rt = LoomRuntime(document: try roundTrip(doc))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["[37, 38, 39]|120"])
        rt.set("n", .int(1))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["[25]|6"])
    }

    func testConstantLetFoldsAway() throws {
        let doc = try LoomCompiler.compile("""
        state x = 1
        component Cell(w) {
            let half = w / 2
            let label = "w\\(half)"
            Text(label).frame(width: half)
        }
        VStack { Cell(w: 40).id("cell") }
        """)
        XCTAssertFalse(doc.nodes.contains { $0.kind == .bind })
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["w20"])
        var cell: Element?
        func visit(_ e: Element) { if e.style.id == "cell" { cell = e }; e.children.forEach(visit) }
        visit(rt.root)
        XCTAssertEqual(cell?.kind, .text)
    }

    func testModifiersOnAComponentLandBelowItsLets() throws {
        let doc = try LoomCompiler.compile("""
        state n = 3
        component Badge(v) {
            let s = v * 2
            Text("\\(s)")
        }
        VStack { Badge(v: n).id("badge") }
        """)
        let rt = LoomRuntime(document: doc)
        var badge: Element?
        func visit(_ e: Element) { if e.style.id == "badge" { badge = e }; e.children.forEach(visit) }
        visit(rt.root)
        XCTAssertEqual(badge?.kind, .text)
        XCTAssertEqual(badge?.style.text, "6")
        XCTAssertEqual(badge?.parent?.kind, .bind)
    }

    func testLetsInsideRowsFollowReorderedItems() throws {
        let doc = try LoomCompiler.compile("""
        state items = [["id": 1, "n": 10], ["id": 2, "n": 20]]
        VStack {
            for it in items key it.id {
                let doubled = it.n * 2
                Text("\\(it.id):\\(doubled)")
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["1:20", "2:40"])
        rt.set("items", .list([.record(["id": 2, "n": 21]), .record(["id": 1, "n": 10]), .record(["id": 3, "n": 5])]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["2:42", "1:20", "3:10"])
    }

    func testNestedRowsSeeTheirOuterItemChange() throws {
        let doc = try LoomCompiler.compile("""
        state items = [["id": 1, "x": "a"]]
        VStack {
            for it in items key it.id {
                for b in range(2) key b { Text("\\(it.x)\\(b)") }
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["a0", "a1"])
        rt.set("items", .list([.record(["id": 1, "x": "z"])]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["z0", "z1"])
    }

    func testLetInsideConditionalBranch() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        state v = 4
        VStack {
            if on {
                let sq = v * v
                Text("sq \\(sq)")
            } else {
                Text("off")
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["off"])
        rt.set("on", .bool(true))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["sq 16"])
        rt.set("v", .int(5))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["sq 25"])
    }

    func testActionLocals() throws {
        let doc = try LoomCompiler.compile("""
        state total = 0
        state log = ""
        on add(a, b) {
            let s = a + b
            var t = s * 10
            if s > 2 {
                let bonus = 1
                t += bonus
            }
            t = t + 1
            total = t
        }
        VStack {
            Text("go").id("go").onTap {
                var n = 2
                n *= 3
                if n > 5 { let w = "big"; log = w + str(n) } else { log = "small" }
                emit("add", n, 1)
            }
        }
        """)
        let rt = LoomRuntime(document: try roundTrip(doc))
        try tap(rt, "go")
        XCTAssertEqual(rt.value(of: "log"), .string("big6"))
        XCTAssertEqual(rt.value(of: "total"), .int(72))
    }

    func testAssigningALetIsACompileError() {
        XCTAssertThrowsError(try LoomCompiler.compile("""
        state x = 0
        Text("a").onTap { let y = 1; y = 2 }
        """))
    }

    func testTopLevelLetIsStillState() throws {
        let doc = try LoomCompiler.compile("""
        let count = 3
        Text("\\(count)")
        """)
        XCTAssertEqual(doc.state.map(\.name), ["count"])
    }

    func testUserFunctionsAreCompiledOnceAndCalled() throws {
        let doc = try LoomCompiler.compile("""
        state y = 2026
        state m = 1
        state names = ["Jan", "Feb", "Mar"]
        func leap(y) = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        func days(y, m) = [31, leap(y) ? 29 : 28, 31][m]
        func label(m) { return names[m] + "!" }
        func fact(n) = n <= 1 ? 1 : n * fact(n - 1)
        VStack {
            Text("\\(label(m)) \\(days(y, m))")
            Text("\\(fact(5)) \\(days(2024, 1))")
        }
        """)
        let calls = doc.exprs.flatMap(\.code).filter { if case .apply = $0 { return true } else { return false } }
        XCTAssertGreaterThan(calls.count, 0)
        let rt = LoomRuntime(document: try roundTrip(doc))
        XCTAssertEqual(texts(rt.root), ["Feb! 28", "120 29"])
        rt.set("y", .int(2028))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["Feb! 29", "120 29"])
        rt.set("names", .list(["a", "b", "c"]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["b! 29", "120 29"])
    }

    func testConstantCallsFoldAtCompileTime() throws {
        let doc = try LoomCompiler.compile("""
        func sq(x) = x * x
        state area = sq(12)
        Text("\\(sq(3))").frame(width: sq(4))
        """)
        XCTAssertEqual(doc.state.first?.initial, .int(144))
        XCTAssertFalse(doc.nodes.flatMap(\.props).contains { if case .expr = $0.value { return true } else { return false } })
    }

    func testFunctionErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("func sum(a) = a\nText(\"\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("func f(a) = a\nText(\"\\(f(1, 2))\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("func f(a) = a\nfunc f(b) = b\nText(\"\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("func f(a) = zzz\nText(\"\")"))
    }

    func testRunawayCallsStopAtTheLimits() throws {
        let doc = try LoomCompiler.compile("""
        state n = 1000000
        state s = "abcdefgh"
        func forever(n) = forever(n + 1)
        func grow(s, n) = n == 0 ? s : grow(s + s, n - 1)
        func wide(n) = n == 0 ? 1 : wide(n - 1) + wide(n - 1)
        VStack {
            Text("[\\(forever(n))]")
            Text("[\\(count(grow(s, 31)))]")
            Text("[\\(wide(30))]")
            Text("[\\(count(grow(s, 3)))]")
        }
        """)
        let start = Date()
        let rt = LoomRuntime(document: doc)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(texts(rt.root), ["[]", "[0]", "", "[64]"])
    }

    func testMalformedCallsInBinariesAreRejectedOrHarmless() throws {
        var doc = Document(state: [StateSlot(name: "x", initial: 1)], exprs: [Expr(code: [.slot(0), .apply(0, 1)])], nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])])
        XCTAssertTrue(doc.exprs[0].deps.contains(0))
        let rt = LoomRuntime(document: try Document(data: doc.encoded()))
        XCTAssertEqual(rt.root.style.text, "")
        doc.exprs = [Expr(code: [.apply(7, 0)])]
        var bytes = [UInt8](doc.encoded())
        XCTAssertThrowsError(try Document(data: Data(bytes)))
        bytes.removeAll()
    }

    func testCollectionLambdas() throws {
        let doc = try LoomCompiler.compile("""
        state lines = [["name": "b", "price": 2, "q": 3], ["name": "a", "price": 5, "q": 0], ["name": "c", "price": 1.5, "q": 2]]
        state limit = 1
        VStack {
            Text(str(sum(lines, l => l.price * l.q)))
            Text(join(map(filter(lines, l => l.q > limit), l => l.name), ","))
            Text(join(map(sortBy(lines, l => l.price), "name"), ""))
            Text("\\(any(lines, l => l.q == 0)) \\(all(lines, l => l.price > 1)) \\(count(lines, l => l.q > 0))")
            Text("\\(first(lines, l => l.price > 1.8).name) \\(findIndex(lines, l => l.name == "c")) \\(findIndex(lines, l => false))")
            Text("\\(minBy(lines, l => l.price).name) \\(maxBy(lines, l => l.price).name)")
            Text(str(reduce(lines, 100, (acc, l) => acc - l.q)))
            Text(join(map(lines, (l, i) => "\\(i)\\(l.name)"), " "))
            Text(join(lines.map(l => l.q * 2), "+"))
            Text(str(map([1, 2, 3], x => x * 10)))
            Text(join(map(keys(["x": 1, "y": 2]), k => upper(k)), ""))
            Text(join(map(["x": 1, "y": 2], e => "\\(e.key)=\\(e.value)"), ","))
        }
        """)
        let rt = LoomRuntime(document: try roundTrip(doc))
        XCTAssertEqual(texts(rt.root), ["9", "b,c", "cba", "true true 2", "b 2 -1", "c a", "95", "0b 1a 2c", "6+0+4", "[10, 20, 30]", "XY", "x=1,y=2"])
        rt.set("limit", .int(2))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root)[1], "b")
    }

    func testLambdasCaptureRowLocalsAndReactToThem() throws {
        let doc = try LoomCompiler.compile("""
        state groups = [["id": 1, "min": 2], ["id": 2, "min": 5]]
        state values = [1, 3, 6, 9]
        VStack {
            for g in groups key g.id {
                let over = filter(values, v => v >= g.min)
                Text("\\(g.id): \\(join(over, ","))")
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["1: 3,6,9", "2: 6,9"])
        rt.set("groups", .list([.record(["id": 1, "min": 7]), .record(["id": 2, "min": 5])]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1: 9", "2: 6,9"])
        rt.set("values", .list([5, 8]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1: 8", "2: 5,8"])
    }

    func testConstantLambdasFold() throws {
        let doc = try LoomCompiler.compile("""
        state squares = map(range(5), x => x * x)
        Text(str(sum(range(4), x => x * 2)))
        """)
        XCTAssertEqual(doc.state.first?.initial, .list([0, 1, 4, 9, 16]))
        XCTAssertEqual(doc.nodes.first?.prop(.text), .constant("12"))
    }

    func testIndexAssignment() throws {
        let doc = try LoomCompiler.compile("""
        state cells = ["", "", ""]
        state counts = ["a": 1]
        Text("go").id("go").onTap { cells[1] = "X"; cells[9] = "Y"; counts["b"] = 2; counts["a"] = counts["a"] + 1 }
        """)
        let rt = LoomRuntime(document: try roundTrip(doc))
        try tap(rt, "go")
        XCTAssertEqual(rt.value(of: "cells"), .list(["", "X", ""]))
        XCTAssertEqual(rt.value(of: "counts"), .record(["a": 2, "b": 2]))
    }

    func testLambdaErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("Text(str(x => x))"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(str(map([1], (a, b, c) => a)))"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(str(map([1])))"))
        XCTAssertThrowsError(try LoomCompiler.compile("func map(x) = x\nText(\"\")"))
    }

    func testRunawayLambdasStopAtTheLimits() throws {
        let doc = try LoomCompiler.compile("""
        state n = 100000
        VStack {
            Text("[\\(count(map(range(n), x => range(n))))]")
            Text("[\\(reduce(range(64), "ab", (acc, x) => acc + acc))]")
            Text("[\\(sum(range(n), x => sum(range(n), y => 1)))]")
            Text("[\\(sum(range(100), x => x))]")
        }
        """)
        let start = Date()
        let rt = LoomRuntime(document: doc)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(texts(rt.root), ["", "[]", "", "[4950]"])
    }

    func testStringAndMathBuiltins() throws {
        let doc = try LoomCompiler.compile("""
        state s = "héllo world"
        state seed = 7
        VStack {
            Text(substring(s, 1, 5) + "|" + substring(s, 6) + "|" + s.substring(20))
            Text(padStart(str(7), 3, "0") + " " + padEnd("ab", 5, "-.") + "|" + padStart("long", 2))
            Text("\\(fixed(sin(0), 1)) \\(fixed(cos(0), 1)) \\(pow(2, 10)) \\(pow(2, 0.5) > 1.41) \\(sqrt(16)) \\(sqrt(-1) == nil) \\(fixed(atan2(1, 1) * 4, 4))")
            Text("\\(random(seed) == random(seed)) \\(random(seed) != random(seed + 1)) \\(random(seed) >= 0 && random(seed) < 1) \\(all(range(200), i => random(i, 6) >= 0 && random(i, 6) < 6))")
        }
        """)
        let rt = LoomRuntime(document: doc)
        XCTAssertEqual(texts(rt.root), ["éllo|world|", "007 ab-.-|long", "0.0 1.0 1024 true 4 true 3.1416", "true true true true"])
        XCTAssertEqual(VM.eval(Expr(code: [.push("x"), .push(.int(VM.stringLimit * 4)), .call(.padStart, 2)]), slots: [], locals: [], env: nil).text.utf8.count, VM.stringLimit)
    }

    func testOldBinariesStillDecode() throws {
        let doc = try LoomCompiler.compile("""
        state x = 1
        VStack { Text("\\(x)").onTap { x += 1 } }
        """)
        XCTAssertFalse(doc.nodes.contains { $0.kind == .bind })
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        XCTAssertEqual(doc.encoded()[4], 4)
    }
}
