import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class FieldDependencyTests: XCTestCase {
    private let source = """
    state data = ["rows": [], "separator": "separator", "width": 380]
    state other = 0

    func ink(kind) = kind + "." + data.separator

    VStack(spacing: 0) {
        for r in data.rows key r.id {
            ZStack(alignment: .topLeading) {
                Text(r.value).frame(width: 300, height: r.height).id("text:" + r.id)
                Rect().background(data.separator).frame(width: max(0, data.width - 28), height: 1).id("line:" + r.id)
                Text(ink(r.id)).id("ink:" + r.id)
            }.frame(height: r.height).fillWidth()
        }
        Text("\\(other)").id("other")
    }.fillWidth()
    """

    private func record(_ count: Int, changed: Int = -1, value: String = "changed", width: Double = 380, separator: String = "separator") -> Value {
        let rows: [Value] = (0..<count).map { i in
            .record(["id": .string("r\(i)"), "value": .string(i == changed ? value : "row \(i)"), "height": .double(i == changed ? 70 : 50)])
        }
        return .record(["rows": .list(rows), "separator": .string(separator), "width": .double(width)])
    }

    private func runtime(_ count: Int) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let rt = LoomRuntime(document: doc, initialState: ["data": record(count)])
        _ = rt.flush()
        return rt
    }

    private func element(_ rt: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        rt.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testOneRowChangeEvaluatesIndependentlyOfRowCount() throws {
        var costs: [Int] = []
        for count in [4, 40, 400] {
            let rt = try runtime(count)
            let before = rt.stats.evaluations
            rt.set("data", record(count, changed: count / 2))
            _ = rt.flush()
            costs.append(rt.stats.evaluations - before)
            XCTAssertEqual(element(rt, "text:r\(count / 2)")?.style.text, "changed")
            XCTAssertEqual(element(rt, "text:r0")?.style.text, "row 0")
        }
        XCTAssertLessThanOrEqual(costs[2] - costs[0], 400, "an unchanged row costs at most its key evaluation, not its slot readers (\(costs))")
        XCTAssertLessThan(costs[2], costs[0] + 2 * 396, "\(costs)")
    }

    func testRealizedRowsRegisterSelectorsWithTheirOwnLocals() throws {
        let doc = try LoomCompiler.compile("""
        state selected = "a"
        state ink = "accent"
        List {
            for name in ["a", "b", "c"] key name {
                Rect().id(name).hidden(selected == name).background(ink)
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        let list = try XCTUnwrap(rt.lazyForEaches.first)
        let a = try XCTUnwrap(rt.realize(list, row: 0)?.children.first)
        let b = try XCTUnwrap(rt.realize(list, row: 1)?.children.first)
        XCTAssertTrue(a.style.hidden)
        XCTAssertFalse(b.style.hidden)
        XCTAssertTrue(a.mayPaint && b.mayPaint)
        rt.set("selected", .string("b"))
        _ = rt.flush()
        XCTAssertFalse(a.style.hidden)
        XCTAssertTrue(b.style.hidden)
        let c = try XCTUnwrap(rt.realize(list, row: 2)?.children.first)
        XCTAssertFalse(c.style.hidden)
        rt.set("selected", .string("c"))
        _ = rt.flush()
        XCTAssertFalse(b.style.hidden)
        XCTAssertTrue(c.style.hidden)
    }

    func testUnchangedFieldsSkipTheirReaders() throws {
        let rt = try runtime(40)
        let before = rt.stats.evaluations
        rt.set("data", record(40, width: 300))
        _ = rt.flush()
        let widthOnly = rt.stats.evaluations - before
        XCTAssertEqual(widthOnly, 40, "only the 40 separators read data.width; the rows list and the separator colour readers stay")
        XCTAssertEqual(element(rt, "line:r7")?.style.width, 272)
        XCTAssertEqual(element(rt, "ink:r7")?.style.text, "r7.separator")
    }

    func testFieldsReadThroughFunctionsUpdate() throws {
        let rt = try runtime(4)
        rt.set("data", record(4, separator: "border"))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "ink:r2")?.style.text, "r2.border")
        XCTAssertEqual(element(rt, "line:r2")?.style.width, 352)
    }

    func testFieldsMergeAcrossSetsBeforeAFlush() throws {
        let rt = try runtime(4)
        rt.set("data", record(4, width: 200))
        rt.set("data", record(4, changed: 1, width: 200, separator: "border"))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "line:r0")?.style.width, 172)
        XCTAssertEqual(element(rt, "ink:r0")?.style.text, "r0.border")
        XCTAssertEqual(element(rt, "text:r1")?.style.text, "changed")
    }

    func testWholeSlotReplacementStillUpdates() throws {
        let rt = try runtime(4)
        rt.set("data", .record(["rows": .list([]), "width": .double(100)]))
        _ = rt.flush()
        XCTAssertNil(element(rt, "line:r0"))
        rt.set("data", record(2, separator: "x"))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "ink:r1")?.style.text, "r1.x")
        XCTAssertFalse(rt.set(slot: try XCTUnwrap(rt.document.slot(named: "data")), record(2, separator: "x")), "an equal record is no change")
    }

    func testOtherSlotsAreUnaffected() throws {
        let rt = try runtime(40)
        let before = rt.stats.evaluations
        rt.set("other", .int(5))
        _ = rt.flush()
        XCTAssertEqual(rt.stats.evaluations - before, 1)
        XCTAssertEqual(element(rt, "other")?.style.text, "5")
    }

    private let letSource = """
    state model = ["title": "a", "subtitle": "b", "count": 1]

    func caption(v) = "n=" + v

    VStack {
        let title = model.title
        let caption = caption(model.subtitle)
        let both = model.title + "/" + model.subtitle
        Text(title).id("title")
        Text(caption).id("caption")
        Text(both).id("both")
        Text("\\(model.count)").id("count")
    }
    """

    private func letRuntime() throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(letSource).encoded())
        let rt = LoomRuntime(document: doc)
        _ = rt.flush()
        return rt
    }

    func testLetBindingsSkipUnchangedFields() throws {
        let rt = try letRuntime()
        var before = rt.stats.evaluations
        rt.set("model", .record(["title": .string("a"), "subtitle": .string("b"), "count": .int(2)]))
        _ = rt.flush()
        XCTAssertEqual(rt.stats.evaluations - before, 1, "only the count text reads model.count; the let bindings read other fields")
        XCTAssertEqual(element(rt, "count")?.style.text, "2")
        before = rt.stats.evaluations
        rt.set("model", .record(["title": .string("A"), "subtitle": .string("b"), "count": .int(2)]))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "title")?.style.text, "A")
        XCTAssertEqual(element(rt, "both")?.style.text, "A/b")
        XCTAssertEqual(element(rt, "caption")?.style.text, "n=b")
        rt.set("model", .record(["title": .string("A"), "subtitle": .string("c"), "count": .int(2)]))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "caption")?.style.text, "n=c", "a field read through a function updates its let")
        XCTAssertEqual(element(rt, "both")?.style.text, "A/c")
        XCTAssertEqual(element(rt, "title")?.style.text, "A")
    }

    func testLetBindingsFollowFieldsMergedBeforeAFlush() throws {
        let rt = try letRuntime()
        rt.set("model", .record(["title": .string("x"), "subtitle": .string("b"), "count": .int(1)]))
        rt.set("model", .record(["title": .string("x"), "subtitle": .string("y"), "count": .int(1)]))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "title")?.style.text, "x")
        XCTAssertEqual(element(rt, "caption")?.style.text, "n=y")
        rt.set("model", .record(["title": .string("z")]))
        _ = rt.flush()
        XCTAssertEqual(element(rt, "title")?.style.text, "z")
        XCTAssertEqual(element(rt, "both")?.style.text, "z/")
    }
}
