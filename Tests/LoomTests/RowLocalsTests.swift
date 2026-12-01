import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RowLocalsTests: XCTestCase {
    func texts(_ e: Element, _ out: inout [String]) {
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { texts(c, &out) }
    }

    func texts(_ e: Element) -> [String] {
        var out: [String] = []
        texts(e, &out)
        return out
    }

    func shape(_ e: Element, _ out: inout [String]) {
        out.append("\(e.kind) \(e.style.text) \(e.style.hidden) [\(Array(e.locals).map { "\($0)" }.joined(separator: ","))]")
        for c in e.children { shape(c, &out) }
    }

    func shape(_ e: Element) -> [String] {
        var out: [String] = []
        shape(e, &out)
        return out
    }

    func record(_ id: Int, _ name: String, _ on: Bool = true, _ tags: [String] = []) -> Value {
        .record(["id": .int(id), "name": .string(name), "on": .bool(on), "tags": .list(tags.map { .string($0) })])
    }

    func descendants(_ e: Element, _ body: (Element) -> Void) {
        for c in e.children {
            body(c)
            descendants(c, body)
        }
    }

    func testAChangedRowItemReachesEveryDescendant() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        state suffix = "!"
        VStack {
            for it in items key it.id {
                VStack {
                    HStack {
                        Text(it.name)
                        if it.on { Text("on \\(it.name)") } else { Text("off \\(it.name)") }
                    }
                    let label = it.name + suffix
                    Text(label)
                    Group { Text("\\(it.id): \\(label)") }
                }
            }
        }
        """)
        let rt = LoomRuntime(document: doc, initialState: ["items": .list([record(1, "a"), record(2, "b")])])
        let fe = try XCTUnwrap(rt.root.children.first)
        XCTAssertEqual(fe.kind, .forEach)
        let rows = fe.children
        let changes: [[Value]] = [
            [record(1, "a2", false), record(2, "b")],
            [record(1, "a2", false), record(2, "b3", true)],
            [record(1, "a4", true), record(2, "b5", false)],
        ]
        for (step, items) in changes.enumerated() {
            rt.set("items", .list(items))
            _ = rt.flush()
            XCTAssertTrue(fe.children.elementsEqual(rows, by: ===), "step \(step): keyed rows kept")
            for (i, row) in fe.children.enumerated() {
                let itemSlot = row.locals.count - 2
                XCTAssertEqual(row.locals[itemSlot], items[i], "step \(step)")
                descendants(row) { d in
                    XCTAssertEqual(d.locals[itemSlot], items[i], "step \(step): \(d.kind)")
                    XCTAssertEqual(d.locals[itemSlot + 1], .int(i), "step \(step): \(d.kind)")
                }
            }
            let fresh = LoomRuntime(document: doc, initialState: ["items": .list(items)])
            XCTAssertEqual(texts(rt.root), texts(fresh.root), "step \(step)")
            XCTAssertEqual(shape(rt.root), shape(fresh.root), "step \(step)")
        }
    }

    func testButtonAndLambdaKeepTheirOwnRowAfterAReorder() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        state picked = -1
        state seen = ""
        VStack {
            for it in items key it.id {
                HStack {
                    Text(join(map(it.tags, t => "\\(it.name):\\(t)"), ","))
                    Button(it.name) { picked = it.id; seen = join(map(it.tags, t => it.name + t), ",") }
                }
            }
        }
        """)
        var items = [record(1, "a", true, ["x", "y"]), record(2, "b", true, ["z"]), record(3, "c", true, [])]
        let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)])
        let fe = try XCTUnwrap(rt.root.children.first)
        XCTAssertEqual(fe.kind, .forEach)
        func button(_ id: Int) throws -> Element {
            let row = try XCTUnwrap(fe.children.first { r in
                if case let .record(rec) = r.locals[r.locals.count - 2] { return rec["id"] == .int(id) }
                return false
            })
            var found: Element?
            descendants(row) { d in if d.style.onTap != nil { found = d } }
            return try XCTUnwrap(found)
        }
        let before = try (1...3).map { try button($0) }
        let orders: [[Int]] = [[2, 0, 1], [1, 2, 0], [0, 1, 2], [2, 1, 0]]
        for (step, order) in orders.enumerated() {
            items = order.map { items[$0] }
            rt.set("items", .list(items))
            _ = rt.flush()
            for id in 1...3 {
                let b = try button(id)
                XCTAssertTrue(b === before[id - 1], "step \(step): the button element is kept")
                rt.perform(action: try XCTUnwrap(b.style.onTap), on: b)
                _ = rt.flush()
                XCTAssertEqual(rt.value(of: "picked"), .int(id), "step \(step)")
                let rec = items.first { if case let .record(r) = $0 { return r["id"] == .int(id) }; return false }
                guard case let .record(r)? = rec, case let .list(tags)? = r["tags"], case let .string(name)? = r["name"] else { return XCTFail() }
                XCTAssertEqual(rt.value(of: "seen"), .string(tags.map { name + ($0.asString ?? "") }.joined(separator: ",")), "step \(step)")
            }
            let fresh = LoomRuntime(document: doc, initialState: ["items": .list(items)])
            XCTAssertEqual(texts(rt.root), texts(fresh.root), "step \(step)")
        }
    }

    func testNestedForInsideForSeesItsOuterRow() throws {
        let doc = try LoomCompiler.compile("""
        state groups = []
        state mark = "*"
        VStack {
            for g in groups key g.id {
                VStack {
                    Text("group \\(g.name)")
                    for t, j in g.tags {
                        let full = g.name + "/" + t + mark
                        HStack {
                            Text(full)
                            Text("\\(g.id).\\(j)")
                        }
                    }
                }
            }
        }
        """)
        let states: [([Value], String)] = [
            ([record(1, "a", true, ["x", "y"]), record(2, "b", true, ["z"])], "*"),
            ([record(1, "A", true, ["x", "y"]), record(2, "b", true, ["z"])], "*"),
            ([record(1, "A", true, ["x", "y"]), record(2, "b", true, ["z"])], "#"),
            ([record(2, "b", true, ["z", "w"]), record(1, "A", true, ["y"])], "#"),
            ([record(2, "bb", true, ["q", "w"]), record(1, "A", true, ["y"]), record(3, "c", true, ["k"])], "!"),
            ([record(3, "c", true, [])], "!"),
        ]
        let rt = LoomRuntime(document: doc, initialState: ["groups": .list(states[0].0), "mark": .string(states[0].1)])
        for (step, (groups, mark)) in states.enumerated() {
            rt.set("groups", .list(groups))
            rt.set("mark", .string(mark))
            _ = rt.flush()
            let fresh = LoomRuntime(document: doc, initialState: ["groups": .list(groups), "mark": .string(mark)])
            XCTAssertEqual(texts(rt.root), texts(fresh.root), "step \(step)")
            XCTAssertEqual(shape(rt.root), shape(fresh.root), "step \(step)")
            let outer = try XCTUnwrap(rt.root.children.first)
            for row in outer.children {
                let n = row.locals.count
                descendants(row) { d in
                    XCTAssertTrue(d.locals.count >= n)
                    XCTAssertTrue(d.locals.prefix(n).elementsEqual(row.locals), "step \(step): \(d.kind)")
                }
            }
        }
    }

    func testLazyRowsUnrealizedAndRealizedAgainSeeTheirItems() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        state tick = 0
        ScrollView {
            List {
                for it in items key it.id {
                    VStack {
                        Text(it.name)
                        let x = "\\(it.id)-\\(tick)"
                        Text(x)
                    }
                }
            }
        }
        """)
        var items = (0..<30).map { record($0, "n\($0)") }
        let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)])
        let fe = try XCTUnwrap(rt.lazyForEaches.first)
        for i in 0..<8 { rt.realize(fe, row: i) }
        _ = rt.flush()
        func check(_ step: Int) throws {
            for (i, r) in (fe.lazyRows ?? []).enumerated() {
                guard let row = r else { continue }
                guard case let .record(rec) = items[i], case let .string(name)? = rec["name"] else { return XCTFail() }
                let tick = rt.value(of: "tick")?.asInt ?? 0
                XCTAssertEqual(texts(row), [name, "\(rec["id"]?.asInt ?? -1)-\(tick)"], "step \(step) row \(i)")
                XCTAssertEqual(row.locals.last, .int(i), "step \(step) row \(i)")
                descendants(row) { d in XCTAssertTrue(d.locals.prefix(row.locals.count).elementsEqual(row.locals), "step \(step) row \(i)") }
            }
        }
        for step in 1...8 {
            rt.unrealize(fe, row: step % 8)
            switch step % 4 {
            case 0: items.swapAt(step % 8, (step + 3) % 8)
            case 1: items[step % 8] = record(100 + step, "new\(step)")
            case 2: items.insert(record(200 + step, "ins\(step)"), at: 2)
            default: items[(step + 1) % 8] = record({ if case let .record(r) = items[(step + 1) % 8] { return r["id"]?.asInt ?? 0 }; return 0 }(), "renamed\(step)")
            }
            rt.set("items", .list(items))
            rt.set("tick", .int(step))
            rt.realize(fe, row: step % 8)
            _ = rt.flush()
            try check(step)
            for i in 0..<8 where fe.lazyRows?[i] == nil { rt.realize(fe, row: i) }
            _ = rt.flush()
            try check(step)
        }
    }

    static let randomSource = """
    state groups = []
    state mark = "*"
    state show = true
    VStack {
        for g in groups key g.id {
            VStack {
                let head = g.name + mark
                Text(head)
                if g.on && show { Text("on \\(g.id)") }
                for t, j in g.tags {
                    HStack {
                        Text("\\(head) \\(t) \\(j)")
                        let deep = t + g.name
                        Text(join(map(g.tags, u => deep + u), ","))
                    }
                }
                Button(g.name) { mark = g.name }
            }
        }
        for g in groups {
            Text("\\(g.name)\\(mark)")
        }
    }
    """

    func testRandomRowLocalUpdatesMatchAFreshRuntime() throws {
        let doc = try LoomCompiler.compile(RowLocalsTests.randomSource)
        var rng = RowLocalsRNG(seed: 0x5eed)
        let names = ["a", "b", "c", "d", "e"]
        let tagPool = ["x", "y", "z"]
        func randomGroup(_ id: Int) -> Value {
            record(id, names[Int(rng.next() % 5)], rng.next() % 2 == 0, (0..<Int(rng.next() % 3)).map { _ in tagPool[Int(rng.next() % 3)] })
        }
        var groups: [Value] = (0..<4).map { randomGroup($0) }
        var mark = "*", show = true
        let rt = LoomRuntime(document: doc, initialState: ["groups": .list(groups)])
        for step in 0..<300 {
            switch rng.next() % 7 {
            case 0: groups.shuffle(using: &rng)
            case 1: if !groups.isEmpty { groups.remove(at: Int(rng.next() % UInt64(groups.count))) }
            case 2: groups.insert(randomGroup(Int(rng.next() % 9)), at: groups.isEmpty ? 0 : Int(rng.next() % UInt64(groups.count + 1)))
            case 3:
                if !groups.isEmpty {
                    let i = Int(rng.next() % UInt64(groups.count))
                    if case let .record(r) = groups[i] { groups[i] = randomGroup(r["id"]?.asInt ?? 0) }
                }
            case 4: mark = ["*", "#", "!"][Int(rng.next() % 3)]
            case 5: show.toggle()
            default:
                let buttons = collect(rt.root) { $0.style.onTap != nil }
                if !buttons.isEmpty {
                    let b = buttons[Int(rng.next() % UInt64(buttons.count))]
                    rt.perform(action: try XCTUnwrap(b.style.onTap), on: b)
                    mark = rt.value(of: "mark")?.asString ?? mark
                }
            }
            rt.set("groups", .list(groups))
            rt.set("mark", .string(mark))
            rt.set("show", .bool(show))
            _ = rt.flush()
            let fresh = LoomRuntime(document: doc, initialState: ["groups": .list(groups), "mark": .string(mark), "show": .bool(show)])
            XCTAssertEqual(shape(rt.root), shape(fresh.root), "step \(step)")
            if shape(rt.root) != shape(fresh.root) { break }
        }
    }

    func collect(_ e: Element, _ pick: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        if pick(e) { out.append(e) }
        for c in e.children { out += collect(c, pick) }
        return out
    }

    func testRowScopeIsSharedByItsDescendants() throws {
        let doc = try LoomCompiler.compile("""
        state items = [1, 2]
        VStack {
            for x in items {
                HStack {
                    Text("\\(x)")
                    let y = x * 2
                    Text("\\(y)")
                }
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        let fe = try XCTUnwrap(rt.root.children.first)
        for row in fe.children {
            let h = try XCTUnwrap(row.children.first)
            XCTAssertTrue(h.scope === row.scope)
            XCTAssertTrue(h.children[0].scope === row.scope)
            let bind = h.children[1]
            XCTAssertEqual(bind.kind, .bind)
            XCTAssertFalse(bind.scope === row.scope)
            XCTAssertTrue(bind.children[0].scope === bind.scope)
        }
        XCTAssertLessThanOrEqual(class_getInstanceSize(Element.self), 600)
    }
}

struct RowLocalsRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
