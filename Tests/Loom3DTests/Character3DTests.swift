import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTools
import LoomGalleryDemos

final class Character3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    static let course = """
    import g3d
    Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
        Mesh(.plane).size([40, 1, 40]).body3d(.static).id("floor")
        Mesh(.box).size([2, 0.2, 4]).position([3, 0.1, 0]).body3d(.static).id("step")
        Mesh(.box).size([1, 3, 4]).position([9, 1.5, 0]).body3d(.static).id("wall")
        Mesh(.box).size([3, 0.2, 3]).position([0, 0.1, 8]).body3d(.kinematic, velocity: [1, 0, 0]).id("platform")
        Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 2, 0]).body3d(.character, step: 0.3, jump: 5).id("hero")
        Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 2, 8]).body3d(.character).id("rider")
    }.frame(height: 300)
    """

    func make() throws -> LoomScenePlugin {
        let doc = try LoomCompiler.compile(Character3DTests.course)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .user)
        v.startSources()
        v.updateNow()
        return try XCTUnwrap(v.plugin(LoomScenePlugin.self))
    }

    func run(_ p: LoomScenePlugin, _ seconds: Double) {
        for _ in 0..<Int(seconds * 120) { p.tick(1 / 120) }
    }

    func pos(_ p: LoomScenePlugin, _ id: String) -> F3 { p.scene.node(id)?.bodyPos ?? F3(repeating: .nan) }

    func testCharacterLandsStepsUpStopsAtWallsJumpsAndRides() throws {
        let p = try make()
        run(p, 1.5)
        XCTAssertEqual(p.query("g3d.grounded", [.string("hero")]), .bool(true))
        XCTAssertEqual(pos(p, "hero").y, 0.9, accuracy: 0.06)
        p.perform("g3d.walk", [.string("hero"), .int(3), .int(0)])
        run(p, 1.2)
        XCTAssertGreaterThan(pos(p, "hero").x, 2.4)
        XCTAssertEqual(pos(p, "hero").y, 1.1, accuracy: 0.08, "stepped onto the 0.2 step")
        run(p, 3)
        XCTAssertLessThan(pos(p, "hero").x, 8.5 - 0.3 + 0.05, "the wall stops it")
        XCTAssertGreaterThan(pos(p, "hero").x, 8.0)
        XCTAssertEqual(pos(p, "hero").y, 0.9, accuracy: 0.08)
        p.perform("g3d.walk", [.string("hero"), .int(0), .int(0)])
        p.perform("g3d.jump", [.string("hero")])
        run(p, 0.3)
        XCTAssertGreaterThan(pos(p, "hero").y, 1.6)
        XCTAssertEqual(p.query("g3d.grounded", [.string("hero")]), .bool(false))
        run(p, 2)
        XCTAssertEqual(p.query("g3d.grounded", [.string("hero")]), .bool(true))
        XCTAssertEqual(pos(p, "hero").y, 0.9, accuracy: 0.06)
        let rider = pos(p, "rider"), platform = pos(p, "platform")
        run(p, 1)
        XCTAssertEqual(pos(p, "rider").x - rider.x, pos(p, "platform").x - platform.x, accuracy: 0.05, "the platform carries its rider")
        XCTAssertGreaterThan(pos(p, "rider").x, 3)
        XCTAssertEqual(pos(p, "rider").y, 1.1, accuracy: 0.08)
        XCTAssertEqual(p.query("g3d.grounded", [.string("floor")]), .null)
    }

    func testGalleryCharacterPageRuns() throws {
        let page = try XCTUnwrap(LoomGallery.page("physics-character-3d"))
        let doc = try LoomCompiler.compile(page.source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 600, height: 600), trust: .user)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        p.perform("g3d.walk", [.string("hero"), .int(3), .int(0)])
        var times: [Double] = []
        for _ in 0..<240 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            p.tick(1 / 60)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        times.sort()
        print("physics3-bench physics-character-3d median=\(times[120]) ms p95=\(times[228]) ms")
        XCTAssertGreaterThan(p.scene.node("hero")?.bodyPos.x ?? 0, 3, "climbed the stairs")
    }
}
