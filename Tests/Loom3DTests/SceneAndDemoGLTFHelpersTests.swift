import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomGLTF
import LoomUI
@testable import Loom3D

final class SceneAndDemoGLTFHelpersTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func testDemoGLTFOutputIsDeterministicAcrossBuilds() throws {
        let first = DemoGLTF3D.glb()
        let second = DemoGLTF3D.glb()
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)

        let payload = try GLTFImporter.payload(from: first)
        XCTAssertEqual(Set(payload.animations.map(\.name)), Set(DemoGLTF3D.clipNames))
        XCTAssertFalse(payload.meshes.isEmpty)
        XCTAssertNotNil(payload.skeleton)
    }

    func testSceneNodeJointWorldMatrixAndPickSelectNearestHit() throws {
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        ModelLibrary.register(name: "chore3-robot.glb", payload: try GLTFImporter.payload(from: DemoGLTF3D.glb()))
        defer { ModelLibrary.unregister(name: "chore3-robot.glb") }

        let src = """
        Scene3D(camera: .perspective(fov: 50, position: [0, 2, 8], target: [0, 1, 0])) {
            Model("chore3-robot.glb").id("still")
            Model("chore3-robot.glb").play("wave").position([3, 0, 0]).id("waving")
            Mesh(.box, size: [1, 1, 1]).position([0, 0, 2]).id("near")
            Mesh(.box, size: [1, 1, 1]).position([0, 0, -2]).id("far")
        }.frame(width: 200, height: 200)
        """
        let doc = try LoomCompiler.compile(src)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        plugin.tick(0.25)

        let stillPos = try XCTUnwrap(plugin.scene.node("still")?.jointWorldPosition(named: "rightHand"))
        let wavingPos = try XCTUnwrap(plugin.scene.node("waving")?.jointWorldPosition(named: "rightHand"))
        XCTAssertTrue(stillPos.x.isFinite && stillPos.y.isFinite && stillPos.z.isFinite)
        XCTAssertGreaterThan(wavingPos.y, stillPos.y)

        let frontHit = try XCTUnwrap(plugin.scene.pick(origin: F3(0, 0, 6), direction: F3(0, 0, -1)))
        XCTAssertEqual(frontHit.id, "near")
        let backHit = try XCTUnwrap(plugin.scene.pick(origin: F3(0, 0, -6), direction: F3(0, 0, 1)))
        XCTAssertEqual(backHit.id, "far")
        XCTAssertNil(plugin.scene.pick(origin: F3(0, 100, 6), direction: F3(0, 0, -1)))
    }
}
