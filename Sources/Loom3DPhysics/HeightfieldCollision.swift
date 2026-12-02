import simd

extension P3World {
    package func addHeightfield(_ body: Int32, samples: P3HeightSamples, cell: V3, definition: P3ShapeDef, initialRanges: [SIMD2<Float>]? = nil) -> [Int32] {
        guard isValid(body), sims[body].type == .static, samples.columns >= 2, samples.rows >= 2,
              p3Valid(cell), abs(cell.x) >= 1e-6, abs(cell.y) >= 1e-6, abs(cell.z) >= 1e-6,
              validShapeDefinition(definition) else { return [] }
        let rotation = definition.rotation
        let local = P3Transform(p: definition.position, q: simd_length(rotation.vector) > 1e-6 ? simd_normalize(rotation) : p3Identity)
        var ids: [Int32] = []
        let side = P3HeightSamples.patchSide
        let count = ((samples.columns - 2) / side + 1) * ((samples.rows - 2) / side + 1)
        guard canInsertShapes(count) else { return [] }
        ids.reserveCapacity(count)
        let ranges = initialRanges.flatMap { values in
            values.count == count && values.allSatisfy { p3Valid($0.x) && p3Valid($0.y) && $0.x <= $0.y } ? values : nil
        }
        for j in stride(from: 0, to: samples.rows - 1, by: side) {
            for i in stride(from: 0, to: samples.columns - 1, by: side) {
                var patch = P3HeightfieldPatch(samples: samples, x: i..<min(i + side, samples.columns - 1),
                                               z: j..<min(j + side, samples.rows - 1), cell: cell)
                patch.refit(ranges?[ids.count])
                let index: Int32
                if let slot = freeHeightfields.popLast() {
                    index = slot
                    heightfields[Int(index)] = patch
                } else {
                    index = Int32(heightfields.count)
                    heightfields.append(patch)
                }
                ids.append(insertShape(body, kind: .heightfield, poly: index, radius: 0, halfHeight: 0, local: local, definition))
            }
        }
        return ids
    }

    package func refitHeightfield(_ id: Int32) {
        guard isLiveShape(id), shapes[id].kind == .heightfield else { return }
        let shape = shapes[id]
        let index = Int(shape.poly)
        guard index >= 0, index < heightfields.count, heightfields[index] != nil else { return }
        heightfields[index]?.refit()
        let box = shapeAABB(id, sims[shape.body].transform)
        shapes[id].tight = box
        if box != shape.fat {
            staticTree.move(shape.proxy, box)
            shapes[id].fat = box
        }
        wakeHeightfieldOverlaps(in: box.union(shape.fat))
    }

    func wakeHeightfieldOverlaps(in box: P3AABB) {
        dynamicTree.visit(box.inflated(p3SpeculativeDistance)) { id in
            wake(shapes[id].body)
            markMoved(id)
        }
    }

    func visitProxies(_ id: Int32, bounds: @autoclosure () -> P3AABB, translation: V3 = .zero, _ visit: (P3Proxy) -> Void) {
        guard shapes[id].kind == .heightfield else { visit(shapeProxy(id)); return }
        guard let patch = heightfieldPatch(shapes[id].poly) else { return }
        withUnsafeTemporaryAllocation(of: V3.self, capacity: 3) { vertices in
            let base = vertices.baseAddress!
            patch.visit(bounds(), translation: translation) { a, b, c, _ in
                base.initialize(to: a)
                (base + 1).initialize(to: b)
                (base + 2).initialize(to: c)
                visit(P3Proxy(verts: UnsafePointer(base), count: vertices.count, radius: 0))
                base.deinitialize(count: vertices.count)
            }
        }
    }

    func heightfieldManifold(_ s: Int32, _ patch: P3HeightfieldPatch, _ xf: P3Transform, _ inverse: P3Transform, _ scratch: P3Scratch) -> P3LocalManifold {
        let shape = shapes[s]
        let proxy = shapeProxy(s)
        let diagonal = V3(1 / patch.cell.x, 0, 1 / patch.cell.z)
        var lo = inverse.apply(proxy.vertex(0)), hi = lo
        var near = dot3(lo, diagonal), far = near
        for i in 1..<proxy.count {
            let vertex = inverse.apply(proxy.vertex(i))
            lo = vmin3(lo, vertex)
            hi = vmax3(hi, vertex)
            let projection = dot3(vertex, diagonal)
            near = min(near, projection)
            far = max(far, projection)
        }
        let margin = (proxy.radius + p3SpeculativeDistance) * len3(diagonal) + 1e-4 * (1 + max(abs(near), abs(far)))
        near -= margin
        far += margin
        let box = P3AABB(lower: lo, upper: hi).inflated(proxy.radius).inflated(p3SpeculativeDistance)
        var best = P3LocalManifold()
        var deepest = Float.infinity
        var points: [P3ClipVertex] = []
        swap(&points, &scratch.terrainPoints)
        defer { swap(&points, &scratch.terrainPoints) }
        var count = 0
        func reduce() {
            var m = P3LocalManifold()
            P3Collide.reduce(&points, count, best.normal, &m)
            count = m.count
            for i in 0..<count {
                let p = m.point(i)
                points[i] = P3ClipVertex(p: p.p, key: p.id, sep: p.separation)
            }
        }
        patch.visit(box) { a, b, c, key in
            let boundary = dot3(b, diagonal)
            if key & 1 == 0 ? near > boundary : far < boundary { return }
            if shape.kind == .sphere {
                let center = inverse.p
                let nearest = simd_clamp(center, vmin3(a, vmin3(b, c)), vmax3(a, vmax3(b, c)))
                let reach = shape.radius + min(deepest, p3SpeculativeDistance)
                if lenSq3(nearest - center) > reach * reach { return }
            }
            let verts = scratch.triVerts, planes = scratch.triPlanes
            verts[0] = a
            verts[1] = b
            verts[2] = c
            let n = norm3(cross3(b - a, c - a))
            planes[0] = SIMD4(n, dot3(n, a))
            planes[1] = -planes[0]
            let tri = P3PolyView(verts: UnsafePointer(verts), planes: UnsafePointer(planes), faces: UnsafePointer(polyFaces.base + Int(triangleFaceStart)),
                                 faceVerts: UnsafePointer(polyFaceVerts.base), edges: UnsafePointer(polyEdges.base + Int(triangleEdgeStart)),
                                 vCount: 3, fCount: 2, eCount: 3, flat: true, centroid: (a + b + c) / 3)
            let m: P3LocalManifold
            switch shape.kind {
            case .sphere: m = P3Collide.spherePoly(shape.radius, tri, xf)
            case .capsule:
                let h = V3(0, shape.halfHeight, 0)
                m = P3Collide.segmentPoly(h, -h, shape.radius, tri, xf, scratch)
            case .poly:
                var cache = P3SatCache()
                m = P3Collide.polys(polyView(shape.poly), tri, xf, scratch, &cache, terrainHull: polys[shape.poly])
            default: return
            }
            for i in 0..<m.count {
                let p = m.point(i)
                let id = (key << 21) | ((p.id ^ (p.id >> 11)) & 0x1F_FFFF)
                let aligned = dot3(best.normal, m.normal) > 0.95
                if p.separation < deepest {
                    deepest = p.separation
                    best.normal = m.normal
                    if !aligned { count = 0 }
                    if shape.kind == .sphere {
                        best.count = 0
                        best.add(p.p, p.separation, id)
                    }
                } else if !aligned { continue }
                if shape.kind != .sphere {
                    if count >= 32 { reduce() }
                    guard count < 32 else { continue }
                    points[count] = P3ClipVertex(p: p.p, key: id, sep: p.separation)
                    count += 1
                }
            }
        }
        if count > 0 { P3Collide.reduce(&points, count, best.normal, &best) }
        return best
    }
}

extension P3Collide {
    static func triangleContainsContact(_ near: V3, _ opposite: V3, _ a: V3, _ b: V3, _ c: V3, _ plane: SIMD4<Float>, _ separation: Float) -> Bool {
        let n = V3(plane.x, plane.y, plane.z)
        var far = opposite
        let low = dot3(n, near), high = dot3(n, far)
        let depth = max(0, -separation)
        let clearance = depth + 0.0001 + max(abs(dot3(n, a) - plane.w), max(abs(dot3(n, b) - plane.w), abs(dot3(n, c) - plane.w)))
        if low < plane.w, high > low {
            far = near + (far - near) * min(1, max(0, (plane.w + clearance - low) / (high - low)))
        } else {
            far = near
        }
        let face = cross3(b - a, c - a)
        func inside(_ p: V3, _ q: V3) -> Bool {
            let inward = cross3(face, q - p)
            return min(dot3(inward, near - p), dot3(inward, far - p)) > clearance * len3(inward)
        }
        return inside(a, b) && inside(b, c) && inside(c, a)
    }

    static func triangleEdges(_ hull: P3PolyView, _ p: V3, _ q: V3, _ r: V3, _ center: V3, _ geometry: P3PolyData, _ faceSep: Float) -> (sep: Float, axis: V3, i: Int, j: Int) {
        let d0 = q - p, d1 = r - q, d2 = p - r
        let lengths = V3(len3(d0), len3(d1), len3(d2))
        let delta = center - hull.centroid
        var best = -Float.infinity, normal = V3.zero, edge = -1, side = -1
        let threshold = min(p3SpeculativeDistance, max(faceSep, 1.05 * faceSep) + 0.1 * p3LinearSlop)
        let radius = geometry.interiorRadius - 1e-4 * (1 + len3(center) + len3(p) + len3(q) + len3(r) + geometry.interiorRadius)
        for step in 0..<(geometry.isBox ? 3 : hull.eCount) {
            let i = geometry.isBox ? P3HullBuilder.boxEdgeDirections[step] : step
            let e = hull.edges[i]
            let d = hull.verts[Int(e.v2)] - hull.verts[Int(e.v1)]
            let a = cross3(d, d0), b = cross3(d, d1), c = cross3(d, d2)
            let l = V3(len3(a), len3(b), len3(c))
            let valid = l .>= lengths * (1e-5 * len3(d)) + 1e-9
            let divisor = l.replacing(with: V3(repeating: 1), where: .!valid)
            let x = V3(a.x, b.x, c.x) / divisor
            let y = V3(a.y, b.y, c.y) / divisor
            let z = V3(a.z, b.z, c.z) / divisor
            func project(_ v: V3) -> V3 { x * v.x + y * v.y + z * v.z }
            let p0 = project(p), p1 = project(q), p2 = project(r)
            let loB = vmin3(p0, vmin3(p1, p2)), hiB = vmax3(p0, vmax3(p1, p2))
            let origin = project(hull.centroid)
            let bound = vmax3(loB - origin, origin - hiB) - radius
            if !any(bound .> V3(repeating: max(best, threshold))) { continue }
            var lo = project(hull.verts[0]), hi = lo
            for k in 1..<hull.vCount {
                let v = project(hull.verts[k])
                lo = vmin3(lo, v)
                hi = vmax3(hi, v)
            }
            let positive = loB - hi, negative = lo - hiB
            let separation = vmax3(positive, negative).replacing(with: V3(repeating: -.infinity), where: .!valid)
            if any(separation .> V3(repeating: best)) {
                for j in 0..<3 where separation[j] > best {
                    best = separation[j]
                    edge = i
                    side = j
                    normal = V3(x[j], y[j], z[j])
                    if negative[j] > positive[j] || (negative[j] == positive[j] && dot3(normal, delta) < 0) { normal = -normal }
                    if best > p3SpeculativeDistance { return (best, normal, edge, side) }
                }
            }
        }
        return (best, normal, edge, side)
    }
}
