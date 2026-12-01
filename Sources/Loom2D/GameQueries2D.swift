import Foundation
import simd
import LoomGame

extension P2World {
    public func castBox(halfSize: V2, radius: Float = 0, from: V2, translation d: V2, ignore: Int32, category: UInt32, mask: UInt32, oneWay: Bool) -> LoomCastHit? {
        let move = length(d)
        guard p2Valid(from), p2Valid(d), move > 1e-9,
              p2Valid(halfSize), halfSize.x >= 0, halfSize.y >= 0,
              p2Valid(radius), radius >= 0 else { return nil }
        let inflate = halfSize + V2(radius, radius)
        let lo = vmin(from, from + d) - inflate, hi = vmax(from, from + d) + inflate
        queryResults.removeAll()
        let box = P2AABB(lower: lo, upper: hi)
        staticTree.query(box, into: &queryResults)
        dynamicTree.query(box, into: &queryResults)
        var best: LoomCastHit?
        var limit: Float = 1
        let fallback = -d / move
        for k in 0..<queryResults.count {
            let s = queryResults[k]
            let sh = shapes[s]
            guard sh.body != ignore, sh.flags & ShapeFlags.sensor == 0, sh.category & mask != 0, category & sh.mask != 0 else { continue }
            let isOneWay = sh.flags & ShapeFlags.oneWay != 0
            if isOneWay && !oneWay { continue }
            var obstacle = worldPoly(s, sims[sh.body].transform)
            let count = obstacle.count
            var t: Float = 0
            var found = false
            var normal = fallback
            for iteration in 0..<30 {
                var cast = P2LocalPoly()
                cast.count = 4
                let c = from + d * t
                cast.v.0 = c + V2(-halfSize.x, -halfSize.y)
                cast.v.1 = c + V2(halfSize.x, -halfSize.y)
                cast.v.2 = c + V2(halfSize.x, halfSize.y)
                cast.v.3 = c + V2(-halfSize.x, halfSize.y)
                let r = withLocal(&cast) { av, _ in withLocal(&obstacle) { bv, _ in P2Distance.distance(av, 4, bv, count) } }
                let gap = r.distance - radius - sh.radius
                if gap <= p2LinearSlop {
                    if iteration == 0 && isOneWay { break }
                    let sep = r.pA - r.pB
                    let l = length(sep)
                    if l > 1e-6 { normal = sep / l }
                    found = true
                    break
                }
                t += gap / move
                if t >= limit { break }
            }
            guard found, t < limit else { continue }
            if isOneWay && normal.y > -0.5 { continue }
            limit = t
            best = LoomCastHit(fraction: t, normal: normal, body: sh.body, velocity: sims[sh.body].type == .static ? .zero : states[sh.body].v, oneWay: isOneWay)
        }
        return best
    }
}

struct P2PlatformerWorld: LoomPlatformerWorld {
    unowned let world: P2World
    let body: Int32
    let category: UInt32
    let mask: UInt32

    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by: SIMD2<Float>, oneWay: Bool) -> LoomCastHit? {
        world.castBox(halfSize: halfSize, from: from, translation: by, ignore: body, category: category, mask: mask, oneWay: oneWay)
    }
}
