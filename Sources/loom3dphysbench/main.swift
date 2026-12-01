import Foundation
import Loom3DPhysics

struct Result {
    var name: String
    var bodies: Int
    var steps: Int
    var avg: Double
    var median: Double
    var p95: Double
    var maxStep: Double
    var instructions: Double
    var awake: Int
    var allocations: Int
    var steadyAllocations: Int
    var bytesPerBody: Int
    var contacts: Int
    var note: String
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

func mixedWorld(_ n: Int, heightfield: Bool) -> (P3World, [Int32]) {
    let w = P3World()
    if heightfield { _ = P3Scenes.heightfieldGround(w, cells: 32, size: 40) } else { P3Scenes.ground(w, halfSize: 30) }
    P3Scenes.walls(w, half: 13, height: 6)
    let b = P3Scenes.mixed(w, count: n)
    return (w, b)
}

func pyramidWorld(_ rows: Int) -> (P3World, [Int32]) {
    let w = P3World()
    P3Scenes.ground(w)
    return (w, P3Scenes.pyramid(w, rows: rows))
}

func squarePyramidWorld(_ levels: Int) -> (P3World, [Int32]) {
    let w = P3World()
    P3Scenes.ground(w)
    return (w, P3Scenes.squarePyramid(w, levels: levels))
}

func towerWorld(_ h: Int) -> (P3World, [Int32]) {
    let w = P3World()
    P3Scenes.ground(w)
    return (w, P3Scenes.tower(w, height: h))
}

func chainWorld(_ n: Int) -> (P3World, [Int32]) {
    let w = P3World()
    P3Scenes.ground(w)
    var out: [Int32] = []
    for k in 0..<n {
        let x0 = Float(k) * 2 - Float(n)
        let anchor = w.createBody(P3BodyDef(type: .static, position: V3(x0, 12, 0)))
        var prev = anchor
        for i in 0..<20 {
            let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(x0, 12, Float(i + 1) * 0.5)))
            w.addShape(b, .capsule(halfHeight: 0.15, radius: 0.1), P3ShapeDef(density: 1))
            var jd = P3JointDef(type: i % 2 == 0 ? .ball : .hinge, bodyA: prev, bodyB: b)
            jd.worldAnchor = V3(x0, 12, Float(i) * 0.5 + 0.25)
            jd.worldAxis = V3(1, 0, 0)
            w.createJoint(jd)
            prev = b
            out.append(b)
        }
    }
    return (w, out)
}

func run(_ name: String, _ make: () -> (P3World, [Int32]), steps: Int, hz: Float, check: ((P3World, [Int32]) -> String)? = nil) -> Result {
    let (w, bodies) = make()
    w.def.workers = workers
    if let k = args.firstIndex(of: "--solve-min") { w.def.parallelSolveBundles = Int(args[k + 1]) ?? 512 }
    w.watchdog.enabled = false
    w.profiling = args.contains("--phases")
    var phases = P3Profile()
    let dt = 1 / hz
    var times = [Double](repeating: 0, count: steps)
    let warm = min(10, steps / 4)
    var startBlocks = 0, halfBlocks = 0
    var startInstructions: UInt64 = 0
    for s in 0..<steps {
        if s == warm { startBlocks = blocks(); startInstructions = instructions() }
        if s == (warm + steps) / 2 { halfBlocks = blocks() }
        let t0 = DispatchTime.now().uptimeNanoseconds
        w.step(dt, substeps: 4)
        times[s] = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        if traceEvery > 0 && s % traceEvery == 0 { print("    step \(s) awake \(w.awakeBodyCount) contacts \(w.contactCount) touching \(w.touchingContactCount) ms \(String(format: "%.3f", times[s]))") }
        if w.profiling {
            phases.pairs += w.profile.pairs; phases.collide += w.profile.collide; phases.solve += w.profile.solve
            phases.finalize += w.profile.finalize; phases.continuous += w.profile.continuous; phases.sleep += w.profile.sleep
        }
    }
    if w.profiling {
        let n = Double(steps)
        print(String(format: "  %@ phases ms: pairs %.3f collide %.3f solve %.3f finalize %.3f continuous %.3f sleep %.3f", name, phases.pairs / n, phases.collide / n, phases.solve / n, phases.finalize / n, phases.continuous / n, phases.sleep / n))
    }
    if args.contains("--memory") {
        print("  " + w.memoryReport.filter { $0.1 > 4096 }.sorted { $0.1 > $1.1 }.map { "\($0.0) \($0.1 / 1024)K" }.joined(separator: ", "))
    }
    let endBlocks = blocks()
    let instr = Double(instructions() - startInstructions) / Double(steps - warm)
    let sorted = times[warm...].sorted()
    let avg = times[warm...].reduce(0, +) / Double(steps - warm)
    return Result(name: name, bodies: w.bodyCount, steps: steps, avg: avg, median: sorted[sorted.count / 2], p95: sorted[Int(Double(sorted.count) * 0.95)], maxStep: sorted.last ?? 0,
                  instructions: instr, awake: w.awakeBodyCount, allocations: max(0, endBlocks - startBlocks), steadyAllocations: max(0, endBlocks - halfBlocks),
                  bytesPerBody: w.memoryBytes / max(1, w.bodyCount), contacts: w.touchingContactCount, note: check?(w, bodies) ?? "")
}

func stackCheck(_ w: P3World, _ bodies: [Int32]) -> String {
    var maxDrift: Float = 0
    var topY: Float = -.infinity
    for b in bodies {
        let p = w.position(b)
        maxDrift = max(maxDrift, max(abs(p.x * 2 - (p.x * 2).rounded()) / 2, abs(p.z * 2 - (p.z * 2).rounded()) / 2))
        topY = max(topY, p.y)
    }
    return String(format: "top y %.3f, max xz drift %.3f", topY, maxDrift)
}

let args = CommandLine.arguments
let traceEvery = args.firstIndex(of: "--trace").map { Int(args[$0 + 1]) ?? 0 } ?? 0
let quick = args.contains("--quick")
let filter = args.firstIndex(of: "--only").map { args[$0 + 1] }
let workers = args.firstIndex(of: "--threads").map { Int(args[$0 + 1]) ?? 1 } ?? 4
let stepsOverride = args.firstIndex(of: "--steps").map { Int(args[$0 + 1]) ?? 300 }
let scenes: [(String, () -> (P3World, [Int32]), Int, Float, ((P3World, [Int32]) -> String)?)] = [
    ("mixed 1000 (60 Hz x4)", { mixedWorld(1000, heightfield: false) }, quick ? 120 : 300, 60, nil),
    ("mixed 1000 on heightfield (60 Hz x4)", { mixedWorld(1000, heightfield: true) }, quick ? 120 : 300, 60, nil),
    ("tower 20 (60 Hz x4)", { towerWorld(20) }, quick ? 120 : 600, 60, stackCheck),
    ("pyramid 20 rows (60 Hz x4)", { pyramidWorld(20) }, quick ? 120 : 600, 60, stackCheck),
    ("square pyramid 10 levels (60 Hz x4)", { squarePyramidWorld(10) }, quick ? 120 : 300, 60, stackCheck),
    ("joint chains 20x20 (60 Hz x4)", { chainWorld(20) }, quick ? 120 : 300, 60, nil),
]
print("| Scene | Bodies | Steps | Avg ms | Median ms | p95 ms | Max ms | M instr/step | Awake at end | Touching | Allocations in steps | In the last half | Bytes per body | Check |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for (name, make, n, hz, check) in scenes where filter.map({ name.contains($0) }) ?? true {
    let r = run(name, make, steps: stepsOverride ?? n, hz: hz, check: check)
    print(String(format: "| %@ | %d | %d | %.3f | %.3f | %.3f | %.3f | %.2f | %d | %d | %d | %d | %d | %@ |", r.name, r.bodies, r.steps, r.avg, r.median, r.p95, r.maxStep, r.instructions / 1e6, r.awake, r.contacts, r.allocations, r.steadyAllocations, r.bytesPerBody, r.note))
}
