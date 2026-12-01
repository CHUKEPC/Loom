import Foundation


typealias FW = SIMD4<Float>
typealias IW = SIMD4<Int32>
let p2Lanes = 4
let p2ColorCount = 24
let p2DynamicColorCount = 20
let p2OverflowColor = p2ColorCount
let p2Uncolored: UInt8 = 0xFF

struct P2PointW {
    var ax = FW(), ay = FW(), bx = FW(), by = FW()
    var base = FW(), relV = FW(), nImp = FW(), tImp = FW(), maxN = FW(), nMass = FW(), tMass = FW()
}

struct BundleFlags {
    static let rolling: UInt32 = 1
    static let restitution: UInt32 = 2
    static let twoPoints: UInt32 = 4
}

struct P2Bundle {
    var a = IW(), b = IW()
    var contact = IW(repeating: -1)
    var writeA: UInt32 = 0
    var writeB: UInt32 = 0
    var flags: UInt32 = 0
    var point: Int32 = 0
    var nx = FW(), ny = FW()
    var friction = FW(), restitution = FW()
    var rollRes = FW(), rollMass = FW(), rollImp = FW()
    var mA = FW(), iA = FW(), mB = FW(), iB = FW()
    var biasRate = FW(), massScale = FW(), impulseScale = FW()
}

@inline(__always) func laneValue(_ v: FW, _ i: Int) -> Float {
    withUnsafeBytes(of: v) { $0.load(fromByteOffset: i &* 4, as: Float.self) }
}

@inline(__always) func laneValue(_ v: IW, _ i: Int) -> Int32 {
    withUnsafeBytes(of: v) { $0.load(fromByteOffset: i &* 4, as: Int32.self) }
}

@inline(__always) func setLane(_ v: inout FW, _ i: Int, _ x: Float) {
    withUnsafeMutableBytes(of: &v) { $0.storeBytes(of: x, toByteOffset: i &* 4, as: Float.self) }
}

@inline(__always) func setLane(_ v: inout IW, _ i: Int, _ x: Int32) {
    withUnsafeMutableBytes(of: &v) { $0.storeBytes(of: x, toByteOffset: i &* 4, as: Int32.self) }
}

@inline(__always) func bodyRow(_ st: UnsafeMutablePointer<P2BodyState>, _ i: Int32, _ half: Int) -> FW {
    UnsafeRawPointer(st + Int(i)).loadUnaligned(fromByteOffset: half &* 16, as: FW.self)
}

@inline(__always) func transpose(_ r0: FW, _ r1: FW, _ r2: FW, _ r3: FW) -> (FW, FW, FW, FW) {
    let t0 = FW(lowHalf: r0.lowHalf, highHalf: r1.lowHalf)
    let t1 = FW(lowHalf: r2.lowHalf, highHalf: r3.lowHalf)
    let t2 = FW(lowHalf: r0.highHalf, highHalf: r1.highHalf)
    let t3 = FW(lowHalf: r2.highHalf, highHalf: r3.highHalf)
    return (FW(lowHalf: t0.evenHalf, highHalf: t1.evenHalf), FW(lowHalf: t0.oddHalf, highHalf: t1.oddHalf),
            FW(lowHalf: t2.evenHalf, highHalf: t3.evenHalf), FW(lowHalf: t2.oddHalf, highHalf: t3.oddHalf))
}

struct P2VelW {
    var vx: FW
    var vy: FW
    var w: FW
    var flags: FW
}

struct P2DeltaW {
    var dpx: FW, dpy: FW, dqc: FW, dqs: FW
}

@inline(__always) func gatherVelocities(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW) -> P2VelW {
    let (vx, vy, w, flags) = transpose(bodyRow(st, i[0], 0), bodyRow(st, i[1], 0), bodyRow(st, i[2], 0), bodyRow(st, i[3], 0))
    return P2VelW(vx: vx, vy: vy, w: w, flags: flags)
}

@inline(__always) func gatherDeltas(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW) -> P2DeltaW {
    let (dpx, dpy, dqc, dqs) = transpose(bodyRow(st, i[0], 1), bodyRow(st, i[1], 1), bodyRow(st, i[2], 1), bodyRow(st, i[3], 1))
    return P2DeltaW(dpx: dpx, dpy: dpy, dqc: dqc, dqs: dqs)
}

@inline(__always) func scatterVelocities(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW, _ mask: UInt32, _ v: P2VelW) {
    let (r0, r1, r2, r3) = transpose(v.vx, v.vy, v.w, v.flags)
    if mask & 1 != 0 { UnsafeMutableRawPointer(st + Int(i[0])).storeBytes(of: r0, as: FW.self) }
    if mask & 2 != 0 { UnsafeMutableRawPointer(st + Int(i[1])).storeBytes(of: r1, as: FW.self) }
    if mask & 4 != 0 { UnsafeMutableRawPointer(st + Int(i[2])).storeBytes(of: r2, as: FW.self) }
    if mask & 8 != 0 { UnsafeMutableRawPointer(st + Int(i[3])).storeBytes(of: r3, as: FW.self) }
}

@inline(__always) func clampW(_ x: FW, _ lo: FW, _ hi: FW) -> FW { vmin(vmax(x, lo), hi) }

struct P2Masses {
    var mA: FW, iA: FW, mB: FW, iB: FW
}

@inline(__always) func applyImpulse(_ A: inout P2VelW, _ B: inout P2VelW, _ p: P2PointW, _ px: FW, _ py: FW, _ m: P2Masses) {
    A.vx = nmad(m.mA, px, A.vx)
    A.vy = nmad(m.mA, py, A.vy)
    A.w = nmad(m.iA, nmad(p.ay, px, p.ax * py), A.w)
    B.vx = mad(m.mB, px, B.vx)
    B.vy = mad(m.mB, py, B.vy)
    B.w = mad(m.iB, nmad(p.by, px, p.bx * py), B.w)
}

@inline(__always) func relativeVelocity(_ A: P2VelW, _ B: P2VelW, _ p: P2PointW) -> (FW, FW) {
    (nmad(B.w, p.by, B.vx) - nmad(A.w, p.ay, A.vx), mad(B.w, p.bx, B.vy) - mad(A.w, p.ax, A.vy))
}

@inline(__always) func solveNormal(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ dA: P2DeltaW, _ dB: P2DeltaW, _ dpx: FW, _ dpy: FW, _ nx: FW, _ ny: FW, _ biasRate: FW, _ massScale: FW, _ impulseScale: FW, _ negMaxBias: FW, _ invH: FW, _ m: P2Masses, _ total: inout FW) {
    let prAx = nmad(dA.dqs, p.ay, dA.dqc * p.ax), prAy = mad(dA.dqs, p.ax, dA.dqc * p.ay)
    let prBx = nmad(dB.dqs, p.by, dB.dqc * p.bx), prBy = mad(dB.dqs, p.bx, dB.dqc * p.by)
    let s = mad(dpx + prBx - prAx, nx, mad(dpy + prBy - prAy, ny, p.base))
    let zero = FW()
    let one = FW(repeating: 1)
    let soft = vstep(s, zero)
    let hard = one - soft
    let bias = soft * vmax(biasRate * s, negMaxBias) + hard * (s * invH)
    let ms = mad(soft, massScale, hard)
    let isc = soft * impulseScale
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = nmad(p.nMass * ms, vn + bias, -(isc * p.nImp))
    let newImpulse = vmax(p.nImp + impulse, zero)
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    total += newImpulse
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

@inline(__always) func solveTangent(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ tx: FW, _ ty: FW, _ friction: FW, _ m: P2Masses) {
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vt = mad(dvx, tx, dvy * ty)
    let maxF = friction * p.nImp
    let newImpulse = clampW(nmad(p.tMass, vt, p.tImp), -maxF, maxF)
    let applied = newImpulse - p.tImp
    p.tImp = newImpulse
    applyImpulse(&A, &B, p, applied * tx, applied * ty, m)
}

@inline(__always) func solveRestitution(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ nx: FW, _ ny: FW, _ e: FW, _ hasE: FW, _ negThreshold: FW, _ m: P2Masses) {
    let zero = FW()
    let one = FW(repeating: 1)
    let active = hasE * vstep(p.relV, negThreshold) * (one - vstep(p.maxN, zero))
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = -p.nMass * mad(e, p.relV, vn)
    let candidate = vmax(p.nImp + impulse, zero)
    let newImpulse = active * candidate + (one - active) * p.nImp
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

struct P2ContactKernels {
    let st: UnsafeMutablePointer<P2BodyState>
    let bundles: UnsafeMutablePointer<P2Bundle>
    let points: UnsafeMutablePointer<P2PointW>

    @inline(__always) func masses(_ c: UnsafeMutablePointer<P2Bundle>) -> P2Masses {
        P2Masses(mA: c.pointee.mA, iA: c.pointee.iA, mB: c.pointee.mB, iB: c.pointee.iB)
    }

    @inline(__always) func warmStart(_ k: Int) {
        let c = bundles + k
        if c.pointee.flags & BundleFlags.twoPoints != 0 { warmStart(c, two: true) } else { warmStart(c, two: false) }
    }

    @inline(__always) func warmStart(_ c: UnsafeMutablePointer<P2Bundle>, two: Bool) {
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let nx = c.pointee.nx, ny = c.pointee.ny
        let m = masses(c)
        let pts = points + Int(c.pointee.point)
        let p1 = pts[0]
        applyImpulse(&A, &B, p1, mad(p1.nImp, nx, p1.tImp * ny), nmad(p1.tImp, nx, p1.nImp * ny), m)
        if two {
            let p2 = pts[1]
            applyImpulse(&A, &B, p2, mad(p2.nImp, nx, p2.tImp * ny), nmad(p2.tImp, nx, p2.nImp * ny), m)
        }
        if c.pointee.flags & BundleFlags.rolling != 0 {
            A.w = nmad(m.iA, c.pointee.rollImp, A.w)
            B.w = mad(m.iB, c.pointee.rollImp, B.w)
        }
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func solve(_ k: Int, invH: Float, maxBias: Float, useBias: Bool) {
        let c = bundles + k
        if c.pointee.flags & BundleFlags.twoPoints != 0 {
            solve(c, invH: invH, maxBias: maxBias, useBias: useBias, two: true)
        } else {
            solve(c, invH: invH, maxBias: maxBias, useBias: useBias, two: false)
        }
    }

    @inline(__always) func solve(_ c: UnsafeMutablePointer<P2Bundle>, invH: Float, maxBias: Float, useBias: Bool, two: Bool) {
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let dA = gatherDeltas(st, c.pointee.a)
        let dB = gatherDeltas(st, c.pointee.b)
        let dpx = dB.dpx - dA.dpx, dpy = dB.dpy - dA.dpy
        let nx = c.pointee.nx, ny = c.pointee.ny
        let m = masses(c)
        let biasRate = useBias ? c.pointee.biasRate : FW()
        let massScale = useBias ? c.pointee.massScale : FW(repeating: 1)
        let impulseScale = useBias ? c.pointee.impulseScale : FW()
        let negMaxBias = FW(repeating: -maxBias)
        let invHW = FW(repeating: invH)
        let pts = points + Int(c.pointee.point)
        var total = FW()
        solveNormal(&pts[0], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total)
        if two { solveNormal(&pts[1], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total) }
        let friction = c.pointee.friction
        solveTangent(&pts[0], &A, &B, ny, -nx, friction, m)
        if two { solveTangent(&pts[1], &A, &B, ny, -nx, friction, m) }
        if c.pointee.flags & BundleFlags.rolling != 0 {
            let delta = -c.pointee.rollMass * (B.w - A.w)
            let lambda = c.pointee.rollImp
            let maxLambda = c.pointee.rollRes * total
            let next = clampW(lambda + delta, -maxLambda, maxLambda)
            c.pointee.rollImp = next
            let applied = next - lambda
            A.w = nmad(m.iA, applied, A.w)
            B.w = mad(m.iB, applied, B.w)
        }
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func restitution(_ k: Int, threshold: Float) {
        let c = bundles + k
        guard c.pointee.flags & BundleFlags.restitution != 0 else { return }
        var A = gatherVelocities(st, c.pointee.a)
        var B = gatherVelocities(st, c.pointee.b)
        let nx = c.pointee.nx, ny = c.pointee.ny
        let m = masses(c)
        let e = c.pointee.restitution
        let hasE = FW(repeating: 1) - vstep(e, FW())
        let negThreshold = FW(repeating: -threshold)
        let pts = points + Int(c.pointee.point)
        solveRestitution(&pts[0], &A, &B, nx, ny, e, hasE, negThreshold, m)
        if c.pointee.flags & BundleFlags.twoPoints != 0 { solveRestitution(&pts[1], &A, &B, nx, ny, e, hasE, negThreshold, m) }
        scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }
}

extension P2World {
    func colorContacts() {
        let bodyWords = contacts.count > 0 ? (sims.count + 63) >> 6 : 0
        colorBits.removeAll()
        colorBits.resize(bodyWords * p2ColorCount, 0)
        let countSlots = 2 * (p2ColorCount + 1)
        colorCounts.removeAll()
        colorCounts.resize(countSlots, 0)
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
            c.pointee.color = p2Uncolored
            guard c.pointee.flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching else { continue }
            let a = Int(c.pointee.bodyA), b = Int(c.pointee.bodyB)
            let fa = st[a].flags, fb = st[b].flags
            guard (fa | fb) & BodyFlags.awake != 0 else { continue }
            let dynA = fa & BodyFlags.dynamic != 0, dynB = fb & BodyFlags.dynamic != 0
            var color = p2OverflowColor
            if dynA && dynB {
                for k in 0..<p2DynamicColorCount where free(k, a) && free(k, b) {
                    take(k, a); take(k, b); color = k
                    break
                }
            } else if dynA || dynB {
                let d = dynA ? a : b
                for k in 1..<p2ColorCount where free(k, d) {
                    take(k, d); color = k
                    break
                }
            }
            let one = color != p2OverflowColor && c.pointee.manifold.count < 2 ? 1 : 0
            counts[2 * color + one] += 1
            c.pointee.color = UInt8(color << 1 | one)
        }
        colorStart.removeAll()
        colorStart.resize(2 * (p2ColorCount + 1) + 1, 0)
        let starts = colorStart.base
        var total = 0
        var pointTotal = 0
        bundleMeta.removeAll()
        for k in 0...p2ColorCount {
            for one in 0...1 {
                starts[2 * k + one] = Int32(total)
                let n = Int(counts[2 * k + one])
                let b = k == p2OverflowColor ? n : (n + p2Lanes - 1) / p2Lanes
                let perBundle = one == 1 ? 1 : 2
                for _ in 0..<b {
                    bundleMeta.append(Int32(pointTotal << 1 | (one == 1 ? 0 : 1)))
                    pointTotal += perBundle
                }
                total += b
            }
        }
        starts[2 * (p2ColorCount + 1)] = Int32(total)
        slots.removeAll()
        slots.resize(total * p2Lanes, -1)
        let fill = counts
        for k in 0..<countSlots { fill[k] = 0 }
        let sl = slots.base
        for i in 0..<contactCount {
            let key = Int(cs[i].color)
            guard key != Int(p2Uncolored) else { continue }
            let n = Int(fill[key])
            fill[key] += 1
            let index = key >> 1 == p2OverflowColor ? (Int(starts[key]) + n) * p2Lanes : Int(starts[key]) * p2Lanes + n
            sl[index] = Int32(i)
        }
        bundles.resizeUninitialized(total)
        bundlePoints.resizeUninitialized(pointTotal)
    }

    func prepareBundles(_ range: Range<Int>, soft: P2Softness, staticSoft: P2Softness) {
        let st = states.base
        let sm = sims.base
        let sl = slots.base
        let cs = contacts.base
        let out = bundles.base
        let meta = bundleMeta.base
        let pointBase = bundlePoints.base
        for k in range {
            let base = k * p2Lanes
            let m = Int(meta[k])
            let two = m & 1 != 0
            let point = m >> 1
            let h = out + k
            h.initialize(to: P2Bundle())
            h.pointee.point = Int32(point)
            let pts = pointBase + point
            pts.initialize(to: P2PointW())
            if two { (pts + 1).initialize(to: P2PointW()) }
            var flags: UInt32 = two ? BundleFlags.twoPoints : 0
            var writeA: UInt32 = 0, writeB: UInt32 = 0
            let first = cs + Int(sl[base])
            for j in 0..<p2Lanes {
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
                if st[a].flags & BodyFlags.dynamic != 0 { writeA |= 1 << UInt32(j) }
                if st[b].flags & BodyFlags.dynamic != 0 { writeB |= 1 << UInt32(j) }
                let mA = sm[a].invMass, iA = sm[a].invI, mB = sm[b].invMass, iB = sm[b].invI
                setLane(&h.pointee.mA, j, mA)
                setLane(&h.pointee.iA, j, iA)
                setLane(&h.pointee.mB, j, mB)
                setLane(&h.pointee.iB, j, iB)
                let s = (mA == 0 || mB == 0) ? staticSoft : soft
                setLane(&h.pointee.biasRate, j, s.biasRate)
                setLane(&h.pointee.massScale, j, s.massScale)
                setLane(&h.pointee.impulseScale, j, s.impulseScale)
                let n = c.pointee.manifold.normal, t = rightPerp(n)
                setLane(&h.pointee.nx, j, n.x)
                setLane(&h.pointee.ny, j, n.y)
                setLane(&h.pointee.friction, j, c.pointee.friction)
                let e = c.pointee.restitution
                if e > 0 {
                    setLane(&h.pointee.restitution, j, e)
                    flags |= BundleFlags.restitution
                }
                let rr = c.pointee.rollingResistance
                if rr > 0 {
                    setLane(&h.pointee.rollRes, j, rr)
                    let kr = iA + iB
                    setLane(&h.pointee.rollMass, j, kr > 0 ? 1 / kr : 0)
                    flags |= BundleFlags.rolling
                }
                let vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
                @inline(__always) func prep(_ mp: P2ManifoldPoint, _ p: UnsafeMutablePointer<P2PointW>) {
                    let rA = mp.anchorA, rB = mp.anchorB
                    setLane(&p.pointee.ax, j, rA.x)
                    setLane(&p.pointee.ay, j, rA.y)
                    setLane(&p.pointee.bx, j, rB.x)
                    setLane(&p.pointee.by, j, rB.y)
                    setLane(&p.pointee.nImp, j, mp.normalImpulse)
                    setLane(&p.pointee.tImp, j, mp.tangentImpulse)
                    setLane(&p.pointee.base, j, mp.separation - dot(rB - rA, n))
                    let rnA = cross(rA, n), rnB = cross(rB, n)
                    let kN = mA + mB + iA * rnA * rnA + iB * rnB * rnB
                    setLane(&p.pointee.nMass, j, kN > 0 ? 1 / kN : 0)
                    let rtA = cross(rA, t), rtB = cross(rB, t)
                    let kT = mA + mB + iA * rtA * rtA + iB * rtB * rtB
                    setLane(&p.pointee.tMass, j, kT > 0 ? 1 / kT : 0)
                    setLane(&p.pointee.relV, j, dot(n, vB + cross(wB, rB) - vA - cross(wA, rA)))
                }
                prep(c.pointee.manifold.p0, pts)
                if two && c.pointee.manifold.count > 1 { prep(c.pointee.manifold.p1, pts + 1) }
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
            let two = b.pointee.flags & BundleFlags.twoPoints != 0
            for lane in 0..<p2Lanes {
                let ci = Int(laneValue(b.pointee.contact, lane))
                if ci < 0 { continue }
                let c = cs + ci
                c.pointee.manifold.p0.normalImpulse = laneValue(pts[0].nImp, lane)
                c.pointee.manifold.p0.tangentImpulse = laneValue(pts[0].tImp, lane)
                c.pointee.manifold.p0.maxNormalImpulse = laneValue(pts[0].maxN, lane)
                if two && c.pointee.manifold.count > 1 {
                    c.pointee.manifold.p1.normalImpulse = laneValue(pts[1].nImp, lane)
                    c.pointee.manifold.p1.tangentImpulse = laneValue(pts[1].tImp, lane)
                    c.pointee.manifold.p1.maxNormalImpulse = laneValue(pts[1].maxN, lane)
                }
            }
        }
    }
}
