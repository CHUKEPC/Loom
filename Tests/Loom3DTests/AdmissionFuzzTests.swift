import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import Loom3DPhysics
import LoomCompiler
import LoomCore

struct Scene3DFuzzRandom {
    var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x2545_F491_4F6C_DD1D }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound) + 1
        return range.lowerBound + Int(next() % span)
    }

    mutating func chance(_ percent: Int) -> Bool { int(0...99) < percent }

    static let doubles: [Double] = [0, -0.0, 1e-300, 1e-7, 1e6, -1e6, 1e9, 1e12, 1e18, 9.3e18, -9.3e18, 1e38, 3.5e38, 1e300, -1e300,
                                    .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .infinity, -.infinity, .nan]

    mutating func double() -> Double {
        if chance(60) { return Double(next() % 200_001) / 1000 - 100 }
        return Scene3DFuzzRandom.doubles[int(0...(Scene3DFuzzRandom.doubles.count - 1))]
    }

    mutating func value(names: [String]) -> Value {
        switch int(0...9) {
        case 0...4: return .double(double())
        case 5: return .int(chance(50) ? int(-10...10) : Int(truncatingIfNeeded: next()))
        case 6: return .string(chance(80) ? names[int(0...(names.count - 1))] : "missing")
        case 7: return .list((0..<int(0...4)).map { _ in .double(double()) })
        case 8: return .bool(chance(50))
        default: return .null
        }
    }
}

final class Scene3DAdmissionFuzzTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    static let document = """
    import g3d
    state px = 0.0
    state py = 3.0
    state size = 1.0
    state wide = 20.0
    state level = 0.0
    state count = 2
    state shown = true
    voxels crate(palette: ["w": "#c8874a", "d": "#8a5a2e"], size: [2, 2, 2], data: \"\"\"
    wd
    dw
    dw
    wd
    \"\"\")
    Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
        Light(.ambient, intensity: 0.5)
        Mesh(.plane).size([wide, 1, wide]).body3d(.static).id("floor")
        Terrain(size: [32, 32], height: .flat(level)).position([40, 0, 0]).body3d().id("land")
        if shown {
            Mesh(.sphere).size(size).position([px, py, 0]).body3d(.dynamic, restitution: 0.2).id("ball")
            Mesh(.box).size([size, size * 2, size]).position([px + 2, py, 1]).body3d(.dynamic, shape: .hull).joint3d(to: "ball", kind: .hinge, motor: 90).id("crate")
            Voxels("crate").position([py, px, 0]).body3d(.dynamic).id("vox")
        }
        Mesh(.cylinder).size([1, size, 1]).position([0, 1, px]).body3d(.kinematic, shape: .capsule).id("pillar")
        Panel3D(.texture, width: size) {
            Text("hi").padding(8).frame(width: 120)
        }.position([0, 2, 0]).id("card")
    }.frame(width: 400, height: 300)
    """

    func testDocumentUpdates() throws {
        let doc = try LoomCompiler.compile(Self.document)
        var r = Scene3DFuzzRandom(3)
        var cases = 0
        let names = ["floor", "land", "ball", "crate", "vox", "pillar", "card"]
        let keys = ["px", "py", "size", "wide", "level"]
        for round in 0..<30 {
            let trust: LoomTrust = [.untrusted, .user, .app][round % 3]
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
            v.startSources()
            v.updateNow()
            let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
            for _ in 0..<120 {
                cases += 1
                switch r.int(0...3) {
                case 0:
                    v.runtime.set(keys[r.int(0...(keys.count - 1))], .double(r.double()))
                    v.updateNow()
                case 1:
                    v.runtime.set("count", .int(r.chance(80) ? r.int(0...6) : r.int(-5...400)))
                    v.runtime.set("shown", .bool(r.chance(80)))
                    v.updateNow()
                case 2:
                    p.tick(r.chance(90) ? 1 / 120 : r.double())
                default:
                    _ = p.scene.node(names[r.int(0...(names.count - 1))])
                    _ = p.scene.pick(origin: F3(Float(r.double()), Float(r.double()), Float(r.double())), direction: F3(Float(r.double()), -1, Float(r.double())))
                }
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 3000)
    }

    func testCommandsAndQueriesWithExtremeArguments() throws {
        let doc = try LoomCompiler.compile(Self.document)
        var r = Scene3DFuzzRandom(11)
        var cases = 0
        let names = ["floor", "land", "ball", "crate", "vox", "pillar", "card"]
        let commands = ["g3d.angularImpulse", "g3d.applyImpulse", "g3d.body", "g3d.cameraShake", "g3d.clips", "g3d.contacts", "g3d.drive", "g3d.fixedTime",
                        "g3d.force", "g3d.gravity", "g3d.grounded", "g3d.height", "g3d.hit", "g3d.impulse", "g3d.jointPosition", "g3d.joints", "g3d.jump",
                        "g3d.keys", "g3d.motor", "g3d.navigate", "g3d.navNearest", "g3d.navPath", "g3d.orient", "g3d.overlap", "g3d.pick", "g3d.place",
                        "g3d.play", "g3d.pointQuery", "g3d.position", "g3d.push", "g3d.raycast", "g3d.reset", "g3d.sculpt", "g3d.setCamera", "g3d.setSpeed",
                        "g3d.setSpin", "g3d.setTime", "g3d.setVelocity", "g3d.shapeCast", "g3d.spin", "g3d.stop", "g3d.tickBudget", "g3d.time", "g3d.torque",
                        "g3d.vehicle", "g3d.velocity", "g3d.wake", "g3d.walk"]
        for round in 0..<20 {
            let trust: LoomTrust = [.untrusted, .user, .app][round % 3]
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
            v.startSources()
            v.updateNow()
            let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
            for _ in 0..<300 {
                cases += 1
                let name = commands[r.int(0...(commands.count - 1))]
                let args = (0..<r.int(0...7)).map { i -> Value in
                    if i == 0 && r.chance(70) { return .string(names[r.int(0...(names.count - 1))]) }
                    return r.chance(70) ? .double(r.double()) : r.value(names: names)
                }
                switch r.int(0...4) {
                case 0, 1: p.perform(name, args)
                case 2, 3: _ = p.query(name, args)
                default: p.tick(1 / 120)
                }
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 6000)
    }

    func testMeshesVoxelsAndHeightSamplesFromRandomValues() {
        var r = Scene3DFuzzRandom(17)
        var cases = 0
        for _ in 0..<100_000 {
            cases += 1
            switch r.int(0...4) {
            case 0:
                let size: Value = .list((0..<r.int(0...4)).map { _ in r.chance(80) ? .int(r.chance(95) ? r.int(-2...6) : r.int(-2...70)) : .double(r.double()) })
                let palette: Value = .list((0..<r.int(0...70)).map { _ in r.chance(90) ? .int(r.int(0...0xFFFFFF)) : .double(r.double()) })
                let grid = String((0..<r.int(0...40)).map { _ in Array("ABCD0123456789xyz")[r.int(0...16)] })
                let record: Value = .record(LoomRecord(pairs: [("size", size), ("palette", palette), ("grid", .string(grid)), ("scale", .double(r.double()))]))
                if let entry = MeshLibrary.voxel(record), let data = entry.data {
                    XCTAssertTrue(data.indices.allSatisfy { Int($0) < data.vertices.count })
                }
            case 1:
                let sx = r.int(-1...8), sy = r.int(-1...8), sz = r.chance(95) ? r.int(-1...8) : r.int(-1...64)
                let count = sx > 0 && sy > 0 && sz > 0 ? sx * sy * sz + (r.chance(80) ? 0 : r.int(-2...2)) : r.int(0...4)
                let cells = (0..<max(0, count)).map { _ in UInt8(r.int(0...8)) }
                let model = VoxelModel(sx: sx, sy: sy, sz: sz, cells: cells, palette: (0..<r.int(0...6)).map { _ in UInt32(r.int(0...0xFFFFFF)) }, scale: Float(r.double()))
                let mesh = VoxelMesher.mesh(model)
                XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
            case 2:
                let segments = r.chance(97) ? r.int(-5...32) : r.int(-5...300), rings = r.chance(97) ? r.int(-5...24) : r.int(-5...300)
                let m = r.chance(50) ? Primitives.sphere(segments: segments, rings: rings) : Primitives.cylinder(segments: segments)
                XCTAssertTrue(m.indices.allSatisfy { Int($0) < m.vertices.count })
            case 3:
                _ = MeshLibrary.primitive(["box", "sphere", "plane", "cylinder", "cone", "", "💥"][r.int(0...6)])
            default:
                let columns = r.int(-2...24), rows = r.int(-2...24)
                let count = columns > 0 && rows > 0 ? columns * rows + (r.chance(80) ? 0 : r.int(-2...2)) : r.int(0...4)
                let samples = P3HeightSamples((0..<max(0, count)).map { _ in Float(r.double()) }, columns: columns, rows: rows, step: Float(r.double()))
                XCTAssertTrue(samples.heights.count == samples.columns * samples.rows)
                XCTAssertTrue(samples.heights.allSatisfy { $0.isFinite })
                samples.setHeight(Float(r.double()), at: r.int(-5...2000))
                XCTAssertTrue(samples.heights.allSatisfy { $0.isFinite })
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 100_000)
    }
}
