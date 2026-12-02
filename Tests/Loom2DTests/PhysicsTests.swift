import XCTest
@testable import Loom2D

final class PhysicsTests: XCTestCase {
    func ground(_ w: P2World, y: Float = 0, width: Float = 40) -> Int32 {
        let g = w.createBody(P2BodyDef(type: .static, position: V2(0, y)))
        w.addShape(g, .box(halfWidth: width / 2, halfHeight: 0.5, center: V2(0, -0.5), angle: 0, radius: 0))
        return g
    }

    func pyramid(_ w: P2World, rows: Int, size: Float = 1) -> [Int32] {
        var ids: [Int32] = []
        let h = size / 2
        for row in 0..<rows {
            let count = rows - row
            for i in 0..<count {
                let x = (Float(i) - Float(count - 1) / 2) * size * 1.05
                let y = h + Float(row) * size
                let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(x, y)))
                w.addShape(b, .box(halfWidth: h, halfHeight: h, center: .zero, angle: 0, radius: 0))
                ids.append(b)
            }
        }
        return ids
    }

    func testStaticCompoundShapesKeepTheBodyOriginAndSupportDynamicBodies() {
        let world = P2World()
        let floor = world.createBody(P2BodyDef(type: .static, position: V2(0, -0.5)))
        let shapeDef = P2ShapeDef(density: 10)
        for i in -12...12 {
            let shape = world.addShape(floor, .box(halfWidth: 0.5, halfHeight: 0.5,
                center: V2(Float(i), 0), angle: 0, radius: 0), shapeDef)
            XCTAssertGreaterThanOrEqual(shape, 0)
        }
        XCTAssertEqual(world.position(floor), V2(0, -0.5))
        XCTAssertEqual(world.center(floor), V2(0, -0.5))
        XCTAssertEqual(world.mass(floor), 0)
        XCTAssertEqual(world.inertia(floor), 0)
        XCTAssertFalse(world.isAwake(floor))
        world.setTransform(floor, position: V2(0, 0.5), angle: 0)
        XCTAssertEqual(world.queryPoint(V2(12, 0.5)), floor)
        XCTAssertNil(world.queryPoint(V2(12, -0.5)))

        let ball = world.createBody(P2BodyDef(type: .dynamic, position: V2(8, 3)))
        world.addShape(ball, .circle(0.5))
        for _ in 0..<120 { world.step(1 / 60) }
        XCTAssertEqual(world.position(ball).y, 1.5, accuracy: 0.02)
        XCTAssertGreaterThan(world.mass(ball), 0)
    }

    func testFallingCircleRestsOnGround() {
        let w = P2World()
        _ = ground(w)
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 5)))
        w.addShape(b, .circle(0.5))
        for _ in 0..<240 { w.step(1 / 60.0) }
        XCTAssertEqual(w.position(b).y, 0.5, accuracy: 0.02)
        XCTAssertLessThan(length(w.linearVelocity(b)), 0.05)
    }

    func testBoxStackIsStableAndSleeps() {
        let w = P2World()
        _ = ground(w)
        var boxes: [Int32] = []
        for i in 0..<10 {
            let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 0.5 + Float(i) * 1.0)))
            w.addShape(b, .box(1, 1))
            boxes.append(b)
        }
        for _ in 0..<600 { w.step(1 / 60.0) }
        for (i, b) in boxes.enumerated() {
            XCTAssertEqual(w.position(b).x, 0, accuracy: 0.05, "box \(i) drifted")
            XCTAssertEqual(w.position(b).y, 0.5 + Float(i), accuracy: 0.08, "box \(i) sank")
            XCTAssertEqual(w.angle(b), 0, accuracy: 0.02)
        }
        XCTAssertEqual(w.awakeBodyCount, 0, "a settled stack falls asleep")
        let before = w.stepCount
        w.step(1 / 60.0)
        XCTAssertEqual(w.stepCount, before + 1)
        XCTAssertTrue(w.isSleeping)
    }

    func testPyramidStands() {
        let w = P2World()
        _ = ground(w, width: 80)
        let ids = pyramid(w, rows: 20)
        let start = ids.map { w.position($0) }
        for _ in 0..<600 { w.step(1 / 60.0) }
        var maxDrift: Float = 0
        for (i, b) in ids.enumerated() { maxDrift = max(maxDrift, length(w.position(b) - start[i])) }
        XCTAssertLessThan(maxDrift, 0.2, "the 20-row pyramid holds")
    }

    func testDeterminism() {
        func run() -> [Float] {
            let w = P2World()
            _ = ground(w)
            var bodies: [Int32] = []
            for i in 0..<60 {
                let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(Float(i % 7) * 0.9 - 3, 2 + Float(i / 7) * 1.1), angle: Float(i) * 0.3))
                if i % 3 == 0 { w.addShape(b, .circle(0.4)) } else if i % 3 == 1 { w.addShape(b, .box(0.8, 0.6)) } else { w.addShape(b, .capsule(V2(-0.3, 0), V2(0.3, 0), radius: 0.2)) }
                bodies.append(b)
            }
            for _ in 0..<300 { w.step(1 / 120.0) }
            return bodies.flatMap { [w.position($0).x, w.position($0).y, w.angle($0)] }
        }
        XCTAssertEqual(run(), run())
    }

    func testSameResultForAnyThreadCount() {
        func run(_ workers: Int) -> [Float] {
            var def = P2WorldDef()
            def.workers = workers
            let w = P2World(def)
            _ = ground(w, width: 120)
            var ids = pyramid(w, rows: 50)
            for i in 0..<300 {
                var bd = P2BodyDef(type: .dynamic, position: V2(Float(i % 30) * 0.7 - 10, 60 + Float(i / 30) * 0.7))
                bd.linearVelocity = V2(0, -40)
                let b = w.createBody(bd)
                if i % 2 == 0 { w.addShape(b, .circle(0.2)) } else { w.addShape(b, .box(0.4, 0.3)) }
                ids.append(b)
            }
            for _ in 0..<40 { w.step(1 / 60.0) }
            return ids.flatMap { [w.position($0).x, w.position($0).y, w.angle($0)] }
        }
        let one = run(1)
        XCTAssertEqual(one, run(2))
        XCTAssertEqual(one, run(4))
        XCTAssertEqual(one, run(6))
    }

    func testRestitutionBounces() {
        let w = P2World()
        _ = ground(w)
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 4)))
        var sd = P2ShapeDef()
        sd.restitution = 0.8
        w.addShape(b, .circle(0.25), sd)
        var bounced = false
        var maxAfter: Float = 0
        var sawGround = false
        for _ in 0..<300 {
            w.step(1 / 120.0)
            let y = w.position(b).y
            if y < 0.3 { sawGround = true }
            if sawGround { maxAfter = max(maxAfter, y); if w.linearVelocity(b).y > 1 { bounced = true } }
        }
        XCTAssertTrue(bounced)
        XCTAssertGreaterThan(maxAfter, 2.0, "bounce keeps most of its energy")
        XCTAssertLessThan(maxAfter, 4.0, "no energy is created")
    }

    func testEnergyDoesNotGrowOnFlatGround() {
        let w = P2World()
        _ = ground(w)
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 0.5)))
        w.addShape(b, .box(1, 1))
        w.setLinearVelocity(b, V2(5, 0))
        var last = Float.infinity
        for _ in 0..<120 {
            w.step(1 / 60.0)
            let e = lengthSquared(w.linearVelocity(b))
            XCTAssertLessThanOrEqual(e, last + 1e-3)
            last = e
        }
        XCTAssertLessThan(last, 0.01, "friction stops the sliding box")
    }

    func testContactEvents() {
        let w = P2World()
        let g = ground(w)
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 2)))
        w.addShape(b, .circle(0.5))
        var begins = 0
        var speed: Float = 0
        for _ in 0..<120 {
            w.step(1 / 60.0)
            for e in w.contactBeginEvents where (e.bodyA == g && e.bodyB == b) || (e.bodyA == b && e.bodyB == g) {
                begins += 1
                speed = max(speed, e.speed)
            }
        }
        XCTAssertEqual(begins, 1)
        XCTAssertGreaterThan(speed, 1)
        w.setTransform(b, position: V2(0, 10), angle: 0)
        var ends = 0
        for _ in 0..<2 {
            w.step(1 / 60.0)
            ends += w.contactEndEvents.count
        }
        XCTAssertEqual(ends, 1)
    }

    func testSensorEvents() {
        let w = P2World()
        let s = w.createBody(P2BodyDef(type: .static, position: V2(0, 1)))
        var sd = P2ShapeDef()
        sd.sensor = true
        w.addShape(s, .box(4, 0.5), sd)
        _ = ground(w, y: -3)
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 4)))
        w.addShape(b, .circle(0.25))
        let box = w.createBody(P2BodyDef(type: .dynamic, position: V2(1.5, 4)))
        w.addShape(box, .box(0.5, 0.5))
        var begin = 0, end = 0
        for _ in 0..<240 {
            w.step(1 / 60.0)
            begin += w.sensorBeginEventsList.count
            end += w.sensorEndEventsList.count
        }
        XCTAssertEqual(begin, 2, "a circle and a box (no radius) both enter")
        XCTAssertEqual(end, 2)
        XCTAssertLessThan(w.position(b).y, -2, "sensors don't stop bodies")
    }

    func testBulletDoesNotTunnel() {
        let w = P2World()
        w.gravity = .zero
        let wall = w.createBody(P2BodyDef(type: .static, position: V2(10, 0)))
        w.addShape(wall, .box(0.05, 4))
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 0)))
        w.addShape(b, .circle(0.1))
        w.setLinearVelocity(b, V2(300, 0))
        for _ in 0..<30 { w.step(1 / 60.0) }
        XCTAssertLessThan(w.position(b).x, 10, "a fast ball stops at the thin wall")
    }

    func testRevolutePendulumKeepsLength() {
        let w = P2World()
        let g = w.createBody(P2BodyDef(type: .static))
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(2, 0)))
        w.addShape(b, .circle(0.2))
        var jd = P2JointDef(type: .revolute, bodyA: g, bodyB: b)
        jd.localAnchorA = .zero
        jd.localAnchorB = V2(-2, 0)
        w.createJoint(jd)
        var maxErr: Float = 0
        for _ in 0..<240 {
            w.step(1 / 60.0)
            maxErr = max(maxErr, abs(length(w.position(b)) - 2))
        }
        XCTAssertLessThan(maxErr, 0.02)
        XCTAssertLessThan(w.position(b).y, 0.5)
    }

    func testRevoluteLimitAndMotor() {
        let w = P2World()
        w.gravity = .zero
        let g = w.createBody(P2BodyDef(type: .static))
        let b = w.createBody(P2BodyDef(type: .dynamic))
        w.addShape(b, .box(2, 0.2))
        var jd = P2JointDef(type: .revolute, bodyA: g, bodyB: b)
        jd.enableMotor = true
        jd.motorSpeed = 2
        jd.maxMotorTorque = 10
        jd.enableLimit = true
        jd.lower = -0.5
        jd.upper = 0.5
        w.createJoint(jd)
        for _ in 0..<120 { w.step(1 / 60.0) }
        XCTAssertEqual(w.angle(b), 0.5, accuracy: 0.03)
    }

    func testDistanceSpringOscillatesAroundRestLength() {
        let w = P2World()
        w.gravity = .zero
        let g = w.createBody(P2BodyDef(type: .static))
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(3, 0)))
        w.addShape(b, .circle(0.2))
        var jd = P2JointDef(type: .distance, bodyA: g, bodyB: b)
        jd.length = 2
        jd.enableSpring = true
        jd.hertz = 2
        jd.dampingRatio = 0.5
        w.createJoint(jd)
        for _ in 0..<600 { w.step(1 / 60.0) }
        XCTAssertEqual(length(w.position(b)), 2, accuracy: 0.05)
    }

    func testWeldHoldsBodiesTogether() {
        let w = P2World()
        _ = ground(w, y: -10)
        let a = w.createBody(P2BodyDef(type: .static, position: V2(0, 0)))
        w.addShape(a, .box(0.2, 0.2))
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(1, 0)))
        w.addShape(b, .box(1.6, 0.2))
        var jd = P2JointDef(type: .weld, bodyA: a, bodyB: b)
        jd.localAnchorA = V2(0.1, 0)
        jd.localAnchorB = V2(-0.9, 0)
        w.createJoint(jd)
        for _ in 0..<120 { w.step(1 / 60.0) }
        XCTAssertEqual(w.position(b).y, 0, accuracy: 0.05)
        XCTAssertEqual(w.angle(b), 0, accuracy: 0.05)
    }

    func testMouseJointDragsToTarget() {
        let w = P2World()
        w.gravity = .zero
        let b = w.createBody(P2BodyDef(type: .dynamic))
        w.addShape(b, .box(1, 1))
        var jd = P2JointDef(type: .mouse, bodyA: -1, bodyB: b)
        jd.target = V2(3, 2)
        jd.maxForce = 1000 * w.mass(b)
        jd.hertz = 5
        jd.dampingRatio = 0.7
        let j = w.createJoint(jd)
        XCTAssertGreaterThanOrEqual(j, 0)
        for _ in 0..<180 { w.step(1 / 60.0) }
        XCTAssertEqual(w.position(b).x, 3, accuracy: 0.05)
        XCTAssertEqual(w.position(b).y, 2, accuracy: 0.05)
    }

    func testPrismaticLimitsAlongAxis() {
        let w = P2World()
        let g = w.createBody(P2BodyDef(type: .static))
        let b = w.createBody(P2BodyDef(type: .dynamic))
        w.addShape(b, .box(0.5, 0.5))
        var jd = P2JointDef(type: .prismatic, bodyA: g, bodyB: b)
        jd.localAxisA = V2(0, 1)
        jd.enableLimit = true
        jd.lower = -1
        jd.upper = 1
        w.createJoint(jd)
        for _ in 0..<240 { w.step(1 / 60.0) }
        XCTAssertEqual(w.position(b).x, 0, accuracy: 0.01)
        XCTAssertEqual(w.position(b).y, -1, accuracy: 0.03)
    }

    func testRayCastHitsClosest() {
        let w = P2World()
        _ = ground(w)
        let b = w.createBody(P2BodyDef(type: .static, position: V2(0, 3)))
        w.addShape(b, .circle(0.5))
        let hit = w.rayCastClosest(from: V2(0, 10), to: V2(0, -10))
        XCTAssertEqual(hit?.body, b)
        XCTAssertEqual(hit?.point.y ?? 0, 3.5, accuracy: 1e-3)
        XCTAssertEqual(hit?.normal.y ?? 0, 1, accuracy: 1e-3)
        let miss = w.rayCastClosest(from: V2(5, 10), to: V2(5, 0.5))
        XCTAssertNil(miss)
        let capsule = w.createBody(P2BodyDef(type: .static, position: V2(10, 0)))
        w.addShape(capsule, .capsule(V2(0, 1), V2(0, 3), radius: 0.5))
        let side = w.rayCastClosest(from: V2(5, 2), to: V2(15, 2))
        XCTAssertEqual(side?.point.x ?? 0, 9.5, accuracy: 1e-3)
        XCTAssertEqual(w.queryPoint(V2(0, 3.2)), b)
    }

    func testShapeCast() {
        let w = P2World()
        _ = ground(w)
        let hit = w.shapeCast(.circle(0.5), from: P2Transform(p: V2(0, 5)), translation: V2(0, -10))
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.fraction ?? 0, 0.45, accuracy: 0.01)
    }

    func testCapsulesAndRoundedBoxesSettle() {
        let w = P2World()
        _ = ground(w)
        var ids: [Int32] = []
        for i in 0..<10 {
            let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(Float(i) * 1.5 - 7, 2), angle: 0.3 * Float(i)))
            if i % 2 == 0 {
                w.addShape(b, .capsule(V2(-0.4, 0), V2(0.4, 0), radius: 0.25))
            } else {
                w.addShape(b, .box(halfWidth: 0.4, halfHeight: 0.4, center: .zero, angle: 0, radius: 0.1))
            }
            ids.append(b)
        }
        for _ in 0..<600 { w.step(1 / 60.0) }
        for b in ids {
            XCTAssertGreaterThan(w.position(b).y, 0.2)
            XCTAssertLessThan(w.position(b).y, 0.8)
        }
    }

    func testDestroyBodyWakesNeighboursAndKeepsPairsConsistent() {
        let w = P2World()
        _ = ground(w)
        var ids: [Int32] = []
        for i in 0..<5 {
            let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(0, 0.5 + Float(i))))
            w.addShape(b, .box(1, 1))
            ids.append(b)
        }
        for _ in 0..<300 { w.step(1 / 60.0) }
        XCTAssertEqual(w.awakeBodyCount, 0)
        w.destroyBody(ids[0])
        for _ in 0..<240 { w.step(1 / 60.0) }
        XCTAssertEqual(w.position(ids[1]).y, 0.5, accuracy: 0.08)
        XCTAssertEqual(w.position(ids[4]).y, 3.5, accuracy: 0.15)
        let recycled = w.createBody(P2BodyDef(type: .dynamic, position: V2(5, 1)))
        XCTAssertEqual(recycled, ids[0])
    }

    func testEnlargedTreeRebuildFindsEveryOverlap() {
        var tree = P2Tree()
        defer { tree.free() }
        var boxes: [P2AABB] = []
        var proxies: [Int32] = []
        var seed: UInt32 = 7
        func next() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / Float(1 << 24)
        }
        for i in 0..<400 {
            let c = V2(next() * 50, next() * 50)
            let box = P2AABB(lower: c, upper: c + V2(0.5 + next(), 0.5 + next()))
            boxes.append(box)
            proxies.append(tree.insert(box, data: Int32(i)))
        }
        for round in 0..<20 {
            for i in 0..<boxes.count where (i + round) % 3 == 0 {
                let d = V2(next() * 4 - 2, next() * 4 - 2)
                boxes[i] = P2AABB(lower: boxes[i].lower + d, upper: boxes[i].upper + d)
                tree.enlarge(proxies[i], boxes[i])
            }
            if round % 2 == 0 { tree.rebuild() }
            for _ in 0..<20 {
                let c = V2(next() * 50, next() * 50)
                let q = P2AABB(lower: c, upper: c + V2(3, 3))
                var found = Set<Int32>()
                tree.visit(q) { found.insert($0) }
                let expected = Set(boxes.indices.filter { boxes[$0].overlaps(q) }.map { Int32($0) })
                XCTAssertTrue(expected.isSubset(of: found), "round \(round)")
            }
        }
        tree.rebuild()
        XCTAssertEqual(tree.leafCount, 400)
        XCTAssertFalse(tree.nodes[tree.root].enlarged)
    }

    func testNoAllocationsPerStep() {
        let w = P2World()
        _ = ground(w, width: 80)
        _ = pyramid(w, rows: 10)
        for _ in 0..<5 { w.step(1 / 60.0) }
        var before = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        for _ in 0..<60 { w.step(1 / 60.0) }
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &after)
        XCTAssertLessThanOrEqual(Int(after.blocks_in_use) - Int(before.blocks_in_use), 0)
    }

    func testRejectsNonFiniteInput() {
        let w = P2World()
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(.nan, .infinity)))
        XCTAssertEqual(w.addShape(b, .circle(.nan)), -1)
        XCTAssertEqual(w.addShape(b, .box(halfWidth: -1, halfHeight: 1, center: .zero, angle: 0, radius: 0)), -1)
        w.addShape(b, .circle(0.5))
        w.applyLinearImpulse(b, V2(.nan, 1))
        w.step(1 / 60.0)
        XCTAssertTrue(w.position(b).x.isFinite)
    }
}
