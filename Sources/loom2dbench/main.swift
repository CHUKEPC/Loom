import Foundation
import Loom2D

struct Result {
    var name: String
    var bodies: Int
    var steps: Int
    var avg: Double
    var median: Double
    var minStep: Double
    var instructions: Double
    var p95: Double
    var maxStep: Double
    var awake: Int
    var allocations: Int
    var bytesPerBody: Int
    var steadyAllocations: Int
    var perAwake: Double
}

func ground(_ w: P2World, width: Float) {
    let g = w.createBody(P2BodyDef(type: .static))
    w.addShape(g, .box(halfWidth: width / 2, halfHeight: 0.5, center: V2(0, -0.5), angle: 0, radius: 0))
}

func largePyramid(_ rows: Int) -> P2World {
    let w = P2World()
    ground(w, width: Float(rows) * 2 + 20)
    let h: Float = 0.5
    for row in 0..<rows {
        let count = rows - row
        for i in 0..<count {
            let x = (Float(i) - Float(count - 1) / 2) * 1.0
            let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(x, h + Float(row))))
            w.addShape(b, .box(halfWidth: h, halfHeight: h, center: .zero, angle: 0, radius: 0))
        }
    }
    return w
}

func manyBodies(_ n: Int) -> P2World {
    let w = P2World()
    let side = Float(n).squareRoot() * 0.9
    let g = w.createBody(P2BodyDef(type: .static))
    w.addShape(g, .box(halfWidth: side, halfHeight: 0.5, center: V2(0, -0.5), angle: 0, radius: 0))
    w.addShape(g, .box(halfWidth: 0.5, halfHeight: side * 2, center: V2(-side, side * 2), angle: 0, radius: 0))
    w.addShape(g, .box(halfWidth: 0.5, halfHeight: side * 2, center: V2(side, side * 2), angle: 0, radius: 0))
    let columns = Int(side * 2 / 0.9) - 1
    for i in 0..<n {
        let x = -side + 0.9 + Float(i % columns) * 0.9
        let y = 0.6 + Float(i / columns) * 0.9
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(x, y), angle: Float(i) * 0.37))
        switch i % 3 {
        case 0: w.addShape(b, .circle(0.3))
        case 1: w.addShape(b, .box(halfWidth: 0.3, halfHeight: 0.25, center: .zero, angle: 0, radius: 0))
        default: w.addShape(b, .capsule(V2(-0.2, 0), V2(0.2, 0), radius: 0.15))
        }
    }
    return w
}

func tumbler(_ n: Int) -> P2World {
    let w = P2World()
    var d = P2BodyDef(type: .kinematic, position: V2(0, 10))
    d.angularVelocity = 0.25 * Float.pi / 3
    let t = w.createBody(d)
    w.addShape(t, .box(halfWidth: 0.5, halfHeight: 10, center: V2(10, 0), angle: 0, radius: 0))
    w.addShape(t, .box(halfWidth: 0.5, halfHeight: 10, center: V2(-10, 0), angle: 0, radius: 0))
    w.addShape(t, .box(halfWidth: 10, halfHeight: 0.5, center: V2(0, 10), angle: 0, radius: 0))
    w.addShape(t, .box(halfWidth: 10, halfHeight: 0.5, center: V2(0, -10), angle: 0, radius: 0))
    for i in 0..<n {
        let b = w.createBody(P2BodyDef(type: .dynamic, position: V2(-8 + Float(i % 40) * 0.4, 2 + Float(i / 40) * 0.4)))
        w.addShape(b, .box(halfWidth: 0.125, halfHeight: 0.125, center: .zero, angle: 0, radius: 0))
    }
    return w
}

func jointGrid(_ n: Int) -> P2World {
    let w = P2World()
    var bodies: [Int32] = []
    for k in 0..<n {
        for i in 0..<n {
            let type: P2BodyType = (k >= n / 2 - 3 && k <= n / 2 + 3 && i == 0) ? .static : .dynamic
            let b = w.createBody(P2BodyDef(type: type, position: V2(Float(k), -Float(i))))
            var sd = P2ShapeDef()
            sd.categoryBits = 2
            sd.maskBits = 1
            w.addShape(b, .circle(0.4), sd)
            if i > 0 {
                var jd = P2JointDef(type: .revolute, bodyA: bodies[k * n + i - 1], bodyB: b)
                jd.localAnchorA = V2(0, -0.5)
                jd.localAnchorB = V2(0, 0.5)
                w.createJoint(jd)
            }
            if k > 0 {
                var jd = P2JointDef(type: .revolute, bodyA: bodies[(k - 1) * n + i], bodyB: b)
                jd.localAnchorA = V2(0.5, 0)
                jd.localAnchorB = V2(-0.5, 0)
                w.createJoint(jd)
            }
            bodies.append(b)
        }
    }
    return w
}

func blocks() -> Int {
    var s = malloc_statistics_t()
    malloc_zone_statistics(nil, &s)
    return Int(s.blocks_in_use)
}

func instructions() -> UInt64 {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return r == 0 ? info.ri_instructions : 0
}

func run(_ name: String, _ make: () -> P2World, steps: Int, hz: Float, substeps: Int) -> Result {
    let w = make()
    w.def.workers = workers
    w.profiling = CommandLine.arguments.contains("--phases")
    var phases = P2Profile()
    let dt = 1 / hz
    for _ in 0..<2 { w.step(dt, substeps: substeps) }
    var times = [Double](repeating: 0, count: steps)
    let warm = min(10, steps / 4)
    var startBlocks = 0
    var startInstructions: UInt64 = 0
    var awakeSum = 0
    var halfBlocks = 0
    for s in 0..<steps {
        if s == warm { startBlocks = blocks(); startInstructions = instructions() }
        if s == (warm + steps) / 2 { halfBlocks = blocks() }
        if s >= warm { awakeSum += w.awakeBodyCount }
        let t0 = DispatchTime.now().uptimeNanoseconds
        w.step(dt, substeps: substeps)
        let t1 = DispatchTime.now().uptimeNanoseconds
        times[s] = Double(t1 - t0) / 1e6
        if traceEvery > 0 && s % traceEvery == 0 { print("    step \(s) awake \(w.awakeBodyCount) contacts \(w.contactCount) ms \(times[s])") }
        if w.profiling {
            phases.pairs += w.profile.pairs; phases.collide += w.profile.collide; phases.solve += w.profile.solve
            phases.finalize += w.profile.finalize; phases.continuous += w.profile.continuous; phases.sleep += w.profile.sleep
        }
    }
    if w.profiling {
        let n = Double(steps)
        print(String(format: "  %@ phases ms: pairs %.3f collide %.3f solve %.3f finalize %.3f continuous %.3f sleep %.3f", name, phases.pairs / n, phases.collide / n, phases.solve / n, phases.finalize / n, phases.continuous / n, phases.sleep / n))
    }
    if CommandLine.arguments.contains("--memory") {
        print("  " + w.memoryReport.filter { $0.1 > 4096 }.sorted { $0.1 > $1.1 }.map { "\($0.0) \($0.1 / 1024)K" }.joined(separator: ", "))
    }
    if CommandLine.arguments.contains("--stats") {
        let st = w.solverStats
        print("  \(name) contacts \(w.contactCount) touching \(st.touching) one-point \(st.onePoint) bundles \(st.bundles) filled lanes \(st.bundleLanes)")
    }
    let endBlocks = blocks()
    let allocations = max(0, endBlocks - startBlocks)
    let steadyAllocations = max(0, endBlocks - halfBlocks)
    let instr = Double(instructions() - startInstructions) / Double(steps - warm)
    let sorted = times.sorted()
    let avg = times.reduce(0, +) / Double(times.count)
    return Result(name: name, bodies: w.bodyCount, steps: steps, avg: avg, median: sorted[sorted.count / 2], minStep: sorted[0], instructions: instr, p95: sorted[Int(Double(sorted.count) * 0.95)], maxStep: sorted.last ?? 0, awake: w.awakeBodyCount, allocations: allocations, bytesPerBody: w.memoryBytes / max(1, w.bodyCount), steadyAllocations: steadyAllocations, perAwake: awakeSum > 0 ? (instructions() > 0 ? instr * Double(steps - warm) / Double(awakeSum) : 0) : 0)
}

let args = CommandLine.arguments
let traceEvery = args.firstIndex(of: "--trace").map { Int(args[$0 + 1]) ?? 0 } ?? 0
let quick = args.contains("--quick")
let filter = args.firstIndex(of: "--only").map { args[$0 + 1] }
let workers = args.firstIndex(of: "--threads").map { Int(args[$0 + 1]) ?? 1 } ?? 1
let stepsOverride = args.firstIndex(of: "--steps").map { Int(args[$0 + 1]) ?? 500 }
let steps = stepsOverride ?? (quick ? 120 : 500)
let scenes: [(String, () -> P2World, Int, Float)] = [
    ("large pyramid 20 rows (60 Hz x4)", { largePyramid(20) }, steps, 60),
    ("large pyramid 100 rows (60 Hz x4)", { largePyramid(100) }, quick ? 60 : 200, 60),
    ("many bodies 1000 (120 Hz x4)", { manyBodies(1000) }, steps, 120),
    ("many bodies 1000 (60 Hz x4)", { manyBodies(1000) }, steps, 60),
    ("many bodies 5000 (120 Hz x4)", { manyBodies(5000) }, quick ? 60 : 200, 120),
    ("tumbler 2000 (60 Hz x4)", { tumbler(2000) }, quick ? 120 : 300, 60),
    ("joint grid 40x40 (60 Hz x4)", { jointGrid(40) }, quick ? 60 : 200, 60),
]
print("| Scene | Bodies | Steps | Avg ms | Median ms | Min ms | p95 ms | Max ms | M instr/step | Awake at end | Allocations in steps | Allocations in the last half | Bytes per body | Instr per awake body-step |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
let repeats = args.firstIndex(of: "--repeat").map { Int(args[$0 + 1]) ?? 1 } ?? 1
for (name, make, n, hz) in scenes where filter.map({ name.contains($0) }) ?? true {
    for _ in 1..<max(1, repeats) { _ = run(name, make, steps: stepsOverride ?? n, hz: hz, substeps: 4) }
    let r = run(name, make, steps: stepsOverride ?? n, hz: hz, substeps: 4)
    print(String(format: "| %@ | %d | %d | %.3f | %.3f | %.3f | %.3f | %.3f | %.2f | %d | %d | %d | %d | %.0f |", r.name, r.bodies, r.steps, r.avg, r.median, r.minStep, r.p95, r.maxStep, r.instructions / 1e6, r.awake, r.allocations, r.steadyAllocations, r.bytesPerBody, r.perAwake))
}
