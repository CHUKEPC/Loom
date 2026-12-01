import simd

package final class P3HeightSamples {
    package static let patchSide = 32
    package private(set) var heights: [Float]
    package let columns: Int
    package let rows: Int
    let step: Float

    package init(_ heights: [Float], columns: Int, rows: Int, step: Float = 0) {
        guard columns >= 2, rows >= 2,
              columns <= (1 << 21) / rows, heights.count == columns * rows else {
            self.heights = []
            self.columns = 0
            self.rows = 0
            self.step = 0
            return
        }
        self.heights = heights.allSatisfy({ p3Valid($0) }) ? heights : heights.map { p3Valid($0) ? $0 : 0 }
        self.columns = columns
        self.rows = rows
        self.step = step >= 1e-6 && p3Valid(step) ? step : 0
    }

    package func setHeight(_ height: Float, at index: Int) {
        guard heights.indices.contains(index), p3Valid(height) else { return }
        heights[index] = height
    }

    @inline(__always) func elevation(_ i: Int) -> Float {
        let h = heights[i]
        return step > 0 ? (h / step).rounded() * step : h
    }

    func heightRange(x: Range<Int>, z: Range<Int>) -> SIMD2<Float> {
        var lo = Float.infinity, hi = -Float.infinity
        for j in z.lowerBound...z.upperBound {
            let row = j * columns
            for i in x.lowerBound...x.upperBound {
                let h = elevation(row + i)
                lo = min(lo, h)
                hi = max(hi, h)
            }
        }
        return SIMD2(lo, hi)
    }

    package func patchHeightRanges() -> [SIMD2<Float>] {
        var ranges: [SIMD2<Float>] = []
        for j in stride(from: 0, to: rows - 1, by: Self.patchSide) {
            for i in stride(from: 0, to: columns - 1, by: Self.patchSide) {
                ranges.append(heightRange(x: i..<min(i + Self.patchSide, columns - 1), z: j..<min(j + Self.patchSide, rows - 1)))
            }
        }
        return ranges
    }
}

struct P3HeightfieldPatch {
    let samples: P3HeightSamples
    let x: Range<Int>
    let z: Range<Int>
    let cell: V3
    var bounds = P3AABB(lower: .zero, upper: .zero)

    mutating func refit(_ range: SIMD2<Float>? = nil) {
        let heights = range ?? samples.heightRange(x: x, z: z)
        let a = V3(Float(x.lowerBound), heights.x, Float(z.lowerBound)) * cell
        let b = V3(Float(x.upperBound), heights.y, Float(z.upperBound)) * cell
        bounds = P3AABB(lower: vmin3(a, b), upper: vmax3(a, b))
    }

    func visit(_ box: P3AABB, translation: V3 = .zero, _ triangle: (V3, V3, V3, UInt32) -> Void) {
        let end = P3AABB(lower: box.lower + translation, upper: box.upper + translation)
        let sweep = box.union(end)
        guard bounds.overlaps(sweep) else { return }
        let a = box.lower / cell, b = box.upper / cell
        let dx = translation.x / cell.x, dz = translation.z / cell.z
        let x0 = min(a.x, b.x), x1 = max(a.x, b.x)
        let z0 = min(a.z, b.z), z1 = max(a.z, b.z)
        func cells(_ lo: Float, _ hi: Float, _ range: Range<Int>) -> Range<Int> {
            let first = max(Float(range.lowerBound), lo.rounded(.up) - 1)
            let last = min(Float(range.upperBound - 1), hi.rounded(.down))
            return first <= last ? Int(first)..<(Int(last) + 1) : 0..<0
        }
        for j in cells(z0 + min(dz, 0), z1 + max(dz, 0), z) {
            var enter: Float = 0, exit: Float = 1
            if dz != 0 {
                let near = (Float(j) - z1) / dz
                let far = (Float(j + 1) - z0) / dz
                enter = max(0, min(near, far))
                exit = min(1, max(near, far))
            }
            for i in cells(x0 + min(dx * enter, dx * exit), x1 + max(dx * enter, dx * exit), x) {
                visitCell(i, j, lowY: sweep.lower.y, highY: sweep.upper.y, triangle)
            }
        }
    }

    private func visitCell(_ i: Int, _ j: Int, lowY: Float, highY: Float, _ triangle: (V3, V3, V3, UInt32) -> Void) {
        let k = j * samples.columns + i
        let h0 = samples.elevation(k) * cell.y, h1 = samples.elevation(k + 1) * cell.y
        let h2 = samples.elevation(k + samples.columns) * cell.y, h3 = samples.elevation(k + samples.columns + 1) * cell.y
        let left = Float(i) * cell.x, right = Float(i + 1) * cell.x
        let back = Float(j) * cell.z, front = Float(j + 1) * cell.z
        let b = V3(right, h1, back), c = V3(left, h2, front)
        let key = UInt32((j - z.lowerBound) * x.count + i - x.lowerBound) * 2
        let low = min(h1, h2), high = max(h1, h2)
        if max(h0, high) >= lowY && min(h0, low) <= highY {
            triangle(V3(left, h0, back), c, b, key)
        }
        if max(h3, high) >= lowY && min(h3, low) <= highY {
            triangle(b, c, V3(right, h3, front), key + 1)
        }
    }

    func ray(from origin: V3, direction: V3, limit: Float, _ triangle: (V3, V3, V3) -> Float) {
        let u = origin.x / cell.x, v = origin.z / cell.z
        let du = direction.x / cell.x, dv = direction.z / cell.z
        guard u.isFinite, v.isFinite, du.isFinite, dv.isFinite else { return }
        var enter: Float = 0, exit = limit
        func clip(_ p: Float, _ d: Float, _ range: Range<Int>) -> Bool {
            let lo = Float(range.lowerBound), hi = Float(range.upperBound)
            if d == 0 { return p >= lo && p <= hi }
            let a = (lo - p) / d, b = (hi - p) / d
            enter = max(enter, min(a, b))
            exit = min(exit, max(a, b))
            return enter <= exit
        }
        guard clip(u, du, x), clip(v, dv, z) else { return }
        func index(_ p: Float, _ range: Range<Int>) -> Int {
            Int(min(Float(range.upperBound - 1), max(Float(range.lowerBound), p)))
        }
        let startX = u + du * enter, startZ = v + dv * enter
        guard startX.isFinite, startZ.isFinite else { return }
        var i = index(startX, x), j = index(startZ, z)
        let stepX = du >= 0 ? 1 : -1, stepZ = dv >= 0 ? 1 : -1
        while x.contains(i) && z.contains(j) {
            let tx = du == 0 ? Float.infinity : (Float(i + (du > 0 ? 1 : 0)) - u) / du
            let tz = dv == 0 ? Float.infinity : (Float(j + (dv > 0 ? 1 : 0)) - v) / dv
            visitCell(i, j, lowY: -.infinity, highY: .infinity) { a, b, c, _ in
                exit = min(exit, triangle(a, b, c))
            }
            if min(tx, tz) >= exit { break }
            if tx <= tz { i += stepX }
            if tz <= tx { j += stepZ }
        }
    }
}

extension P3Proxy {
    func bounds(in xf: P3Transform) -> P3AABB {
        var lo = xf.apply(vertex(0)), hi = lo
        for i in 1..<count {
            let p = xf.apply(vertex(i))
            lo = vmin3(lo, p)
            hi = vmax3(hi, p)
        }
        return P3AABB(lower: lo, upper: hi).inflated(radius)
    }
}
