import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class Loom3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
    }

    func view(_ source: String, trust: LoomTrust = .app, size: CGSize = CGSize(width: 400, height: 300)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: trust)
        v.startSources()
        v.updateNow()
        return v
    }

    func model(_ sx: Int, _ sy: Int, _ sz: Int, _ fill: (Int, Int, Int) -> UInt8) -> VoxelModel {
        var cells = [UInt8](repeating: 0, count: sx * sy * sz)
        for y in 0..<sy { for z in 0..<sz { for x in 0..<sx { cells[x + sx * (z + sz * y)] = fill(x, y, z) } } }
        return VoxelModel(sx: sx, sy: sy, sz: sz, cells: cells, palette: [0, 0xFF00_00FF, 0xFF00_FF00, 0xFFFF_0000], scale: 1)
    }

    func area(_ m: MeshData) -> Float {
        var total: Float = 0
        for t in 0..<m.triangles {
            let a = m.vertices[Int(m.indices[t * 3])].position, b = m.vertices[Int(m.indices[t * 3 + 1])].position, c = m.vertices[Int(m.indices[t * 3 + 2])].position
            total += simd_length(simd_cross(b - a, c - a)) / 2
        }
        return total
    }

    func testGreedyMeshingMergesASolidCubeIntoSixQuads() {
        let m = VoxelMesher.mesh(model(4, 4, 4) { _, _, _ in 1 })
        XCTAssertEqual(m.triangles, 12)
        XCTAssertEqual(m.vertices.count, 24)
        XCTAssertEqual(area(m), 6 * 16, accuracy: 1e-3)
        XCTAssertEqual(m.lo, F3(-2, 0, -2))
        XCTAssertEqual(m.hi, F3(2, 4, 2))
    }

    func testGreedyMeshingCoversExactlyTheExposedFaces() {
        var seed: UInt64 = 7
        func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 33 }
        for _ in 0..<20 {
            let sx = 1 + Int(next() % 7), sy = 1 + Int(next() % 7), sz = 1 + Int(next() % 7)
            let vm = model(sx, sy, sz) { _, _, _ in next() % 3 == 0 ? 0 : UInt8(1 + next() % 3) }
            var exposed = 0
            for y in 0..<sy { for z in 0..<sz { for x in 0..<sx where vm.at(x, y, z) != 0 {
                for (dx, dy, dz) in [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)] where vm.at(x + dx, y + dy, z + dz) == 0 { exposed += 1 }
            } } }
            let m = VoxelMesher.mesh(vm)
            XCTAssertEqual(area(m), Float(exposed), accuracy: 1e-2)
            for t in 0..<m.triangles {
                let a = m.vertices[Int(m.indices[t * 3])], b = m.vertices[Int(m.indices[t * 3 + 1])], c = m.vertices[Int(m.indices[t * 3 + 2])]
                let n = simd_cross(b.position - a.position, c.position - a.position)
                let packed = a.normal
                let stored = F3(Float(Int8(bitPattern: UInt8(packed & 255))), Float(Int8(bitPattern: UInt8((packed >> 8) & 255))), Float(Int8(bitPattern: UInt8((packed >> 16) & 255))))
                XCTAssertGreaterThan(simd_dot(n, stored), 0, "triangles wind counter-clockwise around their outward normal")
            }
        }
    }

    func testAmbientOcclusionDarkensInnerCorners() {
        let terrain = model(3, 2, 3) { x, y, z in y == 0 || (x == 1 && z == 1) ? 1 : 0 }
        let m = VoxelMesher.mesh(terrain)
        let alphas = Set(m.vertices.map { $0.color >> 24 })
        XCTAssertGreaterThan(alphas.count, 1)
        XCTAssertTrue(alphas.contains(255))
        let top = Vertex3D(.zero, F3(0, 1, 0), 0).normal
        let outerCorner = m.vertices.filter { $0.normal == top && $0.position == F3(-1.5, 1, -1.5) }
        let innerCorner = m.vertices.filter { $0.normal == top && $0.position == F3(-0.5, 1, -0.5) }
        XCTAssertEqual(Set(outerCorner.map { $0.color >> 24 }), [255])
        XCTAssertEqual(Set(innerCorner.map { $0.color >> 24 }), [221])

        let unshaded = VoxelMesher.mesh(terrain, ambientOcclusion: false)
        XCTAssertEqual(Set(unshaded.vertices.map { $0.color >> 24 }), [255])
        let flat = VoxelMesher.mesh(model(3, 1, 3) { _, _, _ in 1 })
        XCTAssertEqual(Set(flat.vertices.map { $0.color >> 24 }), [255])
    }

    func testVoxelGridDecodeRejectsBadData() {
        XCTAssertEqual(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "ABAB", scale: 1))?.cells, [0, 1, 0, 1])
        XCTAssertEqual(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "3BA", scale: 1))?.cells, [1, 1, 1, 0])
        XCTAssertNil(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "AB", scale: 1)))
        XCTAssertNil(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "9B", scale: 1)))
        XCTAssertNil(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "4C", scale: 1)))
        XCTAssertNil(VoxelModel(Value3DSource(size: [200, 1, 1], palette: [0, 0xFF0000], grid: "200B", scale: 1)))
        XCTAssertNil(VoxelModel(Value3DSource(size: [2, 1, 2], palette: [0, 0xFF0000], grid: "99999999999999999999B", scale: 1)))
    }

    static let crate = """
    voxels crate(palette: ["w": "#c8874a", "d": "#8a5a2e"], size: [2, 2, 2], data: \"\"\"
    wd wd
    dd ww
    \"\"\", scale: 0.5)
    """

    func testCompilerStoresVoxelModelsAndSceneProps() throws {
        let doc = try LoomCompiler.compile(Loom3DTests.crate + """

        Scene3D(camera: .follow("hero", offset: [0, 6, 6], smoothing: 0.2), background: "#bfe3ff", fog: [8, 30]) {
            Light(.directional, intensity: 0.8, direction: [-1, -2, -1])
            Voxels("crate").position([1, 0, 2]).id("hero")
            Group { Mesh(.sphere).size(0.5).material(.pbr("#4f7cff", roughness: 0.3)) }.position([0, 1, 0])
        }.frame(height: 200)
        """)
        let props = doc.nodes.flatMap { $0.props }
        XCTAssertTrue(props.contains { $0.key == .scene3d })
        XCTAssertEqual(props.filter { $0.key == .node3d }.count, 4)
        guard let voxels = props.first(where: { p in if case let .constant(.record(r)) = p.value { return r["kind"] == .string("voxels") }; return false }),
              case let .constant(.record(r)) = voxels.value, case let .record(model)? = r["model"] else { return XCTFail("no voxels node") }
        XCTAssertEqual(model["size"], .list([.int(2), .int(2), .int(2)]))
        XCTAssertEqual(model["grid"], .string("CBC3B2C"))
        let back = try Document(data: doc.encoded())
        XCTAssertEqual(back, doc)
    }

    func testPropKeysAreAppendedSoOldDocumentsDecode() throws {
        XCTAssertEqual(PropKey.scene3d.rawValue, PropKey.allow.rawValue + 1)
        XCTAssertEqual(PropKey.node3d.rawValue, PropKey.allow.rawValue + 2)
        let doc = try LoomCompiler.compile("VStack { Text(\"a\"); Scene3D(perspective: 400) { Rect().frame(width: 10, height: 10) } }")
        XCTAssertFalse(doc.nodes.contains { $0.props.contains { $0.key == .scene3d || $0.key == .node3d } })
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        XCTAssertFalse(LoomScenePlugin.applies(to: doc))
    }

    func testCompileErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Text(\"x\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .fisheye(fov: 4)) { }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4), wind: 2) { }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.cone) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Voxels(\"missing\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("voxels a(palette: [\"x\": \"#fff\"], size: [2, 1, 1], data: \"x\")\nScene3D(camera: .ortho(size: 4)) { Voxels(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("voxels a(palette: [\"x\": \"#fff\"], size: [1, 1, 1], data: \"y\")\nScene3D(camera: .ortho(size: 4)) { Voxels(\"a\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.box) { Mesh(.box) } }"))
        XCTAssertNoThrow(try LoomCompiler.compile("component Tree(x) { Mesh(.cylinder).position([x, 0.5, 0]) }\nScene3D(camera: .ortho(size: 4)) { Tree(x: 1); if true { Light(.ambient) } }"))
    }

    func testUnrotatedTransformPreservesScaleAndSignedZeros() {
        let t = F3(2, 4, -1), s = F3(-2, 3, 4)
        let m = M3D.trs(t, .zero, s)
        XCTAssertEqual(m.columns.0, F4(-2, 0, 0, 0))
        XCTAssertEqual(m.columns.1, F4(0, 3, 0, 0))
        XCTAssertEqual(m.columns.2, F4(0, 0, 4, 0))
        XCTAssertEqual(m.columns.3, F4(2, 4, -1, 1))
        XCTAssertEqual(m.columns.0.y.bitPattern, Float(-0.0).bitPattern)
        XCTAssertEqual(m.columns.0.z.bitPattern, Float(0.0).bitPattern)

        let rotated = M3D.trs(t, F3(0, 90, 0), s)
        let point = rotated * F4(1, 0, 0, 1)
        XCTAssertEqual(point.x, 2, accuracy: 1e-6)
        XCTAssertEqual(point.y, 4, accuracy: 1e-6)
        XCTAssertEqual(point.z, 1, accuracy: 1e-6)
    }

    func testFrustumCulling() {
        let vp = M3D.perspective(fovY: 1, aspect: 1, near: 0.1, far: 50) * M3D.lookAt(eye: F3(0, 0, 10), target: F3(0, 0, 0))
        let planes = M3D.frustumPlanes(vp)
        planes.withUnsafeBufferPointer { p in
            XCTAssertTrue(M3D.boxVisible(p.baseAddress!, F3(-1, -1, -1), F3(1, 1, 1), margin: 0))
            XCTAssertFalse(M3D.boxVisible(p.baseAddress!, F3(-1, -1, 11), F3(1, 1, 13), margin: 0))
            XCTAssertFalse(M3D.boxVisible(p.baseAddress!, F3(30, -1, -1), F3(32, 1, 1), margin: 0))
            XCTAssertFalse(M3D.boxVisible(p.baseAddress!, F3(-1, -1, -60), F3(1, 1, -58), margin: 0))
            XCTAssertTrue(M3D.boxVisible(p.baseAddress!, F3(4, -1, 0), F3(6, 1, 1), margin: 0))
        }
    }

    func testSceneSyncsElementsMovesNodesAndPicks() throws {
        let v = try view("""
        state x = 0
        state on = true
        Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
            Mesh(.box).position([x, 0.5, 0]).id("hero")
            Mesh(.box).position([0, 0.5, 0]).move([2, 0, 0], wrap: [-5, 5]).tag("car").id("car")
            if on { Mesh(.sphere).position([0, 0.5, -3]).id("ball") }
        }.frame(height: 300)
        """)
        guard let p = v.plugin(LoomScenePlugin.self) else { return XCTFail("no plugin") }
        XCTAssertEqual(p.scene.nodes.count, 3)
        XCTAssertNotNil(p.scene.hit("hero", tag: "car"))
        v.runtime.set("x", .int(3))
        v.updateNow()
        p.scene.update()
        XCTAssertEqual(p.scene.node("hero")?.worldPosition.x ?? 0, 3, accuracy: 1e-4)
        XCTAssertNil(p.scene.hit("hero", tag: "car"))
        for _ in 0..<180 { p.tick(1 / 120) }
        XCTAssertEqual(p.scene.time, 1.5, accuracy: 1e-6)
        XCTAssertEqual(p.scene.node("car")?.worldPosition.x ?? 0, 3, accuracy: 1e-3)
        XCTAssertEqual(p.scene.hit("hero", tag: "car"), "car")
        for _ in 0..<240 { p.tick(1 / 120) }
        XCTAssertEqual(p.scene.node("car")?.worldPosition.x ?? 0, -3, accuracy: 1e-3, "wraps inside [-5, 5]")
        v.runtime.set("on", .bool(false))
        v.updateNow()
        XCTAssertEqual(p.scene.nodes.count, 2)
        XCTAssertNil(p.scene.node("ball"))
        let hit = p.scene.pick(origin: F3(3, 5, 0), direction: F3(0, -1, 0))
        XCTAssertEqual(hit?.id, "hero")
        XCTAssertEqual(hit?.point.y ?? 0, 1, accuracy: 1e-4)
    }

    func testNavigationQueriesFollowFlagTransformAndSceneChanges() throws {
        let v = try view("""
        import g3d
        state active = false
        state visible = true
        state x = 0
        Scene3D(shadows: false) {
            if visible {
                Mesh(.box).size([2, 1, 2]).position([x, -0.5, 0]).navmesh(active)
            }
            Mesh(.sphere).position([8, 1, 0])
        }.frame(width: 320, height: 240)
        """)
        XCTAssertNotNil(v.plugin(LoomScenePlugin.self))
        let nearest = try XCTUnwrap(LoomStandardLibrary.scopedPluginQueries["g3d.navNearest"])
        func query(_ x: Int) -> Value { nearest([.int(x), .int(2), .int(0)], v) }
        XCTAssertEqual(query(0), .null)

        v.runtime.set("active", .bool(true))
        v.updateNow()
        XCTAssertEqual(query(0).asList?.compactMap(\.asDouble), [0, 0, 0])

        v.runtime.set("x", .int(10))
        v.updateNow()
        XCTAssertEqual(query(10).asList?.compactMap(\.asDouble), [10, 0, 0])

        v.runtime.set("active", .bool(false))
        v.updateNow()
        XCTAssertEqual(query(10), .null)

        v.runtime.set("active", .bool(true))
        v.updateNow()
        XCTAssertEqual(query(10).asList?.compactMap(\.asDouble), [10, 0, 0])

        v.runtime.set("visible", .bool(false))
        v.updateNow()
        XCTAssertEqual(query(10), .null)
    }

    func testNavmeshConnectivityChangesWhenABridgeMoves() throws {
        let v = try view("""
        import g3d
        state bridgeZ = 4
        state route = null
        on probe() { route = g3d.navPath(0, 0, 0, 4, 0, 0) }
        Scene3D(shadows: false) {
            Mesh(.box).size([2, 1, 2]).position([0, -0.5, 0]).navmesh()
            Mesh(.box).size([2, 1, 2]).position([2, -0.5, bridgeZ]).navmesh()
            Mesh(.box).size([2, 1, 2]).position([4, -0.5, 0]).navmesh()
        }.frame(width: 320, height: 240)
        """)
        XCTAssertTrue(v.handle("probe"))
        XCTAssertEqual(v.runtime.value(of: "route"), .null)

        v.runtime.set("bridgeZ", .int(0))
        v.updateNow()
        XCTAssertTrue(v.handle("probe"))
        let connected = try XCTUnwrap(v.runtime.value(of: "route")?.asList)
        XCTAssertEqual(connected.first?.asList?.compactMap(\.asDouble), [0, 0, 0])
        XCTAssertEqual(connected.last?.asList?.compactMap(\.asDouble), [4, 0, 0])

        v.runtime.set("bridgeZ", .int(-4))
        v.updateNow()
        XCTAssertTrue(v.handle("probe"))
        XCTAssertEqual(v.runtime.value(of: "route"), .null)
    }

    func testTweensFollowTheAnimationModifier() throws {
        let v = try view("""
        state x = 0
        Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(0.5).id("a") }.frame(height: 200)
        """)
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        v.runtime.set("x", .int(4))
        v.updateNow()
        XCTAssertTrue(p.wantsClock)
        for _ in 0..<30 { p.tick(1 / 120) }
        let mid = p.scene.node("a")?.worldPosition.x ?? 0
        XCTAssertGreaterThan(mid, 0.5)
        XCTAssertLessThan(mid, 3.5)
        for _ in 0..<60 { p.tick(1 / 120) }
        XCTAssertEqual(p.scene.node("a")?.worldPosition.x ?? 0, 4, accuracy: 1e-4)
        XCTAssertFalse(p.wantsClock, "an idle scene stops its clock")
    }

    func testLimitsCapNodesByTrust() throws {
        let v = try view("Scene3D(camera: .ortho(size: 8)) { for i in range(700) key i { Mesh(.box).position([i, 0, 0]) } }.frame(height: 100)", trust: .untrusted)
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        XCTAssertEqual(p.scene.nodes.count, 500)
        XCTAssertEqual(p.scene.droppedNodes, 200)
    }

    func playMossling(frames: Int) throws -> [String: Value] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/demos/games/mossling.loom").standardized
        let v = try view(try String(contentsOf: url, encoding: .utf8), size: CGSize(width: 392, height: 640))
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        let keys: [(UInt16, String)] = [(126, "up"), (126, "up"), (123, "left"), (126, "up"), (124, "right"), (126, "up"), (125, "down"), (126, "up")]
        for f in 0..<frames {
            if f % 20 == 0 {
                let (code, _) = v.runtime.value(of: "dead") == .bool(true) ? (49, "space") : keys[(f / 20) % keys.count]
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: code == 49 ? " " : "", charactersIgnoringModifiers: code == 49 ? " " : "", isARepeat: false, keyCode: code) {
                    _ = p.keyDown(v, event: e)
                    _ = p.keyUp(v, event: e)
                }
            }
            p.tick(1 / 120)
        }
        var out: [String: Value] = [:]
        for name in ["score", "best", "row", "col", "hero", "dead", "reason", "lanes", "mail", "seed"] { out[name] = v.runtime.value(of: name) ?? .null }
        out["time"] = .double(p.scene.time)
        return out
    }

    func testMosslingGameStepIsDeterministic() throws {
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        let a = try playMossling(frames: 1500)
        let b = try playMossling(frames: 1500)
        XCTAssertEqual(a, b)
        XCTAssertGreaterThan(a["best"]?.asInt ?? 0, 0, "the scripted run scores")
        XCTAssertEqual((a["lanes"]?.asList ?? []).count, 30, "lanes stream: the window keeps 30 rows")
    }

    func testRandomNodeValuesNeverCrash() throws {
        let v = try view("""
        state a = 0
        Scene3D(camera: .perspective(fov: a)) { Mesh(.box).position(a).rotation(a).scale(a).size(a).material(a).color(a).move(a, wrap: a).tag(a).id("x"); Light(.point, color: a, intensity: a, range: a); Voxels(palette: ["x": "#fff"], size: [1, 1, 1], data: "x").scale(a); Terrain(size: a, height: a, cell: a, step: a, style: a, colors: a, steep: a) }.frame(height: 100)
        """)
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        let values: [Value] = [.null, .int(-3), .double(.nan), .double(.infinity), .double(1e300), .string("#zzz"), .list([]), .list([.int(1), .string("x"), .null]), .record(LoomRecord(["case": .string("pbr"), "roughness": .double(-9)]))]
        for value in values {
            v.runtime.set("a", value)
            v.updateNow()
            p.tick(1 / 60)
            XCTAssertEqual(p.scene.terrains.count, 1)
            XCTAssertGreaterThanOrEqual(p.scene.nodes.count, 5)
        }
    }
}
