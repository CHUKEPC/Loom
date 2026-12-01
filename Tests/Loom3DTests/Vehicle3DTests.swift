import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTools
import LoomGalleryDemos

final class Vehicle3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    static let car = """
    import g3d
    Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
        Mesh(.plane).size([200, 1, 200]).body3d(.static).id("floor")
        Mesh(.box).size([1.6, 0.5, 3]).position([0, 1, 0]).body3d(.vehicle, engine: 8, steer: 30).id("car")
        for i in range(4) key i {
            Mesh(.cylinder).size([0.7, 0.3, 0.7]).rotation([0, 0, 90]).position([i % 2 == 0 ? -0.9 : 0.9, 0.75, i < 2 ? -1.1 : 1.1]).body3d(.wheel, vehicle: "car").id("w\\(i)")
        }
    }.frame(height: 300)
    """

    func make() throws -> LoomScenePlugin {
        let doc = try LoomCompiler.compile(Vehicle3DTests.car)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .user)
        v.startSources()
        v.updateNow()
        return try XCTUnwrap(v.plugin(LoomScenePlugin.self))
    }

    func run(_ p: LoomScenePlugin, _ seconds: Double) {
        for _ in 0..<Int(seconds * 120) { p.tick(1 / 120) }
    }

    func testVehicleRestsOnSuspensionDrivesSteersAndBrakes() throws {
        let p = try make()
        run(p, 2)
        let info = try XCTUnwrap(p.query("g3d.vehicle", [.string("car")]).asRecord)
        XCTAssertEqual(info["wheels"], .int(4))
        XCTAssertEqual(info["contacts"], .int(4))
        let rest = try XCTUnwrap(p.scene.node("car")).bodyPos
        XCTAssertGreaterThan(rest.y, 0.6)
        XCTAssertLessThan(rest.y, 1.3)
        XCTAssertEqual(rest.x, 0, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("w0")).bodyPos.y, 0.35, accuracy: 0.06, "the wheel sits on the ground")
        p.perform("g3d.drive", [.string("car"), .int(1)])
        run(p, 2)
        let moved = try XCTUnwrap(p.scene.node("car")).bodyPos
        XCTAssertLessThan(moved.z, -3, "throttle drives forward along -z")
        XCTAssertEqual(moved.x, 0, accuracy: 0.3)
        p.perform("g3d.drive", [.string("car"), .int(1), .int(1)])
        run(p, 1.5)
        let turned = try XCTUnwrap(p.scene.node("car")).bodyPos
        XCTAssertGreaterThan(abs(turned.x - moved.x), 1, "steering turns the car")
        p.perform("g3d.drive", [.string("car"), .int(0), .int(0), .int(1)])
        run(p, 3)
        let speed = try XCTUnwrap(p.query("g3d.vehicle", [.string("car")]).asRecord?["speed"]?.asDouble)
        XCTAssertEqual(speed, 0, accuracy: 0.2, "brakes stop it")
        XCTAssertGreaterThan(try XCTUnwrap(p.scene.node("car")).bodyPos.y, 0.5, "still upright on its wheels")
    }

    func testGalleryVehicleAndRagdollsStayTogether() throws {
        let page = try XCTUnwrap(LoomGallery.page("physics-vehicle-ragdoll-3d"))
        let doc = try LoomCompiler.compile(page.source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 600, height: 600), trust: .user)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        XCTAssertEqual(p.physicsStats?.joints, 20)
        p.perform("g3d.drive", [.string("car"), .int(1), .double(-0.3)])
        var times: [Double] = []
        for _ in 0..<360 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            p.tick(1 / 60)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        times.sort()
        print("physics3-bench physics-vehicle-ragdoll-3d median=\(times[180]) ms p95=\(times[342]) ms")
        for id in ["bob", "ann"] {
            let head = try XCTUnwrap(p.scene.node(id + ".head")).bodyPos, torso = try XCTUnwrap(p.scene.node(id + ".torso")).bodyPos
            let shin = try XCTUnwrap(p.scene.node(id + ".shin1")).bodyPos, thigh = try XCTUnwrap(p.scene.node(id + ".thigh1")).bodyPos
            XCTAssertLessThan(simd_distance(head, torso), 0.5, id)
            XCTAssertLessThan(simd_distance(shin, thigh), 0.6, id)
            XCTAssertGreaterThan(head.y, -0.1, id)
            XCTAssertLessThan(torso.y, 1.2, "\(id) collapsed to the ground")
        }
        XCTAssertGreaterThan(abs(try XCTUnwrap(p.query("g3d.vehicle", [.string("car")]).asRecord?["speed"]?.asDouble)), 2)
    }
}
