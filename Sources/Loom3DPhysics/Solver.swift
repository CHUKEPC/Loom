import Foundation
import simd

typealias FW = SIMD4<Float>
typealias IW = SIMD4<Int32>
let p3Lanes = 4
let p3ColorCount = 24
let p3DynamicColorCount = 20
let p3OverflowColor = p3ColorCount
let p3Uncolored: UInt8 = 0xFF
let p3PointClasses = 4

struct P3PointW {
    var crAx = FW(), crAy = FW(), crAz = FW()
    var crBx = FW(), crBy = FW(), crBz = FW()
    var icrAx = FW(), icrAy = FW(), icrAz = FW()
    var icrBx = FW(), icrBy = FW(), icrBz = FW()
    var base = FW(), nImp = FW(), nMass = FW(), relV = FW(), maxN = FW()
}

struct P3BundleFlags {
    static let restitution: UInt32 = 1
}

struct P3Bundle {
    var a = IW(), b = IW()
    var contact = IW(repeating: -1)
    var writeA: UInt32 = 0
    var writeB: UInt32 = 0
    var flags: UInt32 = 0
    var point: Int32 = 0
    var pointCount: Int32 = 0
    var nx = FW(), ny = FW(), nz = FW()
    var t1x = FW(), t1y = FW(), t1z = FW()
    var t2x = FW(), t2y = FW(), t2z = FW()
    var friction = FW(), restitution = FW()
    var mA = FW(), mB = FW()
    var biasRate = FW(), massScale = FW(), impulseScale = FW()
    var c1Ax = FW(), c1Ay = FW(), c1Az = FW(), c1Bx = FW(), c1By = FW(), c1Bz = FW()
    var c2Ax = FW(), c2Ay = FW(), c2Az = FW(), c2Bx = FW(), c2By = FW(), c2Bz = FW()
    var ic1Ax = FW(), ic1Ay = FW(), ic1Az = FW(), ic1Bx = FW(), ic1By = FW(), ic1Bz = FW()
    var ic2Ax = FW(), ic2Ay = FW(), ic2Az = FW(), ic2Bx = FW(), ic2By = FW(), ic2Bz = FW()
    var t1Mass = FW(), t2Mass = FW(), t1Imp = FW(), t2Imp = FW()
    var inAx = FW(), inAy = FW(), inAz = FW(), inBx = FW(), inBy = FW(), inBz = FW()
    var twistMass = FW(), twistImp = FW(), twistR = FW()
}

@inline(__always) func setLane(_ v: inout FW, _ i: Int, _ x: Float) {
    withUnsafeMutableBytes(of: &v) { $0.storeBytes(of: x, toByteOffset: i &* 4, as: Float.self) }
}

@inline(__always) func setLane(_ v: inout IW, _ i: Int, _ x: Int32) {
    withUnsafeMutableBytes(of: &v) { $0.storeBytes(of: x, toByteOffset: i &* 4, as: Int32.self) }
}

@inline(__always) func laneValue(_ v: FW, _ i: Int) -> Float {
    withUnsafeBytes(of: v) { $0.load(fromByteOffset: i &* 4, as: Float.self) }
}

@inline(__always) func laneValue(_ v: IW, _ i: Int) -> Int32 {
    withUnsafeBytes(of: v) { $0.load(fromByteOffset: i &* 4, as: Int32.self) }
}

@inline(__always) func bodyRow(_ st: UnsafeMutablePointer<P3BodyState>, _ i: Int32, _ row: Int) -> FW {
    UnsafeRawPointer(st + Int(i)).load(fromByteOffset: row &* 16, as: FW.self)
}

@inline(__always) func transpose(_ r0: FW, _ r1: FW, _ r2: FW, _ r3: FW) -> (FW, FW, FW, FW) {
    let t0 = FW(lowHalf: r0.lowHalf, highHalf: r1.lowHalf)
    let t1 = FW(lowHalf: r2.lowHalf, highHalf: r3.lowHalf)
    let t2 = FW(lowHalf: r0.highHalf, highHalf: r1.highHalf)
    let t3 = FW(lowHalf: r2.highHalf, highHalf: r3.highHalf)
    return (FW(lowHalf: t0.evenHalf, highHalf: t1.evenHalf), FW(lowHalf: t0.oddHalf, highHalf: t1.oddHalf),
            FW(lowHalf: t2.evenHalf, highHalf: t3.evenHalf), FW(lowHalf: t2.oddHalf, highHalf: t3.oddHalf))
}

struct P3VelW {
    var vx: FW, vy: FW, vz: FW, flags: FW
    var wx: FW, wy: FW, wz: FW, pad: FW
}

struct P3RotW {
    var dpx: FW, dpy: FW, dpz: FW
    var tx: FW, ty: FW, tz: FW
}

@inline(__always) func gatherVelocities(_ st: UnsafeMutablePointer<P3BodyState>, _ i: IW) -> P3VelW {
    let (vx, vy, vz, f) = transpose(bodyRow(st, i[0], 0), bodyRow(st, i[1], 0), bodyRow(st, i[2], 0), bodyRow(st, i[3], 0))
    let (wx, wy, wz, p) = transpose(bodyRow(st, i[0], 1), bodyRow(st, i[1], 1), bodyRow(st, i[2], 1), bodyRow(st, i[3], 1))
    return P3VelW(vx: vx, vy: vy, vz: vz, flags: f, wx: wx, wy: wy, wz: wz, pad: p)
}

@inline(__always) func gatherDeltas(_ st: UnsafeMutablePointer<P3BodyState>, _ i: IW) -> P3RotW {
    let (dpx, dpy, dpz, _) = transpose(bodyRow(st, i[0], 2), bodyRow(st, i[1], 2), bodyRow(st, i[2], 2), bodyRow(st, i[3], 2))
    let (qx, qy, qz, _) = transpose(bodyRow(st, i[0], 3), bodyRow(st, i[1], 3), bodyRow(st, i[2], 3), bodyRow(st, i[3], 3))
    let two = FW(repeating: 2)
    return P3RotW(dpx: dpx, dpy: dpy, dpz: dpz, tx: two * qx, ty: two * qy, tz: two * qz)
}

@inline(__always) func scatterVelocities(_ st: UnsafeMutablePointer<P3BodyState>, _ i: IW, _ mask: UInt32, _ v: P3VelW) {
    let (r0, r1, r2, r3) = transpose(v.vx, v.vy, v.vz, v.flags)
    let (s0, s1, s2, s3) = transpose(v.wx, v.wy, v.wz, v.pad)
    if mask & 1 != 0 { let p = UnsafeMutableRawPointer(st + Int(i[0])); p.storeBytes(of: r0, as: FW.self); p.storeBytes(of: s0, toByteOffset: 16, as: FW.self) }
    if mask & 2 != 0 { let p = UnsafeMutableRawPointer(st + Int(i[1])); p.storeBytes(of: r1, as: FW.self); p.storeBytes(of: s1, toByteOffset: 16, as: FW.self) }
    if mask & 4 != 0 { let p = UnsafeMutableRawPointer(st + Int(i[2])); p.storeBytes(of: r2, as: FW.self); p.storeBytes(of: s2, toByteOffset: 16, as: FW.self) }
    if mask & 8 != 0 { let p = UnsafeMutableRawPointer(st + Int(i[3])); p.storeBytes(of: r3, as: FW.self); p.storeBytes(of: s3, toByteOffset: 16, as: FW.self) }
}

@inline(__always) func vmax(_ a: FW, _ b: FW) -> FW { simd_max(a, b) }
@inline(__always) func vmin(_ a: FW, _ b: FW) -> FW { simd_min(a, b) }
@inline(__always) func vstep(_ edge: FW, _ x: FW) -> FW { simd_step(edge, x) }
@inline(__always) func mad(_ a: FW, _ b: FW, _ c: FW) -> FW { c.addingProduct(a, b) }
@inline(__always) func nmad(_ a: FW, _ b: FW, _ c: FW) -> FW { c.addingProduct(-a, b) }
@inline(__always) func dot3w(_ ax: FW, _ ay: FW, _ az: FW, _ bx: FW, _ by: FW, _ bz: FW) -> FW { mad(ax, bx, mad(ay, by, az * bz)) }

@inline(__always) func applyLinear(_ A: inout P3VelW, _ B: inout P3VelW, _ mA: FW, _ mB: FW, _ px: FW, _ py: FW, _ pz: FW) {
    A.vx = nmad(mA, px, A.vx); A.vy = nmad(mA, py, A.vy); A.vz = nmad(mA, pz, A.vz)
    B.vx = mad(mB, px, B.vx); B.vy = mad(mB, py, B.vy); B.vz = mad(mB, pz, B.vz)
}

struct P3ContactKernels {
    let st: UnsafeMutablePointer<P3BodyState>
    let bundles: UnsafeMutablePointer<P3Bundle>
    let points: UnsafeMutablePointer<P3PointW>

    @inline(__always) func warmStart(_ k: Int) {
        let c = bundles + k
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let nx = c.pointee.nx, ny = c.pointee.ny, nz = c.pointee.nz
        let mA = c.pointee.mA, mB = c.pointee.mB
        let pts = points + Int(c.pointee.point)
        var total = FW()
        for i in 0..<Int(c.pointee.pointCount) {
            let p = pts + i
            let imp = p.pointee.nImp
            total += imp
            A.wx = nmad(imp, p.pointee.icrAx, A.wx); A.wy = nmad(imp, p.pointee.icrAy, A.wy); A.wz = nmad(imp, p.pointee.icrAz, A.wz)
            B.wx = mad(imp, p.pointee.icrBx, B.wx); B.wy = mad(imp, p.pointee.icrBy, B.wy); B.wz = mad(imp, p.pointee.icrBz, B.wz)
        }
        let i1 = c.pointee.t1Imp, i2 = c.pointee.t2Imp
        let px = mad(total, nx, mad(i1, c.pointee.t1x, i2 * c.pointee.t2x))
        let py = mad(total, ny, mad(i1, c.pointee.t1y, i2 * c.pointee.t2y))
        let pz = mad(total, nz, mad(i1, c.pointee.t1z, i2 * c.pointee.t2z))
        applyLinear(&A, &B, mA, mB, px, py, pz)
        let tw = c.pointee.twistImp
        A.wx = nmad(i1, c.pointee.ic1Ax, nmad(i2, c.pointee.ic2Ax, nmad(tw, c.pointee.inAx, A.wx)))
        A.wy = nmad(i1, c.pointee.ic1Ay, nmad(i2, c.pointee.ic2Ay, nmad(tw, c.pointee.inAy, A.wy)))
        A.wz = nmad(i1, c.pointee.ic1Az, nmad(i2, c.pointee.ic2Az, nmad(tw, c.pointee.inAz, A.wz)))
        B.wx = mad(i1, c.pointee.ic1Bx, mad(i2, c.pointee.ic2Bx, mad(tw, c.pointee.inBx, B.wx)))
        B.wy = mad(i1, c.pointee.ic1By, mad(i2, c.pointee.ic2By, mad(tw, c.pointee.inBy, B.wy)))
        B.wz = mad(i1, c.pointee.ic1Bz, mad(i2, c.pointee.ic2Bz, mad(tw, c.pointee.inBz, B.wz)))
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func solve(_ k: Int, invH: Float, maxBias: Float, useBias: Bool) {
        let c = bundles + k
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let nx = c.pointee.nx, ny = c.pointee.ny, nz = c.pointee.nz
        let mA = c.pointee.mA, mB = c.pointee.mB
        let zero = FW()
        let one = FW(repeating: 1)
        var dpn = zero
        var dA = P3RotW(dpx: zero, dpy: zero, dpz: zero, tx: zero, ty: zero, tz: zero), dB = dA
        if useBias {
            dA = gatherDeltas(st, c.pointee.a)
            dB = gatherDeltas(st, c.pointee.b)
            dpn = dot3w(dB.dpx - dA.dpx, dB.dpy - dA.dpy, dB.dpz - dA.dpz, nx, ny, nz)
        }
        let biasRate = c.pointee.biasRate, massScale = c.pointee.massScale, impulseScale = c.pointee.impulseScale
        let negMaxBias = FW(repeating: -maxBias)
        let invHW = FW(repeating: invH)
        let pts = points + Int(c.pointee.point)
        var total = zero
        for i in 0..<Int(c.pointee.pointCount) {
            let p = pts + i
            var bias = zero, ms = one, isc = zero
            if useBias {
                let s = dpn + dot3w(dB.tx, dB.ty, dB.tz, p.pointee.crBx, p.pointee.crBy, p.pointee.crBz) - dot3w(dA.tx, dA.ty, dA.tz, p.pointee.crAx, p.pointee.crAy, p.pointee.crAz) + p.pointee.base
                let soft = vstep(s, zero)
                let hard = one - soft
                bias = soft * vmax(biasRate * s, negMaxBias) + hard * (s * invHW)
                ms = mad(soft, massScale, hard)
                isc = soft * impulseScale
            }
            let vn = dot3w(B.vx - A.vx, B.vy - A.vy, B.vz - A.vz, nx, ny, nz)
                + dot3w(B.wx, B.wy, B.wz, p.pointee.crBx, p.pointee.crBy, p.pointee.crBz)
                - dot3w(A.wx, A.wy, A.wz, p.pointee.crAx, p.pointee.crAy, p.pointee.crAz)
            let old = p.pointee.nImp
            let impulse = nmad(p.pointee.nMass * ms, vn + bias, -(isc * old))
            let newImpulse = vmax(old + impulse, zero)
            let applied = newImpulse - old
            p.pointee.nImp = newImpulse
            p.pointee.maxN = vmax(p.pointee.maxN, applied)
            total += newImpulse
            applyLinear(&A, &B, mA, mB, applied * nx, applied * ny, applied * nz)
            A.wx = nmad(applied, p.pointee.icrAx, A.wx); A.wy = nmad(applied, p.pointee.icrAy, A.wy); A.wz = nmad(applied, p.pointee.icrAz, A.wz)
            B.wx = mad(applied, p.pointee.icrBx, B.wx); B.wy = mad(applied, p.pointee.icrBy, B.wy); B.wz = mad(applied, p.pointee.icrBz, B.wz)
        }
        let maxF = c.pointee.friction * total
        let dvx = B.vx - A.vx, dvy = B.vy - A.vy, dvz = B.vz - A.vz
        let v1 = dot3w(dvx, dvy, dvz, c.pointee.t1x, c.pointee.t1y, c.pointee.t1z)
            + dot3w(B.wx, B.wy, B.wz, c.pointee.c1Bx, c.pointee.c1By, c.pointee.c1Bz)
            - dot3w(A.wx, A.wy, A.wz, c.pointee.c1Ax, c.pointee.c1Ay, c.pointee.c1Az)
        let v2 = dot3w(dvx, dvy, dvz, c.pointee.t2x, c.pointee.t2y, c.pointee.t2z)
            + dot3w(B.wx, B.wy, B.wz, c.pointee.c2Bx, c.pointee.c2By, c.pointee.c2Bz)
            - dot3w(A.wx, A.wy, A.wz, c.pointee.c2Ax, c.pointee.c2Ay, c.pointee.c2Az)
        let o1 = c.pointee.t1Imp, o2 = c.pointee.t2Imp
        var n1 = nmad(c.pointee.t1Mass, v1, o1)
        var n2 = nmad(c.pointee.t2Mass, v2, o2)
        let mag2 = mad(n1, n1, n2 * n2)
        let limit2 = maxF * maxF
        let over = vstep(limit2, mag2)
        let scale = over * (maxF * (one / (mag2 + FW(repeating: 1e-30))).squareRoot()) + (one - over)
        n1 *= scale
        n2 *= scale
        c.pointee.t1Imp = n1
        c.pointee.t2Imp = n2
        let a1 = n1 - o1, a2 = n2 - o2
        applyLinear(&A, &B, mA, mB, mad(a1, c.pointee.t1x, a2 * c.pointee.t2x), mad(a1, c.pointee.t1y, a2 * c.pointee.t2y), mad(a1, c.pointee.t1z, a2 * c.pointee.t2z))
        A.wx = nmad(a1, c.pointee.ic1Ax, nmad(a2, c.pointee.ic2Ax, A.wx))
        A.wy = nmad(a1, c.pointee.ic1Ay, nmad(a2, c.pointee.ic2Ay, A.wy))
        A.wz = nmad(a1, c.pointee.ic1Az, nmad(a2, c.pointee.ic2Az, A.wz))
        B.wx = mad(a1, c.pointee.ic1Bx, mad(a2, c.pointee.ic2Bx, B.wx))
        B.wy = mad(a1, c.pointee.ic1By, mad(a2, c.pointee.ic2By, B.wy))
        B.wz = mad(a1, c.pointee.ic1Bz, mad(a2, c.pointee.ic2Bz, B.wz))
        let vt = dot3w(B.wx - A.wx, B.wy - A.wy, B.wz - A.wz, nx, ny, nz)
        let maxT = maxF * c.pointee.twistR
        let ot = c.pointee.twistImp
        let nt = vmin(vmax(nmad(c.pointee.twistMass, vt, ot), -maxT), maxT)
        c.pointee.twistImp = nt
        let at = nt - ot
        A.wx = nmad(at, c.pointee.inAx, A.wx); A.wy = nmad(at, c.pointee.inAy, A.wy); A.wz = nmad(at, c.pointee.inAz, A.wz)
        B.wx = mad(at, c.pointee.inBx, B.wx); B.wy = mad(at, c.pointee.inBy, B.wy); B.wz = mad(at, c.pointee.inBz, B.wz)
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func restitution(_ k: Int, threshold: Float) {
        let c = bundles + k
        guard c.pointee.flags & P3BundleFlags.restitution != 0 else { return }
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let nx = c.pointee.nx, ny = c.pointee.ny, nz = c.pointee.nz
        let mA = c.pointee.mA, mB = c.pointee.mB
        let e = c.pointee.restitution
        let zero = FW()
        let one = FW(repeating: 1)
        let hasE = one - vstep(e, zero)
        let negThreshold = FW(repeating: -threshold)
        let pts = points + Int(c.pointee.point)
        for i in 0..<Int(c.pointee.pointCount) {
            let p = pts + i
            let active = hasE * vstep(p.pointee.relV, negThreshold) * (one - vstep(p.pointee.maxN, zero))
            let vn = dot3w(B.vx - A.vx, B.vy - A.vy, B.vz - A.vz, nx, ny, nz)
                + dot3w(B.wx, B.wy, B.wz, p.pointee.crBx, p.pointee.crBy, p.pointee.crBz)
                - dot3w(A.wx, A.wy, A.wz, p.pointee.crAx, p.pointee.crAy, p.pointee.crAz)
            let impulse = -p.pointee.nMass * mad(e, p.pointee.relV, vn)
            let old = p.pointee.nImp
            let candidate = vmax(old + impulse, zero)
            let newImpulse = active * candidate + (one - active) * old
            let applied = newImpulse - old
            p.pointee.nImp = newImpulse
            p.pointee.maxN = vmax(p.pointee.maxN, applied)
            applyLinear(&A, &B, mA, mB, applied * nx, applied * ny, applied * nz)
            A.wx = nmad(applied, p.pointee.icrAx, A.wx); A.wy = nmad(applied, p.pointee.icrAy, A.wy); A.wz = nmad(applied, p.pointee.icrAz, A.wz)
            B.wx = mad(applied, p.pointee.icrBx, B.wx); B.wy = mad(applied, p.pointee.icrBy, B.wy); B.wz = mad(applied, p.pointee.icrBz, B.wz)
        }
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }
}

extension P3World {
    func colorContacts() {
        let bodyWords = contacts.count > 0 ? (sims.count + 63) >> 6 : 0
        colorBits.removeAll()
        colorBits.resize(bodyWords * p3ColorCount, 0)
        let classes = (p3ColorCount + 1) * p3PointClasses
        colorCounts.removeAll()
        colorCounts.resize(classes, 0)
        let cs = contacts.base
        let contactCount = contacts.count
        let st = states.base
        let bits = colorBits.base
        let counts = colorCounts.base
        @inline(__always) func free(_ color: Int, _ body: Int) -> Bool {
            bits[color * bodyWords + body >> 6] & (1 << UInt64(body & 63)) == 0
        }
        @inline(__always) func take(_ color: Int, _ body: Int) {
            bits[color * bodyWords + body >> 6] |= 1 << UInt64(body & 63)
        }
        for i in 0..<contactCount {
            let c = cs + i
            c.pointee.color = p3Uncolored
            guard c.pointee.flags & (P3ContactFlags.touching | P3ContactFlags.sensor) == P3ContactFlags.touching else { continue }
            let a = Int(c.pointee.bodyA), b = Int(c.pointee.bodyB)
            let fa = st[a].flags, fb = st[b].flags
            guard (fa | fb) & P3BodyFlags.awake != 0 else { continue }
            let dynA = fa & P3BodyFlags.dynamic != 0, dynB = fb & P3BodyFlags.dynamic != 0
            var color = p3OverflowColor
            if dynA && dynB {
                for k in 0..<p3DynamicColorCount where free(k, a) && free(k, b) {
                    take(k, a); take(k, b); color = k
                    break
                }
            } else if dynA || dynB {
                let d = dynA ? a : b
                for k in 1..<p3ColorCount where free(k, d) {
                    take(k, d); color = k
                    break
                }
            }
            let cls = Int(c.pointee.manifold.count) - 1
            counts[color * p3PointClasses + cls] += 1
            c.pointee.color = UInt8(color * p3PointClasses + cls)
        }
        colorStart.removeAll()
        colorStart.resize(classes + 1, 0)
        let starts = colorStart.base
        var total = 0
        var pointTotal = 0
        bundleMeta.removeAll()
        for key in 0..<classes {
            starts[key] = Int32(total)
            let n = Int(counts[key])
            let b = key / p3PointClasses == p3OverflowColor ? n : (n + p3Lanes - 1) / p3Lanes
            let perBundle = key % p3PointClasses + 1
            for _ in 0..<b {
                bundleMeta.append(Int32(pointTotal << 3 | perBundle))
                pointTotal += perBundle
            }
            total += b
        }
        starts[classes] = Int32(total)
        slots.removeAll()
        slots.resize(total * p3Lanes, -1)
        let fill = counts
        for k in 0..<classes { fill[k] = 0 }
        let sl = slots.base
        for i in 0..<contactCount {
            let key = Int(cs[i].color)
            guard key != Int(p3Uncolored) else { continue }
            let n = Int(fill[key])
            fill[key] += 1
            let index = key / p3PointClasses == p3OverflowColor ? (Int(starts[key]) + n) * p3Lanes : Int(starts[key]) * p3Lanes + n
            sl[index] = Int32(i)
        }
        bundles.resizeUninitialized(total)
        bundlePoints.resizeUninitialized(pointTotal)
    }

    func prepareBundles(_ range: Range<Int>, soft: P3Softness, staticSoft: P3Softness) {
        let st = states.base
        let sm = sims.base
        let sl = slots.base
        let cs = contacts.base
        let out = bundles.base
        let meta = bundleMeta.base
        let pointBase = bundlePoints.base
        for k in range {
            let base = k * p3Lanes
            let m = Int(meta[k])
            let count = m & 7
            let point = m >> 3
            let h = out + k
            h.initialize(to: P3Bundle())
            h.pointee.point = Int32(point)
            h.pointee.pointCount = Int32(count)
            let pts = pointBase + point
            for i in 0..<count { (pts + i).initialize(to: P3PointW()) }
            var flags: UInt32 = 0
            var writeA: UInt32 = 0, writeB: UInt32 = 0
            let first = cs + Int(sl[base])
            for j in 0..<p3Lanes {
                let ci = sl[base + j]
                guard ci >= 0 else {
                    setLane(&h.pointee.a, j, first.pointee.bodyA)
                    setLane(&h.pointee.b, j, first.pointee.bodyB)
                    continue
                }
                let c = cs + Int(ci)
                let ia = c.pointee.bodyA, ib = c.pointee.bodyB
                let a = Int(ia), b = Int(ib)
                setLane(&h.pointee.a, j, ia)
                setLane(&h.pointee.b, j, ib)
                setLane(&h.pointee.contact, j, ci)
                let dynA = st[a].flags & P3BodyFlags.dynamic != 0, dynB = st[b].flags & P3BodyFlags.dynamic != 0
                if dynA { writeA |= 1 << UInt32(j) }
                if dynB { writeB |= 1 << UInt32(j) }
                let mA = dynA ? sm[a].invMass : 0, mB = dynB ? sm[b].invMass : 0
                let IA = dynA ? sm[a].invInertiaWorld : M3(0), IB = dynB ? sm[b].invInertiaWorld : M3(0)
                setLane(&h.pointee.mA, j, mA)
                setLane(&h.pointee.mB, j, mB)
                let s = (mA == 0 || mB == 0) ? staticSoft : soft
                setLane(&h.pointee.biasRate, j, s.biasRate)
                setLane(&h.pointee.massScale, j, s.massScale)
                setLane(&h.pointee.impulseScale, j, s.impulseScale)
                let man = c.pointee.manifold
                let n = man.normal
                setLane(&h.pointee.nx, j, n.x)
                setLane(&h.pointee.ny, j, n.y)
                setLane(&h.pointee.nz, j, n.z)
                setLane(&h.pointee.friction, j, c.pointee.friction)
                let e = c.pointee.restitution
                if e > 0 {
                    setLane(&h.pointee.restitution, j, e)
                    flags |= P3BundleFlags.restitution
                }
                let vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
                var centerA = V3.zero, centerB = V3.zero
                let pc = Int(man.count)
                for i in 0..<pc {
                    let mp = man.point(i)
                    centerA += mp.anchorA
                    centerB += mp.anchorB
                    let p = pts + i
                    let rA = mp.anchorA, rB = mp.anchorB
                    let crA = cross3(rA, n), crB = cross3(rB, n)
                    let icrA = IA * crA, icrB = IB * crB
                    setLane(&p.pointee.crAx, j, crA.x); setLane(&p.pointee.crAy, j, crA.y); setLane(&p.pointee.crAz, j, crA.z)
                    setLane(&p.pointee.crBx, j, crB.x); setLane(&p.pointee.crBy, j, crB.y); setLane(&p.pointee.crBz, j, crB.z)
                    setLane(&p.pointee.icrAx, j, icrA.x); setLane(&p.pointee.icrAy, j, icrA.y); setLane(&p.pointee.icrAz, j, icrA.z)
                    setLane(&p.pointee.icrBx, j, icrB.x); setLane(&p.pointee.icrBy, j, icrB.y); setLane(&p.pointee.icrBz, j, icrB.z)
                    setLane(&p.pointee.base, j, mp.separation)
                    setLane(&p.pointee.nImp, j, mp.normalImpulse)
                    let kN = mA + mB + dot3(crA, icrA) + dot3(crB, icrB)
                    setLane(&p.pointee.nMass, j, kN > 0 ? 1 / kN : 0)
                    setLane(&p.pointee.relV, j, dot3(n, vB + cross3(wB, rB) - vA - cross3(wA, rA)))
                }
                let inv = 1 / Float(max(pc, 1))
                centerA *= inv
                centerB *= inv
                var t1 = man.frictionImpulse - dot3(man.frictionImpulse, n) * n
                let fl = len3(t1)
                var i1: Float = 0
                if fl > 1e-9 {
                    t1 /= fl
                    i1 = fl
                } else {
                    let rel = vB + cross3(wB, centerB) - vA - cross3(wA, centerA)
                    let tv = rel - dot3(rel, n) * n
                    let tl = len3(tv)
                    t1 = tl > 1e-6 ? tv / tl : anyPerpendicular(n)
                }
                let t2 = cross3(n, t1)
                setLane(&h.pointee.t1x, j, t1.x); setLane(&h.pointee.t1y, j, t1.y); setLane(&h.pointee.t1z, j, t1.z)
                setLane(&h.pointee.t2x, j, t2.x); setLane(&h.pointee.t2y, j, t2.y); setLane(&h.pointee.t2z, j, t2.z)
                let c1A = cross3(centerA, t1), c1B = cross3(centerB, t1), c2A = cross3(centerA, t2), c2B = cross3(centerB, t2)
                let ic1A = IA * c1A, ic1B = IB * c1B, ic2A = IA * c2A, ic2B = IB * c2B
                setLane(&h.pointee.c1Ax, j, c1A.x); setLane(&h.pointee.c1Ay, j, c1A.y); setLane(&h.pointee.c1Az, j, c1A.z)
                setLane(&h.pointee.c1Bx, j, c1B.x); setLane(&h.pointee.c1By, j, c1B.y); setLane(&h.pointee.c1Bz, j, c1B.z)
                setLane(&h.pointee.c2Ax, j, c2A.x); setLane(&h.pointee.c2Ay, j, c2A.y); setLane(&h.pointee.c2Az, j, c2A.z)
                setLane(&h.pointee.c2Bx, j, c2B.x); setLane(&h.pointee.c2By, j, c2B.y); setLane(&h.pointee.c2Bz, j, c2B.z)
                setLane(&h.pointee.ic1Ax, j, ic1A.x); setLane(&h.pointee.ic1Ay, j, ic1A.y); setLane(&h.pointee.ic1Az, j, ic1A.z)
                setLane(&h.pointee.ic1Bx, j, ic1B.x); setLane(&h.pointee.ic1By, j, ic1B.y); setLane(&h.pointee.ic1Bz, j, ic1B.z)
                setLane(&h.pointee.ic2Ax, j, ic2A.x); setLane(&h.pointee.ic2Ay, j, ic2A.y); setLane(&h.pointee.ic2Az, j, ic2A.z)
                setLane(&h.pointee.ic2Bx, j, ic2B.x); setLane(&h.pointee.ic2By, j, ic2B.y); setLane(&h.pointee.ic2Bz, j, ic2B.z)
                let k1 = mA + mB + dot3(c1A, ic1A) + dot3(c1B, ic1B)
                let k2 = mA + mB + dot3(c2A, ic2A) + dot3(c2B, ic2B)
                setLane(&h.pointee.t1Mass, j, k1 > 0 ? 1 / k1 : 0)
                setLane(&h.pointee.t2Mass, j, k2 > 0 ? 1 / k2 : 0)
                setLane(&h.pointee.t1Imp, j, i1)
                let inA = IA * n, inB = IB * n
                setLane(&h.pointee.inAx, j, inA.x); setLane(&h.pointee.inAy, j, inA.y); setLane(&h.pointee.inAz, j, inA.z)
                setLane(&h.pointee.inBx, j, inB.x); setLane(&h.pointee.inBy, j, inB.y); setLane(&h.pointee.inBz, j, inB.z)
                let kt = dot3(n, inA) + dot3(n, inB)
                setLane(&h.pointee.twistMass, j, kt > 0 ? 1 / kt : 0)
                setLane(&h.pointee.twistImp, j, man.twistImpulse)
                var radius: Float = 0
                for i in 0..<pc { radius += len3(man.point(i).anchorA - centerA) }
                setLane(&h.pointee.twistR, j, pc > 1 ? radius * inv : 0)
            }
            h.pointee.writeA = writeA
            h.pointee.writeB = writeB
            h.pointee.flags = flags
        }
    }

    func storeBundles(_ range: Range<Int>) {
        let cs = contacts.base
        let bs = bundles.base
        let ps = bundlePoints.base
        for k in range {
            let b = bs + k
            let pts = ps + Int(b.pointee.point)
            for lane in 0..<p3Lanes {
                let ci = Int(laneValue(b.pointee.contact, lane))
                if ci < 0 { continue }
                let c = cs + ci
                let count = Int(c.pointee.manifold.count)
                for i in 0..<count {
                    var mp = c.pointee.manifold.point(i)
                    mp.normalImpulse = laneValue(pts[i].nImp, lane)
                    mp.maxNormalImpulse = laneValue(pts[i].maxN, lane)
                    c.pointee.manifold.setPoint(i, mp)
                }
                let t1 = V3(laneValue(b.pointee.t1x, lane), laneValue(b.pointee.t1y, lane), laneValue(b.pointee.t1z, lane))
                let t2 = V3(laneValue(b.pointee.t2x, lane), laneValue(b.pointee.t2y, lane), laneValue(b.pointee.t2z, lane))
                c.pointee.manifold.frictionImpulse = laneValue(b.pointee.t1Imp, lane) * t1 + laneValue(b.pointee.t2Imp, lane) * t2
                c.pointee.manifold.twistImpulse = laneValue(b.pointee.twistImp, lane)
            }
        }
    }

    func solve(_ dt: Float, _ substeps: Int) {
        let h = dt / Float(substeps)
        let invH = 1 / h
        let contactHertz = min(def.contactHertz, 0.25 * Float(substeps) / dt)
        let soft = P3Softness(hertz: contactHertz, zeta: def.contactDampingRatio, h: h)
        let staticSoft = P3Softness(hertz: 2 * contactHertz, zeta: def.contactDampingRatio, h: h)
        let jointSoft = P3Softness(hertz: 2 * def.contactHertz, zeta: def.jointDampingRatio, h: h)

        let st = states.base
        let sm = sims.base
        for k in 0..<awake.count {
            let i = Int(awake[k])
            sm[i].c0 = sm[i].c
            sm[i].q0 = sm[i].q
            st[i].dp = .zero
            st[i].dq = SIMD4(0, 0, 0, 1)
            if sm[i].type == .dynamic {
                sm[i].invInertiaWorld = worldInertia(sm[i].q, sm[i].invInertiaLocal)
            }
        }

        prepareJoints(dt: dt, h: h, soft: jointSoft)
        colorContacts()
        let bundleCount = bundles.count
        let awakeCount = awake.count
        let workers = bundleCount >= def.parallelSolveBundles ? max(1, min(def.workers, P3WorkerPool.shared.maxWorkers)) : 1
        let sync = stageSync(workers > 1 ? p3MaxStages(substeps) : 0)
        let kernels = P3ContactKernels(st: st, bundles: bundles.base, points: bundlePoints.base)
        let awakeList = awake.base
        let g = def.gravity
        let maxAngular = 0.25 * Float.pi * invH
        let maxLinear = def.maxLinearSpeed
        let maxBias = def.contactPushMaxVelocity
        let threshold = def.restitutionThreshold
        let starts = colorStart.base
        let overflowStart = Int(starts[p3OverflowColor * p3PointClasses]), overflowEnd = Int(starts[(p3OverflowColor + 1) * p3PointClasses])
        var usedStages = 0
        P3WorkerPool.shared.run(workers: workers) { worker in
            var r = P3StageRunner(sync: sync, worker: worker, workers: workers)
            @inline(__always) func colors(_ serialFirst: () -> Void, _ body: (Int) -> Void) {
                r.serial {
                    serialFirst()
                    for k in overflowStart..<overflowEnd { body(k) }
                }
                for c in 0..<p3ColorCount {
                    let lo = Int(starts[c * p3PointClasses]), hi = Int(starts[(c + 1) * p3PointClasses])
                    guard hi > lo else { continue }
                    r.parallel(hi - lo, block: max(4, (hi - lo) / (workers * 4))) { a, b in
                        for k in (lo + a)..<(lo + b) { body(k) }
                    }
                }
            }
            r.parallel(bundleCount, block: 16) { lo, hi in
                self.prepareBundles(lo..<hi, soft: soft, staticSoft: staticSoft)
            }
            for _ in 0..<substeps {
                r.parallel(awakeCount, block: 256) { lo, hi in
                    for k in lo..<hi {
                        let i = Int(awakeList[k])
                        guard st[i].flags & P3BodyFlags.dynamic != 0 else { continue }
                        let s = sm + i
                        let linDamp = 1 / (1 + h * s.pointee.linearDamping)
                        let angDamp = 1 / (1 + h * s.pointee.angularDamping)
                        var v = st[i].v * linDamp + h * s.pointee.invMass * (s.pointee.mass * s.pointee.gravityScale * g + s.pointee.force)
                        var w = st[i].w * angDamp + h * (s.pointee.invInertiaWorld * s.pointee.torque)
                        let ww = lenSq3(w)
                        if ww > maxAngular * maxAngular { w *= maxAngular / ww.squareRoot() }
                        let vv = lenSq3(v)
                        if vv > maxLinear * maxLinear { v *= maxLinear / vv.squareRoot() }
                        st[i].v = v
                        st[i].w = w
                    }
                }
                colors({ self.warmStartJoints() }) { kernels.warmStart($0) }
                colors({ self.solveJoints(h: h, useBias: true) }) { kernels.solve($0, invH: invH, maxBias: maxBias, useBias: true) }
                r.parallel(awakeCount, block: 256) { lo, hi in
                    for k in lo..<hi {
                        let i = Int(awakeList[k])
                        let w = st[i].w
                        if lenSq3(w) > 0 { st[i].dqQuat = integrateQuat(st[i].dqQuat, w, h) }
                        st[i].dp4 += h * st[i].v4 * SIMD4(1, 1, 1, 0)
                    }
                }
                colors({ self.solveJoints(h: h, useBias: false) }) { kernels.solve($0, invH: invH, maxBias: maxBias, useBias: false) }
            }
            colors({}) { kernels.restitution($0, threshold: threshold) }
            r.parallel(bundleCount, block: 32) { lo, hi in
                self.storeBundles(lo..<hi)
            }
            if worker == 0 { usedStages = r.index }
        }
        resetStages(usedStages)
        storeJointImpulses()
    }
}

func p3MaxStages(_ substeps: Int) -> Int { 4 + substeps * (2 + 3 * (p3ColorCount + 1)) + p3ColorCount + 1 }
