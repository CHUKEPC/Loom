import XCTest
import simd
@testable import Loom3DPhysics

final class HeightfieldLookupTests: XCTestCase {
    func testHeightfieldBoundsRaycastDebugShapesAndCollision() throws {
        let world = P3World(P3WorldDef(gravity: V3(0, -10, 0)))
        let ground = world.createBody(P3BodyDef(type: .static))
        let samples = P3HeightSamples(Array(repeating: 2.0, count: 16), columns: 4, rows: 4)
        let ids = world.addHeightfield(ground, samples: samples, cell: V3(1, 1, 1), definition: P3ShapeDef())
        XCTAssertEqual(ids.count, 1)

        let aabb = world.shapeAABB(ids[0], world.transform(ground))
        XCTAssertEqual(aabb.lower.x, 0, accuracy: 0.001)
        XCTAssertEqual(aabb.upper.x, 3, accuracy: 0.001)
        XCTAssertEqual(aabb.lower.y, 2, accuracy: 0.001)
        XCTAssertEqual(aabb.upper.y, 2, accuracy: 0.001)

        let hit = try XCTUnwrap(world.rayCastClosest(from: V3(1.5, 10, 1.5), to: V3(1.5, -5, 1.5)))
        XCTAssertEqual(hit.shape, ids[0])
        XCTAssertEqual(hit.point.y, 2.0, accuracy: 0.001)

        let colliders = world.particleColliders(limit: 16)
        XCTAssertEqual(colliders.count, 1)
        XCTAssertEqual(colliders[0].half.x, 1.5, accuracy: 0.001)

        samples.setHeight(5.0, at: 5)
        world.refitHeightfield(ids[0])
        let updatedAABB = world.shapeAABB(ids[0], world.transform(ground))
        XCTAssertEqual(updatedAABB.upper.y, 5.0, accuracy: 0.001)

        let ball = world.createBody(P3BodyDef(type: .dynamic, position: V3(1.5, 6.0, 1.5)))
        _ = world.addShape(ball, .sphere(radius: 0.5))
        for _ in 0..<60 {
            world.step(1.0 / 60.0)
        }
        XCTAssertGreaterThan(world.transform(ball).p.y, 1.5)
    }
}
