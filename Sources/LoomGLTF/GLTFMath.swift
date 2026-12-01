import Foundation
import simd

enum GLTFMath {
    static func tqs(_ t: GF3, _ r: GF4, _ s: GF3) -> GM4 {
        let rot = simd_float3x3(simd_quatf(vector: r))
        return GM4(columns: (
            GF4(rot.columns.0 * s.x, 0),
            GF4(rot.columns.1 * s.y, 0),
            GF4(rot.columns.2 * s.z, 0),
            GF4(t, 1)
        ))
    }

    static func normalized(_ q: GF4) -> GF4 {
        let l = simd_length(q)
        guard l.isFinite, l > 1e-6 else { return GF4(0, 0, 0, 1) }
        return q / l
    }

    static func decompose(_ m: GM4) -> (GF3, GF4, GF3) {
        let t = GF3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let c0 = GF3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let c1 = GF3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let c2 = GF3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var sx = simd_length(c0)
        let sy = simd_length(c1)
        let sz = simd_length(c2)
        if simd_determinant(simd_float3x3(c0, c1, c2)) < 0 { sx = -sx }
        guard abs(sx) > 1e-8, sy > 1e-8, sz > 1e-8, sx.isFinite, sy.isFinite, sz.isFinite else {
            return (t, GF4(0, 0, 0, 1), GF3(sx.isFinite ? sx : 0, sy.isFinite ? sy : 0, sz.isFinite ? sz : 0))
        }
        let rot = simd_float3x3(c0 / sx, c1 / sy, c2 / sz)
        let q = simd_quatf(rot).vector
        return (t, normalized(q), GF3(sx, sy, sz))
    }

    static func isFinite(_ m: GM4) -> Bool {
        let a = m.columns.0, b = m.columns.1, c = m.columns.2, d = m.columns.3
        let s = a + b + c + d
        return s.x.isFinite && s.y.isFinite && s.z.isFinite && s.w.isFinite
            && simd_reduce_max(simd_abs(a)).isFinite && simd_reduce_max(simd_abs(b)).isFinite
            && simd_reduce_max(simd_abs(c)).isFinite && simd_reduce_max(simd_abs(d)).isFinite
    }

    static func safeInverse(_ m: GM4) -> GM4 {
        let det = simd_determinant(m)
        guard det.isFinite, abs(det) > 1e-12 else { return matrix_identity_float4x4 }
        let inv = m.inverse
        return isFinite(inv) ? inv : matrix_identity_float4x4
    }

    static func close(_ a: GM4, _ b: GM4) -> Bool {
        var diff: Float = 0
        var mag: Float = 0
        for c in 0 ..< 4 {
            diff = max(diff, simd_reduce_max(simd_abs(a[c] - b[c])))
            mag = max(mag, simd_reduce_max(simd_abs(a[c])))
        }
        return diff <= 1e-4 * (1 + mag)
    }

    static func srgb(_ linear: Float) -> Float {
        let c = min(1, max(0, linear))
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func triangles(_ indices: [UInt32], mode: Int) -> [UInt32] {
        switch mode {
        case 4:
            let n = indices.count - indices.count % 3
            return n == indices.count ? indices : Array(indices[0 ..< n])
        case 5:
            guard indices.count >= 3 else { return [] }
            var out: [UInt32] = []
            out.reserveCapacity((indices.count - 2) * 3)
            for i in 0 ..< indices.count - 2 {
                if i & 1 == 0 {
                    out.append(indices[i]); out.append(indices[i + 1]); out.append(indices[i + 2])
                } else {
                    out.append(indices[i + 1]); out.append(indices[i]); out.append(indices[i + 2])
                }
            }
            return out
        case 6:
            guard indices.count >= 3 else { return [] }
            var out: [UInt32] = []
            out.reserveCapacity((indices.count - 2) * 3)
            for i in 1 ..< indices.count - 1 {
                out.append(indices[i]); out.append(indices[i + 1]); out.append(indices[0])
            }
            return out
        default:
            return []
        }
    }

    static func bake(_ m: GM4, positions: inout [Float], normals: inout [Float], indices: inout [UInt32]) {
        let linear = simd_float3x3(GF3(m.columns.0.x, m.columns.0.y, m.columns.0.z), GF3(m.columns.1.x, m.columns.1.y, m.columns.1.z), GF3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let det = simd_determinant(linear)
        let normalMatrix = abs(det) > 1e-12 ? linear.inverse.transpose : linear
        var i = 0
        while i + 2 < positions.count {
            let p = m * GF4(positions[i], positions[i + 1], positions[i + 2], 1)
            positions[i] = p.x; positions[i + 1] = p.y; positions[i + 2] = p.z
            if i + 2 < normals.count {
                let n = normalMatrix * GF3(normals[i], normals[i + 1], normals[i + 2])
                let l = simd_length(n)
                let u = l > 1e-8 && l.isFinite ? n / l : GF3(0, 1, 0)
                normals[i] = u.x; normals[i + 1] = u.y; normals[i + 2] = u.z
            }
            i += 3
        }
        if det < 0 {
            var t = 0
            while t + 2 < indices.count {
                indices.swapAt(t + 1, t + 2)
                t += 3
            }
        }
    }
}
