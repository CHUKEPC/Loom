import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class CustomPhysics3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    func make(_ source: String, trust: LoomTrust = .user) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        v.startSources()
        v.updateNow()
        return (v, try XCTUnwrap(v.plugin(LoomScenePlugin.self)))
    }

    func num(_ v: LoomView, _ name: String) -> Double { v.runtime.value(of: name)?.asDouble ?? .nan }

    func testVectorModule() throws {
        let doc = """
        import g3d
        import v from "loom:vec3"
        state a = v.len(v.cross([1, 0, 0], [0, 1, 0]))
        state b = v.qrotate(v.qaxis([0, 1, 0], 1.5707963267948966), [1, 0, 0])[2]
        state c = v.curve([[0, 0], [1, 10], [2, 0]], 1.5)
        state d = v.slerp([0, 0, 0, 1], v.qaxis([0, 1, 0], 1), 0.5)[1]
        state e = v.asin(0.5)
        Scene3D(tickHz: 60) { Mesh(.box) }.frame(height: 100)
        """
        let (v, _) = try make(doc)
        XCTAssertEqual(num(v, "a"), 1, accuracy: 1e-9)
        XCTAssertEqual(num(v, "b"), -1, accuracy: 1e-6)
        XCTAssertEqual(num(v, "c"), 5, accuracy: 1e-9)
        XCTAssertEqual(num(v, "d"), sin(0.25), accuracy: 1e-6)
        XCTAssertEqual(num(v, "e"), Double.pi / 6, accuracy: 1e-9)
    }

    static let custom = """
    import g3d
    state info = ["mass": 0]
    state touching = 0
    state near = []
    state lift = true
    on fixedTick(dt) {
        let b = g3d.body("pod")
        if lift { g3d.force("pod", [0, 9.81 * b.mass, 0]) }
        info = b
        touching = count(g3d.contacts("box"))
        near = g3d.overlap([4, 0.8, 0], 0.1)
    }
    Scene3D(tickHz: 60) {
        Mesh(.plane).size([40, 1, 40]).body3d(.static).id("floor")
        Mesh(.sphere).size(0.5).position([0, 3, 0]).body3d(.custom, mass: 2).id("pod")
        Mesh(.box).size(1).position([4, 0.5, 0]).body3d(.custom, mass: 5, inertia: [1, 1, 1]).id("box")
    }.frame(height: 300)
    """

    func testCustomBodyForcesQueriesAndContacts() throws {
        let (v, p) = try make(CustomPhysics3DTests.custom)
        for _ in 0..<120 { p.tick(1 / 60) }
        let info = try XCTUnwrap(v.runtime.value(of: "info")?.asRecord)
        XCTAssertEqual(info["mass"]?.asDouble ?? 0, 2, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("pod")).bodyPos.y, 3, accuracy: 0.02, "a force equal to its weight holds it up")
        XCTAssertEqual(num(v, "touching"), 1)
        XCTAssertEqual(v.runtime.value(of: "near"), .list([.string("box")]))
        p.perform("g3d.setSpin", [.string("box"), .list([.int(0), .int(2), .int(0)])])
        XCTAssertEqual(p.query("g3d.body", [.string("box")]).asRecord?["spin"]?.asList?[1].asDouble ?? 0, 2, accuracy: 1e-4)
        p.perform("g3d.orient", [.string("pod"), .list([.int(0), .double(0.7071068), .int(0), .double(0.7071068)])])
        let fwd = try XCTUnwrap(p.query("g3d.body", [.string("pod")]).asRecord?["forward"]?.asList)
        XCTAssertEqual(fwd[0].asDouble ?? 0, -1, accuracy: 1e-4)
        v.runtime.set("lift", .bool(false))
        for _ in 0..<120 { p.tick(1 / 60) }
        XCTAssertLessThan(try XCTUnwrap(p.scene.node("pod")).bodyPos.y, 1)
    }

    func testTickBudgetFreezesRunawayLogic() throws {
        let doc = """
        import g3d
        state n = 0
        state diag = ""
        on fixedTick(dt) { n += sum(map(range(2000), i => sin(i))) * 0 + 1 }
        on budget3d(message) { diag = message }
        Scene3D(tickHz: 60, tickBudget: 0.00001) {
            Mesh(.plane).size([10, 1, 10]).body3d(.static)
            Mesh(.box).position([0, 2, 0]).body3d(.custom).id("b")
        }.frame(height: 200)
        """
        let (v, p) = try make(doc, trust: .untrusted)
        for _ in 0..<90 { p.tick(1 / 60) }
        let frozenAt = num(v, "n")
        XCTAssertLessThanOrEqual(frozenAt, 40)
        XCTAssertEqual(p.query("g3d.tickBudget", []).asRecord?["frozen"], .bool(true))
        XCTAssertTrue(v.runtime.value(of: "diag")?.asString?.contains("budget") ?? false)
        for _ in 0..<30 { p.tick(1 / 60) }
        XCTAssertEqual(num(v, "n"), frozenAt, "frozen logic never runs again")
        XCTAssertLessThan(try XCTUnwrap(p.scene.node("b")).bodyPos.y, 1, "physics keeps running")
    }
}
