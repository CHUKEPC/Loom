import Foundation
import simd

struct P3ManifoldPoint {
    var anchorA: V3 = .zero
    var anchorB: V3 = .zero
    var separation: Float = 0
    var normalImpulse: Float = 0
    var maxNormalImpulse: Float = 0
    var id: UInt32 = 0
}

struct P3Manifold {
    var normal: V3 = .zero
    var frictionImpulse: V3 = .zero
    var p0 = P3ManifoldPoint()
    var p1 = P3ManifoldPoint()
    var p2 = P3ManifoldPoint()
    var p3 = P3ManifoldPoint()
    var twistImpulse: Float = 0
    var count: Int32 = 0

    @inline(__always) func point(_ i: Int) -> P3ManifoldPoint {
        switch i {
        case 0: return p0
        case 1: return p1
        case 2: return p2
        default: return p3
        }
    }

    @inline(__always) mutating func setPoint(_ i: Int, _ p: P3ManifoldPoint) {
        switch i {
        case 0: p0 = p
        case 1: p1 = p
        case 2: p2 = p
        default: p3 = p
        }
    }
}

struct P3PolyView {
    var verts: UnsafePointer<V3>
    var planes: UnsafePointer<SIMD4<Float>>
    var faces: UnsafePointer<P3Face>
    var faceVerts: UnsafePointer<Int32>
    var edges: UnsafePointer<P3Edge>
    var vCount: Int
    var fCount: Int
    var eCount: Int
    var flat: Bool
    var centroid: V3
}

struct P3SatCache {
    var feature: UInt32 = 0
    var q = SIMD4<Float>()
    var p = V3.zero
}

struct P3ClipVertex {
    var p: V3
    var key: UInt32
    var sep: Float = 0
}

final class P3Scratch {
    let verts = UnsafeMutablePointer<V3>.allocate(capacity: p3MaxPolyVertices)
    let planes = UnsafeMutablePointer<SIMD4<Float>>.allocate(capacity: p3MaxPolyFaces)
    let clipA = UnsafeMutablePointer<P3ClipVertex>.allocate(capacity: 4 * p3MaxPolyVertices)
    let clipB = UnsafeMutablePointer<P3ClipVertex>.allocate(capacity: 4 * p3MaxPolyVertices)
    var terrainPoints = Array(repeating: P3ClipVertex(p: .zero, key: 0), count: 32)
    let triVerts = UnsafeMutablePointer<V3>.allocate(capacity: 3)
    let triPlanes = UnsafeMutablePointer<SIMD4<Float>>.allocate(capacity: 2)
    var gaussCross = [V3](repeating: .zero, count: 4 * p3MaxPolyVertices)
    var gaussProjection = [Float](repeating: 0, count: p3MaxPolyFaces)

    deinit {
        verts.deallocate(); planes.deallocate(); clipA.deallocate(); clipB.deallocate(); triVerts.deallocate(); triPlanes.deallocate()
    }
}

struct P3LocalPoint {
    var p: V3
    var separation: Float
    var id: UInt32
}

struct P3LocalManifold {
    var normal = V3.zero
    var p0 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p1 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p2 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p3 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var count = 0

    @inline(__always) mutating func add(_ p: V3, _ s: Float, _ id: UInt32) {
        let x = P3LocalPoint(p: p, separation: s, id: id)
        switch count {
        case 0: p0 = x
        case 1: p1 = x
        case 2: p2 = x
        case 3: p3 = x
        default: return
        }
        count += 1
    }

    @inline(__always) func point(_ i: Int) -> P3LocalPoint {
        switch i {
        case 0: return p0
        case 1: return p1
        case 2: return p2
        default: return p3
        }
    }
}

@inline(__always) func p3PolyProxy(_ v: P3PolyView) -> P3Proxy { P3Proxy(verts: v.verts, count: v.vCount, radius: 0) }

enum P3Collide {
    static func spheres(_ rA: Float, _ cB: V3, _ rB: Float) -> P3LocalManifold {
        var m = P3LocalManifold()
        let d = len3(cB)
        let sep = d - rA - rB
        guard sep <= p3SpeculativeDistance else { return m }
        let n = d > 1e-9 ? cB / d : V3(0, 1, 0)
        m.normal = n
        let pA = n * rA, pB = cB - n * rB
        m.add((pA + pB) * 0.5, sep, 0)
        return m
    }

    static func sphereSegment(_ rA: Float, _ s0: V3, _ s1: V3, _ rB: Float) -> P3LocalManifold {
        let q = closestOnSegment(.zero, s0, s1)
        return spheres(rA, q, rB)
    }

    static func segments(_ a0: V3, _ a1: V3, _ rA: Float, _ b0: V3, _ b1: V3, _ rB: Float) -> P3LocalManifold {
        var m = P3LocalManifold()
        let dA = a1 - a0, dB = b1 - b0
        let lA = len3(dA), lB = len3(dB)
        if lA > 1e-6 && lB > 1e-6 {
            let uA = dA / lA, uB = dB / lB
            if abs(dot3(uA, uB)) > 0.995 {
                let ref = uA
                var t0 = dot3(b0 - a0, ref), t1 = dot3(b1 - a0, ref)
                if t0 > t1 { swap(&t0, &t1) }
                let lo = max(0, t0), hi = min(lA, t1)
                if hi - lo > 1e-3 {
                    for k in 0..<2 {
                        let t = k == 0 ? lo : hi
                        let pa = a0 + ref * t
                        let pb = closestOnLine(pa, b0, uB)
                        let delta = pb - pa
                        let d = len3(delta)
                        let sep = d - rA - rB
                        if sep > p3SpeculativeDistance { continue }
                        let n = d > 1e-9 ? delta / d : anyPerpendicular(ref)
                        if m.count == 0 { m.normal = n }
                        let qa = pa + m.normal * rA, qb = pb - m.normal * rB
                        m.add((qa + qb) * 0.5, sep, UInt32(k))
                    }
                    if m.count > 0 { return m }
                }
            }
        }
        let (s, t) = closestSegmentSegment(a0, a1, b0, b1)
        let pa = a0 + s * dA, pb = b0 + t * dB
        let delta = pb - pa
        let d = len3(delta)
        let sep = d - rA - rB
        guard sep <= p3SpeculativeDistance else { return m }
        let n = d > 1e-9 ? delta / d : anyPerpendicular(lA > 1e-6 ? dA / lA : V3(1, 0, 0))
        m.normal = n
        m.add((pa + n * rA + pb - n * rB) * 0.5, sep, 0)
        return m
    }

    @inline(__always) static func closestOnLine(_ p: V3, _ a: V3, _ u: V3) -> V3 { a + dot3(p - a, u) * u }

    static func spherePoly(_ rA: Float, _ B: P3PolyView, _ xf: P3Transform) -> P3LocalManifold {
        var m = P3LocalManifold()
        let out = p3Distance(P3Proxy(point: .zero, radius: rA), p3PolyProxy(B), xf)
        if !out.overlap && out.distance > 1e-5 - rA {
            guard out.distance <= p3SpeculativeDistance else { return m }
            m.normal = out.normal
            m.add((out.pointA + out.pointB) * 0.5, out.distance, 0)
            return m
        }
        let c = xf.invApply(.zero)
        var best = -Float.infinity, bestFace = 0
        for f in 0..<B.fCount {
            let p = B.planes[f]
            let s = p.x * c.x + p.y * c.y + p.z * c.z - p.w
            if s > best { best = s; bestFace = f }
        }
        let pl = B.planes[bestFace]
        let nB = rotate(xf.q, V3(pl.x, pl.y, pl.z))
        m.normal = -nB
        let sep = best - rA
        let onB = -nB * best
        m.add((onB - nB * rA) * 0.5, sep, UInt32(bestFace))
        return m
    }

    static func segmentPoly(_ s0: V3, _ s1: V3, _ rA: Float, _ B: P3PolyView, _ xf: P3Transform, _ scratch: P3Scratch) -> P3LocalManifold {
        var m = P3LocalManifold()
        let bv = scratch.verts, bp = scratch.planes
        for i in 0..<B.vCount { bv[i] = xf.apply(B.verts[i]) }
        for f in 0..<B.fCount {
            let p = B.planes[f]
            let n = rotate(xf.q, V3(p.x, p.y, p.z))
            bp[f] = SIMD4(n.x, n.y, n.z, p.w + dot3(n, xf.p))
        }
        let out = p3Distance(P3Proxy(segment: s0, s1, radius: 0), P3Proxy(verts: UnsafePointer(bv), count: B.vCount, radius: 0), P3Transform())
        var normal: V3
        var useFace = -1
        if !out.overlap && out.distance > 1e-5 {
            let sep = out.distance - rA
            guard sep <= p3SpeculativeDistance else { return m }
            normal = out.normal
            var bestDot: Float = 0.98
            for f in 0..<B.fCount {
                let p = bp[f]
                let d = -(p.x * normal.x + p.y * normal.y + p.z * normal.z)
                if d > bestDot { bestDot = d; useFace = f }
            }
            if useFace < 0 {
                m.normal = normal
                m.add(out.pointA + normal * rA + (out.pointB - out.pointA - normal * rA) * 0.5, sep, 0)
                return m
            }
        } else {
            var bestSep = -Float.infinity
            var bestAxis = V3(0, 1, 0)
            for f in 0..<B.fCount {
                let p = bp[f]
                let n = V3(p.x, p.y, p.z)
                let s = min(dot3(n, s0), dot3(n, s1)) - p.w
                if s > bestSep { bestSep = s; useFace = f; bestAxis = -n }
            }
            let seg = s1 - s0
            var edgeAxis = V3.zero
            var edgeSep = -Float.infinity
            var edgeIndex = -1
            for e in 0..<B.eCount {
                let ed = B.edges[e]
                let a = bv[Int(ed.v1)], b = bv[Int(ed.v2)]
                var axis = cross3(seg, b - a)
                let l = len3(axis)
                if l < 1e-6 { continue }
                axis /= l
                if dot3(axis, a - (s0 + s1) * 0.5) < 0 { axis = -axis }
                var minB = Float.infinity
                for i in 0..<B.vCount { minB = min(minB, dot3(axis, bv[i])) }
                let s = minB - max(dot3(axis, s0), dot3(axis, s1))
                if s > edgeSep { edgeSep = s; edgeAxis = axis; edgeIndex = e }
            }
            if edgeIndex >= 0 && edgeSep > bestSep + 0.1 * p3LinearSlop {
                let ed = B.edges[edgeIndex]
                let a = bv[Int(ed.v1)], b = bv[Int(ed.v2)]
                let (s, t) = closestSegmentSegment(s0, s1, a, b)
                let pa = s0 + s * seg, pb = a + t * (b - a)
                let sep = edgeSep - rA
                guard sep <= p3SpeculativeDistance else { return m }
                m.normal = edgeAxis
                m.add((pa + edgeAxis * rA + pb) * 0.5, sep, 0x100 | UInt32(edgeIndex))
                return m
            }
            guard bestSep - rA <= p3SpeculativeDistance else { return m }
            normal = bestAxis
        }
        guard useFace >= 0 else { return m }
        let plane = bp[useFace]
        let fn = V3(plane.x, plane.y, plane.z)
        let face = B.faces[useFace]
        var t0: Float = 0, t1: Float = 1
        let seg = s1 - s0
        var clipped = false
        for k in 0..<Int(face.count) {
            let a = bv[Int(B.faceVerts[Int(face.first) + k])]
            let b = bv[Int(B.faceVerts[Int(face.first) + (k + 1) % Int(face.count)])]
            let side = cross3(b - a, fn)
            let l = len3(side)
            if l < 1e-9 { continue }
            let sn = side / l
            let d0 = dot3(sn, s0 - a), dd = dot3(sn, seg)
            if abs(dd) < 1e-9 {
                if d0 > 0 { clipped = true; break }
                continue
            }
            let t = -d0 / dd
            if dd > 0 { t1 = min(t1, t) } else { t0 = max(t0, t) }
            if t0 > t1 { clipped = true; break }
        }
        if clipped {
            let pa = dot3(s0, fn) < dot3(s1, fn) ? s0 : s1
            let sep = dot3(pa, fn) - plane.w - rA
            guard sep <= p3SpeculativeDistance else { return m }
            m.normal = -fn
            m.add(pa - fn * (rA + sep * 0.5), sep, 0x200)
            return m
        }
        m.normal = -fn
        for k in 0..<2 {
            let t = k == 0 ? t0 : t1
            let p = s0 + t * seg
            let dist = dot3(p, fn) - plane.w
            let sep = dist - rA
            if sep > p3SpeculativeDistance { continue }
            m.add(p - fn * (rA + sep * 0.5), sep, UInt32(k) | (UInt32(useFace) << 4))
        }
        if m.count == 0 { return m }
        if m.count == 2 && abs(t1 - t0) < 1e-4 { m.count = 1 }
        return m
    }

    @inline(__always) static func faceSeparation(_ plane: SIMD4<Float>, _ verts: UnsafePointer<V3>, _ count: Int) -> Float {
        let n = V3(plane.x, plane.y, plane.z)
        var mn = Float.infinity
        for i in 0..<count { mn = min(mn, dot3(n, verts[i])) }
        return mn - plane.w
    }

    @inline(__always) static func edgeContact(_ A: P3PolyView, _ bv: UnsafePointer<V3>, _ B: P3PolyView, _ edgeA: Int, _ edgeB: Int, _ axis: V3, _ sep: Float, _ m: inout P3LocalManifold) {
        let ea = A.edges[edgeA], eb = B.edges[edgeB]
        let pa = A.verts[Int(ea.v1)], qa = A.verts[Int(ea.v2)]
        let pb = bv[Int(eb.v1)], qb = bv[Int(eb.v2)]
        let (s, t) = closestSegmentSegment(pa, qa, pb, qb)
        let x = pa + s * (qa - pa), y = pb + t * (qb - pb)
        m.normal = axis
        m.add((x + y) * 0.5, sep, 0x8000_0000 | UInt32(edgeA) << 12 | UInt32(edgeB))
    }

    @inline(__always) static func edgeSeparation(_ A: P3PolyView, _ bv: UnsafePointer<V3>, _ B: P3PolyView, _ i: Int, _ j: Int, _ cB: V3) -> (Float, V3) {
        let ea = A.edges[i], eb = B.edges[j]
        let pa = A.verts[Int(ea.v1)], pb = bv[Int(eb.v1)]
        var axis = cross3(A.verts[Int(ea.v2)] - pa, bv[Int(eb.v2)] - pb)
        let l = len3(axis)
        if l < 1e-9 { return (-Float.infinity, V3(0, 1, 0)) }
        axis /= l
        if !A.flat && !B.flat {
            if dot3(axis, pa - A.centroid) < 0 { axis = -axis }
            return (dot3(axis, pb - pa), axis)
        }
        var maxA = -Float.infinity, minA = Float.infinity, maxB = -Float.infinity, minB = Float.infinity
        for k in 0..<A.vCount { let x = dot3(axis, A.verts[k]); maxA = max(maxA, x); minA = min(minA, x) }
        for k in 0..<B.vCount { let x = dot3(axis, bv[k]); maxB = max(maxB, x); minB = min(minB, x) }
        let s = minB - maxA, sn = minA - maxB
        if sn > s || (sn == s && dot3(axis, cB - A.centroid) < 0) { return (sn, -axis) }
        return (s, axis)
    }

    static func polys(_ A: P3PolyView, _ B: P3PolyView, _ xf: P3Transform, _ scratch: P3Scratch, _ cache: UnsafeMutablePointer<P3SatCache>, terrainHull: P3PolyData? = nil) -> P3LocalManifold {
        var m = P3LocalManifold()
        let bv = scratch.verts, bp = scratch.planes
        for i in 0..<B.vCount { bv[i] = xf.apply(B.verts[i]) }
        for f in 0..<B.fCount {
            let p = B.planes[f]
            let n = rotate(xf.q, V3(p.x, p.y, p.z))
            bp[f] = SIMD4(n.x, n.y, n.z, p.w + dot3(n, xf.p))
        }
        let av = A.verts, ap = A.planes
        let cached = cache.pointee
        if cached.feature != 0 {
            let kind = cached.feature >> 28, i = Int((cached.feature >> 14) & 0x3FFF), j = Int(cached.feature & 0x3FFF)
            let still = abs(simd_dot(cached.q, xf.q.vector)) > 0.99996 && lenSq3(cached.p - xf.p) < 4e-4
            switch kind {
            case 1 where i < A.fCount:
                let sep = faceSeparation(ap[i], UnsafePointer(bv), B.vCount)
                if sep > p3SpeculativeDistance { return m }
                if still {
                    clipFaces(refVerts: av, refFaces: A.faces, refFaceVerts: A.faceVerts, refPlane: ap[i], refFace: i,
                              incVerts: UnsafePointer(bv), incFaces: B.faces, incFaceVerts: B.faceVerts, incPlanes: UnsafePointer(bp), incFCount: B.fCount, flip: false, scratch, &m)
                    m.normal = V3(ap[i].x, ap[i].y, ap[i].z)
                    return m
                }
            case 2 where i < B.fCount:
                let sep = faceSeparation(bp[i], av, A.vCount)
                if sep > p3SpeculativeDistance { return m }
                if still {
                    clipFaces(refVerts: UnsafePointer(bv), refFaces: B.faces, refFaceVerts: B.faceVerts, refPlane: bp[i], refFace: i,
                              incVerts: av, incFaces: A.faces, incFaceVerts: A.faceVerts, incPlanes: ap, incFCount: A.fCount, flip: true, scratch, &m)
                    m.normal = -V3(bp[i].x, bp[i].y, bp[i].z)
                    return m
                }
            case 3 where i < A.eCount && j < B.eCount:
                let (sep, axis) = edgeSeparation(A, UnsafePointer(bv), B, i, j, xf.apply(B.centroid))
                if sep > p3SpeculativeDistance { return m }
                if still {
                    edgeContact(A, UnsafePointer(bv), B, i, j, axis, sep, &m)
                    return m
                }
            default:
                break
            }
        }
        cache.pointee.q = xf.q.vector
        cache.pointee.p = xf.p
        var faceASep = -Float.infinity, faceA = 0
        for f in 0..<A.fCount {
            let s = faceSeparation(ap[f], UnsafePointer(bv), B.vCount)
            if s > faceASep { faceASep = s; faceA = f }
        }
        if faceASep > p3SpeculativeDistance {
            cache.pointee.feature = 1 << 28 | UInt32(faceA) << 14
            return m
        }
        var faceBSep = -Float.infinity, faceB = 0
        var near = V3.zero, far = V3.zero
        if terrainHull != nil {
            let plane = bp[0], n = V3(plane.x, plane.y, plane.z)
            near = av[0]
            far = near
            var lo = dot3(n, near), hi = lo
            for k in 1..<A.vCount {
                let v = av[k], h = dot3(n, v)
                if h < lo { lo = h; near = v }
                if h > hi { hi = h; far = v }
            }
            faceBSep = lo - plane.w
            let back = -hi - bp[1].w
            if back > faceBSep { faceBSep = back; faceB = 1; swap(&near, &far) }
        } else {
            for f in 0..<B.fCount {
                let s = faceSeparation(bp[f], av, A.vCount)
                if s > faceBSep { faceBSep = s; faceB = f }
            }
        }
        if faceBSep > p3SpeculativeDistance {
            cache.pointee.feature = 2 << 28 | UInt32(faceB) << 14
            return m
        }
        var edgeSep = -Float.infinity
        var edgeAxis = V3.zero
        var edgeA = -1, edgeB = -1
        let cA = A.centroid
        let cB = xf.apply(B.centroid)
        let gauss = !A.flat && !B.flat
        if let terrainHull {
            if !triangleContainsContact(near, far, bv[0], bv[1], bv[2], bp[faceB], faceBSep) {
                let result = triangleEdges(A, bv[0], bv[1], bv[2], cB, terrainHull, max(faceASep, faceBSep))
                edgeSep = result.sep
                edgeAxis = result.axis
                edgeA = result.i
                edgeB = result.j
                if edgeSep > p3SpeculativeDistance {
                    cache.pointee.feature = 3 << 28 | UInt32(edgeA) << 14 | UInt32(edgeB)
                    return m
                }
            }
        } else {
            if gauss {
                for j in 0..<B.eCount {
                    let edge = B.edges[j]
                    let p1 = bp[Int(edge.f1)], p2 = bp[Int(edge.f2)]
                    let c = -V3(p1.x, p1.y, p1.z), d = -V3(p2.x, p2.y, p2.z)
                    scratch.gaussCross[j] = cross3(d, c)
                }
            }
            for i in 0..<A.eCount {
                let ea = A.edges[i]
                let pa = av[Int(ea.v1)], qa = av[Int(ea.v2)]
                let da = qa - pa
                let na1 = ap[Int(ea.f1)], na2 = ap[Int(ea.f2)]
                let a = V3(na1.x, na1.y, na1.z), b = V3(na2.x, na2.y, na2.z)
                let bxa = cross3(b, a)
                if gauss {
                    for f in 0..<B.fCount {
                        let plane = bp[f]
                        scratch.gaussProjection[f] = dot3(-V3(plane.x, plane.y, plane.z), bxa)
                    }
                }
                for j in 0..<B.eCount {
                    let eb = B.edges[j]
                    if gauss {
                        let cba = scratch.gaussProjection[Int(eb.f1)], dba = scratch.gaussProjection[Int(eb.f2)]
                        guard cba * dba < 0 else { continue }
                        let normalCross = scratch.gaussCross[j]
                        let adc = dot3(a, normalCross), bdc = dot3(b, normalCross)
                        guard adc * bdc < 0 && cba * bdc > 0 else { continue }
                    }
                    let pb = bv[Int(eb.v1)], qb = bv[Int(eb.v2)]
                    let db = qb - pb
                    var axis = cross3(da, db)
                    let l = len3(axis)
                    if l < 1e-5 * len3(da) * len3(db) + 1e-9 { continue }
                    axis /= l
                    var s: Float
                    if gauss {
                        if dot3(axis, pa - cA) < 0 { axis = -axis }
                        s = dot3(axis, pb - pa)
                    } else {
                        var maxA = -Float.infinity, minA = Float.infinity, maxB = -Float.infinity, minB = Float.infinity
                        for k in 0..<A.vCount { let x = dot3(axis, av[k]); maxA = max(maxA, x); minA = min(minA, x) }
                        for k in 0..<B.vCount { let x = dot3(axis, bv[k]); maxB = max(maxB, x); minB = min(minB, x) }
                        s = minB - maxA
                        let sn = minA - maxB
                        if sn > s || (sn == s && dot3(axis, cB - cA) < 0) { s = sn; axis = -axis }
                    }
                    if s > edgeSep {
                        edgeSep = s; edgeAxis = axis; edgeA = i; edgeB = j
                        if s > p3SpeculativeDistance {
                            cache.pointee.feature = 3 << 28 | UInt32(i) << 14 | UInt32(j)
                            return m
                        }
                    }
                }
            }
        }
        let tol = 0.1 * p3LinearSlop
        let faceSep = max(faceASep, faceBSep)
        if edgeA >= 0 && edgeSep > faceSep + tol && edgeSep > 1.05 * faceSep + tol {
            cache.pointee.feature = 3 << 28 | UInt32(edgeA) << 14 | UInt32(edgeB)
            edgeContact(A, UnsafePointer(bv), B, edgeA, edgeB, edgeAxis, edgeSep, &m)
            return m
        }
        if faceBSep > faceASep + tol && faceBSep > 1.02 * faceASep + tol {
            cache.pointee.feature = 2 << 28 | UInt32(faceB) << 14
            let plane = bp[faceB]
            clipFaces(refVerts: UnsafePointer(bv), refFaces: B.faces, refFaceVerts: B.faceVerts, refPlane: plane, refFace: faceB,
                      incVerts: av, incFaces: A.faces, incFaceVerts: A.faceVerts, incPlanes: ap, incFCount: A.fCount, flip: true, scratch, &m)
            m.normal = -V3(plane.x, plane.y, plane.z)
        } else {
            cache.pointee.feature = 1 << 28 | UInt32(faceA) << 14
            let plane = ap[faceA]
            clipFaces(refVerts: av, refFaces: A.faces, refFaceVerts: A.faceVerts, refPlane: plane, refFace: faceA,
                      incVerts: UnsafePointer(bv), incFaces: B.faces, incFaceVerts: B.faceVerts, incPlanes: UnsafePointer(bp), incFCount: B.fCount, flip: false, scratch, &m)
            m.normal = V3(plane.x, plane.y, plane.z)
        }
        return m
    }

    static func clipFaces(refVerts: UnsafePointer<V3>, refFaces: UnsafePointer<P3Face>, refFaceVerts: UnsafePointer<Int32>, refPlane: SIMD4<Float>, refFace: Int,
                          incVerts: UnsafePointer<V3>, incFaces: UnsafePointer<P3Face>, incFaceVerts: UnsafePointer<Int32>, incPlanes: UnsafePointer<SIMD4<Float>>, incFCount: Int,
                          flip: Bool, _ scratch: P3Scratch, _ m: inout P3LocalManifold) {
        let rn = V3(refPlane.x, refPlane.y, refPlane.z)
        var inc = 0
        var minDot = Float.infinity
        for f in 0..<incFCount {
            let p = incPlanes[f]
            let d = p.x * rn.x + p.y * rn.y + p.z * rn.z
            if d < minDot { minDot = d; inc = f }
        }
        var input = scratch.clipA, output = scratch.clipB
        let iface = incFaces[inc]
        var n = Int(iface.count)
        for k in 0..<n {
            let vi = incFaceVerts[Int(iface.first) + k]
            input[k] = P3ClipVertex(p: incVerts[Int(vi)], key: UInt32(vi))
        }
        let rface = refFaces[refFace]
        let rc = Int(rface.count)
        for k in 0..<rc {
            let a = refVerts[Int(refFaceVerts[Int(rface.first) + k])]
            let b = refVerts[Int(refFaceVerts[Int(rface.first) + (k + 1) % rc])]
            let side = cross3(b - a, rn)
            let sl = len3(side)
            if sl < 1e-9 { continue }
            let sn = side / sl
            let sd = dot3(sn, a)
            var out = 0
            if UInt(bitPattern: n &- 1) >= UInt(2 * p3MaxPolyVertices) {
                if n == 0 { break }
                return
            }
            var prev = input[n - 1]
            var prevD = dot3(sn, prev.p) - sd
            for i in 0..<n {
                let cur = input[i]
                let curD = dot3(sn, cur.p) - sd
                if prevD <= 0 && curD <= 0 {
                    output[out] = cur; out += 1
                } else if prevD <= 0 && curD > 0 {
                    let t = prevD / (prevD - curD)
                    output[out] = P3ClipVertex(p: prev.p + t * (cur.p - prev.p), key: 0x40 | UInt32(k) << 7 | (prev.key & 0x7F) << 14); out += 1
                } else if prevD > 0 && curD <= 0 {
                    let t = prevD / (prevD - curD)
                    output[out] = P3ClipVertex(p: prev.p + t * (cur.p - prev.p), key: 0x80 | UInt32(k) << 7 | (cur.key & 0x7F) << 14); out += 1
                    output[out] = cur; out += 1
                }
                prev = cur
                prevD = curD
            }
            swap(&input, &output)
            n = out
        }
        let base: UInt32 = (flip ? 0x4000_0000 : 0) | UInt32(refFace & 0xFF) << 21
        var kept = 0
        for i in 0..<n {
            let p = input[i].p
            let s = dot3(rn, p) - refPlane.w
            if s <= p3SpeculativeDistance {
                output[kept] = P3ClipVertex(p: p - rn * (0.5 * s), key: base | input[i].key, sep: s)
                kept += 1
            }
        }
        reduce(output, kept, rn, &m)
    }

    static func reduce(_ pts: UnsafeMutablePointer<P3ClipVertex>, _ n: Int, _ normal: V3, _ m: inout P3LocalManifold) {
        if n <= 4 {
            for i in 0..<n { m.add(pts[i].p, pts[i].sep, pts[i].key) }
            return
        }
        var i0 = 0
        for i in 1..<n where pts[i].sep < pts[i0].sep { i0 = i }
        let a = pts[i0].p
        var i1 = -1
        var best: Float = -1
        for i in 0..<n where i != i0 {
            let d = lenSq3(pts[i].p - a)
            if d > best { best = d; i1 = i }
        }
        guard i1 >= 0 else { return }
        let b = pts[i1].p
        var i2 = -1
        best = -1
        var orient: Float = 1
        for i in 0..<n where i != i0 && i != i1 {
            let area = dot3(cross3(b - a, pts[i].p - a), normal)
            if abs(area) > best { best = abs(area); i2 = i; orient = area >= 0 ? 1 : -1 }
        }
        m.add(pts[i0].p, pts[i0].sep, pts[i0].key)
        m.add(pts[i1].p, pts[i1].sep, pts[i1].key)
        guard i2 >= 0 else { return }
        let c = pts[i2].p
        m.add(c, pts[i2].sep, pts[i2].key)
        var i3 = -1
        best = 0
        for i in 0..<n where i != i0 && i != i1 && i != i2 {
            let p = pts[i].p
            let e1 = dot3(cross3(b - a, p - a), normal) * orient
            let e2 = dot3(cross3(c - b, p - b), normal) * orient
            let e3 = dot3(cross3(a - c, p - c), normal) * orient
            let worst = min(e1, min(e2, e3))
            if worst < best { best = worst; i3 = i }
        }
        if i3 >= 0 { m.add(pts[i3].p, pts[i3].sep, pts[i3].key) }
    }
}
