import XCTest
import simd
@testable import Loom3DPhysics

struct P3FuzzRandom: RandomNumberGenerator {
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

    static let extremes: [Float] = [0, -0.0, 1, -1, 0.5, 1e-7, -1e-7, 1e-30, .leastNonzeroMagnitude, .leastNormalMagnitude,
                                    1e6, -1e6, 1e12, -1e12, 1.1e12, 1e13, -1e20, 1e30, .greatestFiniteMagnitude,
                                    -.greatestFiniteMagnitude, .infinity, -.infinity, .nan, -.nan, .signalingNaN]

    mutating func float() -> Float {
        if chance(70) { return Float(Double(next() % 40_001) / 1000 - 20) }
        return P3FuzzRandom.extremes[int(0...(P3FuzzRandom.extremes.count - 1))]
    }

    mutating func positive() -> Float { chance(80) ? Float(Double(next() % 5000 + 1) / 1000) : float() }

    mutating func vector() -> V3 { chance(85) ? V3(float(), float(), float()) : V3(repeating: float()) }

    mutating func smallVector() -> V3 { chance(90) ? V3(Float(int(-50...50)) / 10, Float(int(-50...50)) / 10, Float(int(-50...50)) / 10) : vector() }

    mutating func quaternion() -> Quat {
        chance(80) ? Quat(angle: Float(int(0...628)) / 100, axis: simd_normalize(V3(1, Float(int(-5...5)), 0.5))) : Quat(vector: SIMD4(float(), float(), float(), float()))
    }

    mutating func id(_ count: Int) -> Int32 {
        switch int(0...9) {
        case 0: return -1
        case 1: return Int32.max
        case 2: return Int32.min
        case 3: return Int32(clamping: count + int(0...3))
        default: return Int32(clamping: int(0...max(0, count + 1)))
        }
    }
}

final class AdmissionFuzzTests: XCTestCase {
    static let worlds = 2500
    static let operations = 160

    func randomDefinition(_ r: inout P3FuzzRandom) -> P3WorldDef {
        var d = P3WorldDef(gravity: r.chance(80) ? V3(0, -9.81, 0) : r.vector())
        if r.chance(20) { d.contactHertz = r.float() }
        if r.chance(20) { d.jointHertz = r.float() }
        if r.chance(20) { d.maxLinearSpeed = r.float() }
        if r.chance(20) { d.workers = r.int(-4...200) }
        if r.chance(10) { d.parallelSolveBundles = r.int(-10...600) }
        if r.chance(20) {
            d.limits = [P3Limits.untrusted, .user, .app][r.int(0...2)]
            if r.chance(30) { d.limits.maxBodies = r.int(-5...40_000) }
            if r.chance(30) { d.limits.maxExtent = r.float() }
            if r.chance(30) { d.limits.maxTriangles = r.int(-5...300_000) }
            if r.chance(30) { d.limits.maxHullPoints = r.int(-5...200) }
            if r.chance(30) { d.limits.maxRestitution = r.float() }
        }
        return d
    }

    func randomGeometry(_ r: inout P3FuzzRandom) -> P3Geometry {
        switch r.int(0...6) {
        case 0: return .sphere(radius: r.positive())
        case 1: return .capsule(halfHeight: r.positive(), radius: r.positive())
        case 2: return .box(halfExtents: r.chance(80) ? V3(r.positive(), r.positive(), r.positive()) : r.vector())
        case 3:
            let n = r.chance(90) ? r.int(0...20) : r.int(0...200)
            return .hull(points: (0..<n).map { _ in r.smallVector() })
        case 4:
            let vertices = (0..<r.int(0...24)).map { _ in r.smallVector() }
            let indices = (0..<r.int(0...40)).map { _ in Int32(clamping: r.chance(90) ? r.int(-1...max(0, vertices.count)) : r.int(-100_000...100_000)) }
            return .mesh(vertices: vertices, indices: indices)
        default:
            let rows = r.chance(80) ? r.int(0...40) : r.int(-5...5000), columns = r.chance(80) ? r.int(0...40) : r.int(-5...5000)
            let expected = rows > 0 && columns > 0 && rows <= 5000 && columns <= 5000 ? rows * columns : 0
            let count = r.chance(70) ? expected : max(0, expected + r.int(-3...3))
            let heights = (0..<min(count, 4096)).map { _ in r.chance(95) ? Float(r.int(-20...20)) / 4 : r.float() }
            let cell = r.chance(80) ? V3(r.positive(), r.positive(), r.positive()) : r.vector()
            return .heightfield(heights: heights, rows: rows, columns: columns, cellSize: cell)
        }
    }

    func randomShapeDefinition(_ r: inout P3FuzzRandom) -> P3ShapeDef {
        var d = P3ShapeDef(density: r.positive(), friction: r.positive(), restitution: r.positive(), isSensor: r.chance(10), enableEvents: r.chance(50))
        if r.chance(30) { d.position = r.smallVector() }
        if r.chance(30) { d.rotation = r.quaternion() }
        if r.chance(5) { d.position = r.vector() }
        return d
    }

    func randomBody(_ r: inout P3FuzzRandom) -> P3BodyDef {
        let type: P3BodyType = [.dynamic, .dynamic, .static, .kinematic][r.int(0...3)]
        var d = P3BodyDef(type: type, position: r.chance(90) ? r.smallVector() : r.vector(), rotation: r.quaternion())
        if r.chance(20) { d.linearVelocity = r.vector() }
        if r.chance(20) { d.angularVelocity = r.vector() }
        if r.chance(10) { d.linearDamping = r.float() }
        if r.chance(10) { d.gravityScale = r.float() }
        d.bullet = r.chance(10)
        d.fixedRotation = r.chance(10)
        return d
    }

    func randomJoint(_ r: inout P3FuzzRandom, bodies: Int) -> P3JointDef {
        let types: [P3JointType] = [.ball, .hinge, .fixed, .slider, .distance, .wheel]
        var d = P3JointDef(type: types[r.int(0...(types.count - 1))], bodyA: r.id(bodies), bodyB: r.id(bodies))
        if r.chance(50) { d.worldAnchor = r.smallVector() }
        if r.chance(20) { d.worldAnchorB = r.vector() }
        if r.chance(30) { d.worldAxis = r.vector() }
        if r.chance(20) { d.localAxisA = r.vector() }
        d.enableLimit = r.chance(30)
        d.lower = r.float()
        d.upper = r.float()
        d.enableMotor = r.chance(30)
        d.motorSpeed = r.float()
        d.maxMotorForce = r.float()
        d.enableSpring = r.chance(30)
        d.hertz = r.float()
        d.dampingRatio = r.float()
        d.length = r.float()
        return d
    }

    func checkBody(_ w: P3World, _ id: Int32) {
        guard id >= 0 else { return }
        XCTAssertTrue(w.isValid(id))
        XCTAssertTrue(p3Valid(w.position(id)))
    }

    func testRandomWorldOperationsStayInBounds() {
        var cases = 0
        var created = 0
        for seed in 0..<Self.worlds {
            var r = P3FuzzRandom(UInt64(seed))
            let w = P3World(randomDefinition(&r))
            XCTAssertTrue((1...p3MaxWorkers).contains(w.def.workers))
            XCTAssertLessThanOrEqual(w.def.limits.maxBodies, P3Limits.app.maxBodies)
            w.watchdog.enabled = false
            var samples: [P3HeightSamples] = []
            var shapes: [Int32] = []
            var joints: [Int32] = []
            var bodies = 0
            for _ in 0..<Self.operations {
                cases += 1
                switch r.int(0...29) {
                case 0...4:
                    let b = w.createBody(randomBody(&r))
                    if b >= 0 { bodies = max(bodies, Int(b) + 1); created += 1 } else { XCTAssertEqual(b, -1) }
                    checkBody(w, b)
                case 5...8:
                    let s = w.addShape(r.id(bodies), randomGeometry(&r), randomShapeDefinition(&r))
                    if s >= 0 { shapes.append(s); XCTAssertTrue(w.isValid(w.shapeBody(s))) } else { XCTAssertEqual(s, -1) }
                case 9:
                    let rows = r.chance(80) ? r.int(2...70) : r.int(-3...3), columns = r.chance(80) ? r.int(2...70) : r.int(-3...3)
                    let count = rows > 0 && columns > 0 ? rows * columns + (r.chance(80) ? 0 : r.int(-2...2)) : r.int(0...8)
                    let heights = (0..<max(0, count)).map { _ in r.chance(95) ? Float(r.int(-8...8)) : r.float() }
                    let sample = P3HeightSamples(heights, columns: columns, rows: rows, step: r.chance(50) ? 0 : r.float())
                    samples.append(sample)
                    let ranges: [SIMD2<Float>]? = r.chance(70) ? nil : (0..<r.int(0...12)).map { _ in SIMD2(r.float(), r.float()) }
                    let ids = w.addHeightfield(r.id(bodies), samples: sample, cell: r.chance(80) ? V3(r.positive(), r.positive(), r.positive()) : r.vector(),
                                               definition: randomShapeDefinition(&r), initialRanges: ranges)
                    shapes.append(contentsOf: ids)
                case 10:
                    if let sample = samples.last {
                        sample.setHeight(r.chance(90) ? Float(r.int(-8...8)) : r.float(), at: r.chance(80) ? r.int(0...max(0, sample.heights.count)) : r.int(-10_000...10_000))
                    }
                    w.refitHeightfield(r.chance(80) ? (shapes.last ?? -1) : r.id(shapes.count))
                case 11, 12:
                    let j = w.createJoint(randomJoint(&r, bodies: bodies))
                    if j >= 0 { joints.append(j) } else { XCTAssertEqual(j, -1) }
                case 13:
                    let j = r.chance(70) ? (joints.randomElement(using: &r) ?? -1) : r.id(joints.count)
                    _ = w.hingeAngle(j) + w.sliderTranslation(j) + w.jointImpulse(j)
                    w.setMotorSpeed(j, r.float())
                    if r.chance(20) { w.destroyJoint(j) }
                case 14:
                    let b = r.id(bodies)
                    _ = w.bodyType(b)
                    _ = w.userData(b)
                    _ = w.transform(b)
                    _ = w.rotation(b)
                    _ = w.center(b)
                    _ = w.mass(b)
                    _ = w.linearVelocity(b)
                    _ = w.angularVelocity(b)
                    _ = w.isAwake(b)
                    _ = w.interpolatedTransform(b, alpha: r.float())
                    _ = w.inverseAngularMass(b, along: r.vector())
                case 15:
                    let b = r.id(bodies)
                    w.setLinearVelocity(b, r.vector())
                    w.setAngularVelocity(b, r.vector())
                case 16:
                    let b = r.id(bodies)
                    w.applyLinearImpulse(b, r.vector(), at: r.chance(50) ? r.vector() : nil)
                    w.applyAngularImpulse(b, r.vector())
                case 17:
                    let b = r.id(bodies)
                    w.applyForce(b, r.vector(), at: r.chance(50) ? r.vector() : nil)
                    w.applyTorque(b, r.vector())
                case 18:
                    w.setTransform(r.id(bodies), position: r.chance(80) ? r.smallVector() : r.vector(), rotation: r.quaternion())
                case 19:
                    w.setMass(r.id(bodies), mass: r.chance(70) ? r.float() : nil, inertia: r.chance(70) ? r.vector() : nil)
                case 20:
                    let b = r.id(bodies)
                    if r.chance(50) { w.wake(b) } else { w.sleep(b) }
                    if r.chance(10) { w.destroyBody(b) }
                case 21:
                    let s = r.chance(70) ? (shapes.randomElement(using: &r) ?? -1) : r.id(shapes.count)
                    _ = w.shapeBody(s)
                    _ = w.shapeUserData(s)
                    _ = w.isSensor(s)
                    _ = w.bodyOwningShape(s)
                    let event = P3ContactEvent(shapeA: s, shapeB: r.id(shapes.count), bodyA: r.id(bodies), bodyB: r.id(bodies), point: r.vector(), normal: r.vector(), speed: r.float())
                    _ = w.contactImpulse(event)
                case 22:
                    _ = w.rayCastClosest(from: r.chance(80) ? r.smallVector() : r.vector(), to: r.chance(80) ? r.smallVector() : r.vector(), mask: UInt32(truncatingIfNeeded: r.next()))
                case 23:
                    var results: [Int32] = []
                    let shape: P3QueryShape = [.sphere(radius: r.float()), .box(halfExtents: r.vector()), .capsule(halfHeight: r.float(), radius: r.float())][r.int(0...2)]
                    w.overlap(shape, at: P3Transform(p: r.chance(80) ? r.smallVector() : r.vector(), q: r.quaternion()), mask: UInt32(truncatingIfNeeded: r.next()), &results)
                    for s in results { XCTAssertTrue(w.isValid(w.shapeBody(s))) }
                case 24:
                    let shape: P3QueryShape = [.sphere(radius: r.positive()), .box(halfExtents: r.vector()), .capsule(halfHeight: r.positive(), radius: r.positive())][r.int(0...2)]
                    _ = w.shapeCast(shape, from: P3Transform(p: r.smallVector(), q: r.quaternion()), translation: r.chance(80) ? r.smallVector() : r.vector())
                case 25:
                    w.visitTouching(r.id(bodies)) { other, _, _, _ in
                        if r.chance(5) { w.destroyBody(other) }
                    }
                    w.visitContactImpulses { a, _, _ in
                        if r.chance(5) { w.destroyBody(a) }
                    }
                    _ = w.particleColliders(limit: r.int(-2...64), includeSensors: r.chance(50))
                case 26:
                    if r.chance(30) { w.def.workers = r.int(-10...1000) }
                    if r.chance(30) { w.def.gravity = r.vector() }
                    if r.chance(20) { w.def.maxLinearSpeed = r.float() }
                    if r.chance(10) { w.def.limits.maxBodies = r.int(-10...100_000) }
                    XCTAssertTrue((1...p3MaxWorkers).contains(w.def.workers))
                    XCTAssertTrue(p3Valid(w.def.gravity))
                default:
                    let dt: Float = r.chance(85) ? 1 / 60 : r.float()
                    w.step(dt, substeps: r.chance(90) ? 4 : r.int(-5...100))
                    for e in w.beginContactEvents + w.endContactEvents + w.sensorBeginEventsList + w.sensorEndEventsList {
                        _ = w.contactImpulse(e)
                    }
                }
            }
            XCTAssertLessThanOrEqual(w.bodyCount, w.def.limits.maxBodies)
        }
        XCTAssertGreaterThanOrEqual(cases, 400_000)
        XCTAssertGreaterThan(created, 10_000)
    }

    func testRejectedAdmissionsReportAReason() {
        let w = P3World()
        XCTAssertEqual(w.createBody(P3BodyDef(position: V3(.nan, 0, 0))), -1)
        XCTAssertNotNil(w.lastAdmissionError)
        let ground = w.createBody(P3BodyDef(type: .static))
        XCTAssertEqual(w.addShape(ground, .mesh(vertices: [.zero, V3(1, 0, 0), V3(0, 0, 1)], indices: [0, 1, 3])), -1)
        XCTAssertEqual(w.addShape(ground, .mesh(vertices: [.zero, V3(1, 0, 0), V3(0, 0, 1)], indices: [0, 1])), -1)
        XCTAssertEqual(w.addShape(ground, .heightfield(heights: [0, 0, 0], rows: 2, columns: 2, cellSize: V3(1, 1, 1))), -1)
        XCTAssertEqual(w.addShape(ground, .hull(points: [V3(.infinity, 0, 0), .zero, V3(0, 1, 0), V3(0, 0, 1)])), -1)
        XCTAssertGreaterThanOrEqual(w.addShape(ground, .mesh(vertices: [.zero, V3(1, 0, 0), V3(0, 0, 1)], indices: [0, 1, 2])), 0)
        XCTAssertGreaterThanOrEqual(w.addShape(ground, .heightfield(heights: [0, 0, 0, 0], rows: 2, columns: 2, cellSize: V3(1, 1, 1))), 0)
        let invalid = P3HeightSamples([0, 1, 2], columns: 2, rows: 2)
        XCTAssertEqual(invalid.columns, 0)
        XCTAssertTrue(w.addHeightfield(ground, samples: invalid, cell: V3(1, 1, 1), definition: P3ShapeDef()).isEmpty)
        XCTAssertEqual(w.createJoint(P3JointDef(type: .ball, bodyA: ground, bodyB: 99)), -1)
        XCTAssertEqual(w.shapeBody(Int32.max), -1)
        XCTAssertEqual(w.position(-5), .zero)
        w.def.workers = 0
        XCTAssertEqual(w.def.workers, 1)
        w.def.gravity = V3(.nan, 0, 0)
        XCTAssertEqual(w.def.gravity, P3WorldDef().gravity)
    }
}
