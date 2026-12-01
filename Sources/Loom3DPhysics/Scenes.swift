import Foundation
import simd

public enum P3Scenes {
    public struct Random {
        var state: UInt64
        public init(_ seed: UInt64) { state = seed }
        public mutating func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        public mutating func range(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * next() }
    }

    @discardableResult
    public static func ground(_ w: P3World, halfSize: Float = 50) -> Int32 {
        let g = w.createBody(P3BodyDef(type: .static, position: V3(0, -1, 0)))
        w.addShape(g, .box(halfExtents: V3(halfSize, 1, halfSize)))
        return g
    }

    public static func tower(_ w: P3World, height: Int, half: Float = 0.5, x: Float = 0) -> [Int32] {
        guard (0...w.def.limits.maxBodies).contains(height), p3Valid(half), half > 0, p3Valid(x) else { return [] }
        var out: [Int32] = []
        for i in 0..<height {
            let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(x, half + Float(i) * 2 * half, 0)))
            w.addShape(b, .box(halfExtents: V3(repeating: half)))
            out.append(b)
        }
        return out
    }

    public static func pyramid(_ w: P3World, rows: Int, half: Float = 0.5) -> [Int32] {
        guard (0...w.def.limits.maxBodies).contains(rows), rows * (rows + 1) / 2 <= w.def.limits.maxBodies, p3Valid(half), half > 0 else { return [] }
        var out: [Int32] = []
        for row in 0..<rows {
            let count = rows - row
            for i in 0..<count {
                let x = (Float(i) - Float(count - 1) * 0.5) * 2 * half
                let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(x, half + Float(row) * 2 * half, 0)))
                w.addShape(b, .box(halfExtents: V3(repeating: half)))
                out.append(b)
            }
        }
        return out
    }

    public static func squarePyramid(_ w: P3World, levels: Int, half: Float = 0.5) -> [Int32] {
        guard (0...64).contains(levels), levels * (levels + 1) * (2 * levels + 1) / 6 <= w.def.limits.maxBodies, p3Valid(half), half > 0 else { return [] }
        var out: [Int32] = []
        for level in 0..<levels {
            let n = levels - level
            for i in 0..<n {
                for k in 0..<n {
                    let x = (Float(i) - Float(n - 1) * 0.5) * 2 * half
                    let z = (Float(k) - Float(n - 1) * 0.5) * 2 * half
                    let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(x, half + Float(level) * 2 * half, z)))
                    w.addShape(b, .box(halfExtents: V3(repeating: half)))
                    out.append(b)
                }
            }
        }
        return out
    }

    public static func heightfieldGround(_ w: P3World, cells: Int = 32, size: Float = 40) -> Int32 {
        guard cells > 0, cells <= w.def.limits.maxTriangles / 2 / cells,
              p3Valid(size), size > 0 else { return w.rejectAdmission("Invalid heightfield dimensions or size") }
        let n = cells + 1
        var heights = [Float](repeating: 0, count: n * n)
        for r in 0..<n {
            for c in 0..<n {
                heights[r * n + c] = 0.6 * sin(Float(r) * 0.35) * cos(Float(c) * 0.3)
            }
        }
        let cell = size / Float(cells)
        let g = w.createBody(P3BodyDef(type: .static, position: V3(-size / 2, 0, -size / 2)))
        w.addShape(g, .heightfield(heights: heights, rows: n, columns: n, cellSize: V3(cell, 1, cell)))
        return g
    }

    public static func walls(_ w: P3World, half: Float, height: Float) {
        let g = w.createBody(P3BodyDef(type: .static))
        let t: Float = 0.5
        w.addShape(g, .box(halfExtents: V3(t, height, half)), { var d = P3ShapeDef(); d.position = V3(half + t, height, 0); return d }())
        w.addShape(g, .box(halfExtents: V3(t, height, half)), { var d = P3ShapeDef(); d.position = V3(-half - t, height, 0); return d }())
        w.addShape(g, .box(halfExtents: V3(half, height, t)), { var d = P3ShapeDef(); d.position = V3(0, height, half + t); return d }())
        w.addShape(g, .box(halfExtents: V3(half, height, t)), { var d = P3ShapeDef(); d.position = V3(0, height, -half - t); return d }())
    }

    public static func hullPoints(_ rng: inout Random, radius: Float) -> [V3] {
        var pts: [V3] = []
        for _ in 0..<12 {
            let d = norm3(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)))
            pts.append(d * radius * rng.range(0.7, 1))
        }
        return pts
    }

    public static func mixed(_ w: P3World, count: Int, seed: UInt64 = 7, area: Float = 12) -> [Int32] {
        guard count > 0, count <= w.def.limits.maxBodies else { return [] }
        var rng = Random(seed)
        var out: [Int32] = []
        let per = Int(ceil(Float(count).squareRoot() * 0.6))
        let spacing: Float = 1.3
        var i = 0
        var layer = 0
        while i < count {
            for x in 0..<per {
                for z in 0..<per where i < count {
                    let p = V3((Float(x) - Float(per - 1) * 0.5) * spacing + rng.range(-0.1, 0.1), 1.5 + Float(layer) * spacing, (Float(z) - Float(per - 1) * 0.5) * spacing + rng.range(-0.1, 0.1))
                    let q = simd_quatf(angle: rng.range(0, 3), axis: norm3(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) + V3(0, 0.01, 0)))
                    let b = w.createBody(P3BodyDef(type: .dynamic, position: p, rotation: q))
                    switch i % 4 {
                    case 0: w.addShape(b, .box(halfExtents: V3(rng.range(0.25, 0.5), rng.range(0.25, 0.5), rng.range(0.25, 0.5))))
                    case 1: w.addShape(b, .sphere(radius: rng.range(0.25, 0.5)))
                    case 2: w.addShape(b, .capsule(halfHeight: rng.range(0.15, 0.3), radius: rng.range(0.2, 0.3)))
                    default: w.addShape(b, .hull(points: hullPoints(&rng, radius: rng.range(0.35, 0.5))))
                    }
                    out.append(b)
                    i += 1
                }
            }
            layer += 1
        }
        _ = area
        return out
    }
}
