import Foundation
import simd

public struct P3ShapeCastHit: Equatable {
    public var shape: Int32
    public var body: Int32
    public var point: V3
    public var normal: V3
    public var fraction: Float
}

public enum P3QueryShape {
    case sphere(radius: Float)
    case box(halfExtents: V3)
    case capsule(halfHeight: Float, radius: Float)

    fileprivate var isValid: Bool {
        switch self {
        case let .sphere(radius): return radius >= 0 && p3Valid(radius)
        case let .box(half): return half.x >= 0 && half.y >= 0 && half.z >= 0 && p3Valid(half)
        case let .capsule(halfHeight, radius): return halfHeight >= 0 && radius >= 0 && p3Valid(halfHeight) && p3Valid(radius)
        }
    }
}

extension P3World {
    public func rayCastClosest(from p1: V3, to p2: V3, mask: UInt32 = 0xFFFF_FFFF) -> P3RayHit? {
        guard p3Valid(p1), p3Valid(p2) else { return nil }
        var best: P3RayHit?
        var maxF: Float = 1
        @inline(__always) func visit(_ s: Int32, _ limit: Float) -> Float {
            guard shapes[s].flags & P3ShapeFlags.sensor == 0, shapes[s].category & mask != 0 else { return -1 }
            guard let hit = rayCastShape(s, p1, p2, limit) else { return -1 }
            best = hit
            return hit.fraction
        }
        staticTree.rayCast(from: p1, to: p2, maxFraction: maxF) { s, m in visit(s, m) }
        if let b = best { maxF = b.fraction }
        dynamicTree.rayCast(from: p1, to: p2, maxFraction: maxF) { s, m in visit(s, m) }
        return best
    }

    func rayCastShape(_ s: Int32, _ p1: V3, _ p2: V3, _ maxF: Float) -> P3RayHit? {
        let sh = shapes[s]
        let xf = shapeTransform(s, sims[sh.body].transform)
        let a = xf.invApply(p1), b = xf.invApply(p2)
        let d = b - a
        var bestT = maxF
        var bestN = V3.zero
        var hit = false
        @inline(__always) func sphere(_ c: V3, _ r: Float) {
            let m = a - c
            let bq = dot3(m, d), cq = dot3(m, m) - r * r, dd = dot3(d, d)
            guard dd > 0 else { return }
            let disc = bq * bq - dd * cq
            guard disc >= 0 else { return }
            let t = (-bq - disc.squareRoot()) / dd
            if t >= 0 && t < bestT {
                bestT = t
                bestN = norm3(a + t * d - c)
                hit = true
            }
        }
        func triangle(_ v0: V3, _ v1: V3, _ v2: V3) {
            let e1 = v1 - v0, e2 = v2 - v0
            let pv = cross3(d, e2)
            let det = dot3(e1, pv)
            if abs(det) > 1e-12 {
                let inv = 1 / det
                let tv = a - v0
                let u = dot3(tv, pv) * inv
                let qv = cross3(tv, e1)
                let v = dot3(d, qv) * inv
                let t = dot3(e2, qv) * inv
                if u >= 0 && v >= 0 && u + v <= 1 && t >= 0 && t < bestT {
                    bestT = t
                    let n = norm3(cross3(e1, e2))
                    bestN = dot3(n, d) > 0 ? -n : n
                    hit = true
                }
            }
        }
        switch sh.kind {
        case .sphere:
            sphere(.zero, sh.radius)
        case .capsule:
            let r = sh.radius, hh = sh.halfHeight
            sphere(V3(0, hh, 0), r)
            sphere(V3(0, -hh, 0), r)
            let ax = V2C(a.x, a.z), dx = V2C(d.x, d.z)
            let qa = dx.x * dx.x + dx.y * dx.y
            if qa > 1e-12 {
                let qb = ax.x * dx.x + ax.y * dx.y
                let qc = ax.x * ax.x + ax.y * ax.y - r * r
                let disc = qb * qb - qa * qc
                if disc >= 0 {
                    let t = (-qb - disc.squareRoot()) / qa
                    let y = a.y + t * d.y
                    if t >= 0 && t < bestT && abs(y) <= hh {
                        bestT = t
                        bestN = norm3(V3(a.x + t * d.x, 0, a.z + t * d.z))
                        hit = true
                    }
                }
            }
        case .poly:
            let p = polyView(sh.poly)
            var lower: Float = 0, upper = bestT
            var normal = V3.zero
            var inside = true
            for f in 0..<p.fCount {
                let pl = p.planes[f]
                let n = V3(pl.x, pl.y, pl.z)
                let num = pl.w - dot3(n, a)
                let den = dot3(n, d)
                if den == 0 {
                    if num < 0 { inside = false; break }
                } else if den < 0 && num < lower * den {
                    lower = num / den
                    normal = n
                } else if den > 0 && num < upper * den {
                    upper = num / den
                }
                if upper < lower { inside = false; break }
            }
            if inside && lenSq3(normal) > 0 && lower < bestT {
                bestT = lower
                bestN = normal
                hit = true
            }
        case .triangle:
            let p = polyView(sh.poly)
            let v0 = p.verts[0], v1 = p.verts[1], v2 = p.verts[2]
            triangle(v0, v1, v2)
        case .heightfield:
            if let patch = heightfieldPatch(sh.poly) {
                patch.ray(from: a, direction: d, limit: maxF) { v0, v1, v2 in
                    triangle(v0, v1, v2)
                    return bestT
                }
            }
        }
        guard hit else { return nil }
        let point = p1 + bestT * (p2 - p1)
        return P3RayHit(shape: s, body: sh.body, point: point, normal: rotate(xf.q, bestN), fraction: bestT)
    }

    @inline(__always) func V2C(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2(x, y) }

    func queryProxy(_ q: P3QueryShape, _ storage: UnsafeMutablePointer<V3>) -> P3Proxy {
        switch q {
        case let .sphere(r): return P3Proxy(point: .zero, radius: max(0, r))
        case let .capsule(hh, r): return P3Proxy(segment: V3(0, hh, 0), V3(0, -hh, 0), radius: max(0, r))
        case let .box(h):
            var k = 0
            for x in [-h.x, h.x] { for y in [-h.y, h.y] { for z in [-h.z, h.z] { storage[k] = V3(x, y, z); k += 1 } } }
            return P3Proxy(verts: UnsafePointer(storage), count: 8, radius: 0)
        }
    }

    public func overlap(_ shape: P3QueryShape, at xf: P3Transform, mask: UInt32 = 0xFFFF_FFFF, _ results: inout [Int32]) {
        results.removeAll(keepingCapacity: true)
        guard shape.isValid, p3Valid(xf.p), p3Valid(xf.q) else { return }
        withUnsafeTemporaryAllocation(of: V3.self, capacity: 8) { storage in
            let proxy = queryProxy(shape, storage.baseAddress!)
            let box = proxy.bounds(in: xf)
            var found: [Int32] = []
            @inline(__always) func visit(_ s: Int32) {
                guard shapes[s].category & mask != 0 else { return }
                let other = shapeTransform(s, sims[shapes[s].body].transform)
                var overlaps = false
                visitProxies(s, bounds: proxy.bounds(in: other.invMul(xf))) { target in
                    guard !overlaps else { return }
                    let out = p3Distance(proxy, target, xf.invMul(other))
                    overlaps = out.overlap || out.distance <= 0
                }
                if overlaps { found.append(s) }
            }
            staticTree.visit(box) { visit($0) }
            dynamicTree.visit(box) { visit($0) }
            results.append(contentsOf: found.sorted())
        }
    }

    public func shapeCast(_ shape: P3QueryShape, from xf: P3Transform, translation: V3, mask: UInt32 = 0xFFFF_FFFF) -> P3ShapeCastHit? {
        shapeCast(shape, from: xf, translation: translation, mask: mask, ignoringSeparatingInitialHits: false)
    }

    package func shapeCast(_ shape: P3QueryShape, from xf: P3Transform, translation: V3, mask: UInt32, ignoringSeparatingInitialHits: Bool) -> P3ShapeCastHit? {
        guard p3Valid(translation), p3Valid(xf.p), p3Valid(xf.q), shape.isValid else { return nil }
        return withUnsafeTemporaryAllocation(of: V3.self, capacity: 8) { storage in
            let proxy = queryProxy(shape, storage.baseAddress!)
            let start = proxy.bounds(in: xf)
            let box = start.union(P3AABB(lower: start.lower + translation, upper: start.upper + translation))
            var best: P3ShapeCastHit?
            let len = len3(translation)
            guard len > 1e-9 else { return nil }
            @inline(__always) func visit(_ s: Int32) {
                guard shapes[s].category & mask != 0, shapes[s].flags & P3ShapeFlags.sensor == 0 else { return }
                let other = shapeTransform(s, sims[shapes[s].body].transform)
                visitProxies(s, bounds: proxy.bounds(in: other.invMul(xf)).inflated(p3LinearSlop),
                             translation: invRotate(other.q, translation)) { otherProxy in
                    var t: Float = 0
                    let limit = best?.fraction ?? 1
                    for _ in 0..<30 {
                        let cur = P3Transform(p: xf.p + translation * t, q: xf.q)
                        let out = p3Distance(proxy, otherProxy, cur.invMul(other))
                        if out.overlap || out.distance <= p3LinearSlop {
                            if t <= limit {
                                let n = rotate(cur.q, out.normal)
                                if t == 0 && ignoringSeparatingInitialHits && dot3(translation, n) <= 1e-5 * len { return }
                                best = P3ShapeCastHit(shape: s, body: shapes[s].body, point: cur.apply(out.pointB), normal: -n, fraction: t)
                            }
                            return
                        }
                        let n = rotate(cur.q, out.normal)
                        let approach = dot3(translation, n)
                        if approach <= 1e-9 { return }
                        t += (out.distance - 0.5 * p3LinearSlop) / approach
                        if t > limit { return }
                    }
                }
            }
            staticTree.visit(box) { visit($0) }
            dynamicTree.visit(box) { visit($0) }
            return best
        }
    }
}

extension P3World {
    public func bodyOwningShape(_ shape: Int32) -> Int32 { shapeBody(shape) }

    public func particleColliders(limit: Int, includeSensors: Bool = false)
        -> [(pose: P3Transform, half: V3, radius: Float, category: UInt32, mask: UInt32, sensor: Bool, body: Int32)] {
        guard limit > 0 else { return [] }
        var output: [(P3Transform, V3, Float, UInt32, UInt32, Bool, Int32)] = []
        for i in 0..<shapes.count {
            let shape = shapes[i]
            guard shape.flags & P3ShapeFlags.alive != 0, shape.mask != 0 else { continue }
            let sensor = shape.flags & P3ShapeFlags.sensor != 0
            if sensor && !includeSensors { continue }
            var pose = shapeTransform(Int32(i), sims[shape.body].transform)
            var radius: Float = 0
            let half: V3
            switch shape.kind {
            case .sphere, .capsule:
                half = V3(0, shape.halfHeight, 0)
                radius = shape.radius
            case .poly, .triangle, .heightfield:
                let box = localBounds(kind: shape.kind, poly: shape.poly)
                pose.p = pose.apply(box.center)
                half = box.extents
            }
            output.append((pose, half, radius, shape.category, shape.mask, sensor, shape.body))
            if output.count >= limit { break }
        }
        return output
    }
}
