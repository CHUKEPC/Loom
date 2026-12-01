import Foundation
import simd

public struct Vertex3D: Equatable {
    public var x: Float, y: Float, z: Float
    public var normal: UInt32
    public var color: UInt32

    @inline(__always)
    init(_ p: F3, _ n: F3, _ color: UInt32) {
        x = p.x; y = p.y; z = p.z
        let safe = n.x.isFinite && n.y.isFinite && n.z.isFinite ? n : F3(0, 1, 0)
        let q = simd_clamp(safe, F3(repeating: -1), F3(repeating: 1)) * 127
        normal = UInt32(UInt8(bitPattern: Int8(q.x.rounded()))) | UInt32(UInt8(bitPattern: Int8(q.y.rounded()))) << 8 | UInt32(UInt8(bitPattern: Int8(q.z.rounded()))) << 16
        self.color = color
    }

    public var position: F3 { F3(x, y, z) }
}

public struct MeshData {
    public var vertices: [Vertex3D] = []
    public var indices: [UInt32] = []
    public var lo = F3(repeating: 0)
    public var hi = F3(repeating: 0)
    public var triangles: Int { indices.count / 3 }

    var isValidForUpload: Bool {
        !vertices.isEmpty && !indices.isEmpty && indices.count % 3 == 0
            && vertices.allSatisfy { abs($0.x) <= 1e9 && abs($0.y) <= 1e9 && abs($0.z) <= 1e9 }
            && indices.allSatisfy { Int($0) < vertices.count }
    }

    mutating func quad(_ a: F3, _ b: F3, _ c: F3, _ d: F3, _ n: F3, _ colors: (UInt32, UInt32, UInt32, UInt32), flip: Bool = false) {
        let base = UInt32(vertices.count)
        vertices.append(Vertex3D(a, n, colors.0))
        vertices.append(Vertex3D(b, n, colors.1))
        vertices.append(Vertex3D(c, n, colors.2))
        vertices.append(Vertex3D(d, n, colors.3))
        if flip {
            indices += [base + 1, base + 2, base + 3, base + 1, base + 3, base]
        } else {
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
    }

    mutating func computeBounds() {
        guard let first = vertices.first else { return }
        var l = first.position, h = first.position
        for v in vertices {
            l = simd_min(l, v.position)
            h = simd_max(h, v.position)
        }
        lo = l
        hi = h
    }
}

public enum Primitives {
    static let white: UInt32 = 0xFFFF_FFFF

    public static func box() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        let faces: [(F3, F3, F3)] = [
            (F3(1, 0, 0), F3(0, 0, -1), F3(0, 1, 0)), (F3(-1, 0, 0), F3(0, 0, 1), F3(0, 1, 0)),
            (F3(0, 1, 0), F3(1, 0, 0), F3(0, 0, -1)), (F3(0, -1, 0), F3(1, 0, 0), F3(0, 0, 1)),
            (F3(0, 0, 1), F3(1, 0, 0), F3(0, 1, 0)), (F3(0, 0, -1), F3(-1, 0, 0), F3(0, 1, 0)),
        ]
        for (n, u, v) in faces {
            let c = n * h
            m.quad(c - u * h - v * h, c + u * h - v * h, c + u * h + v * h, c - u * h + v * h, n, (white, white, white, white))
        }
        m.computeBounds()
        return m
    }

    public static func card() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        m.quad(F3(-h, -h, 0), F3(h, -h, 0), F3(h, h, 0), F3(-h, h, 0), F3(0, 0, 1), (white, white, white, white))
        m.computeBounds()
        return m
    }

    public static func plane() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        m.quad(F3(-h, 0, h), F3(h, 0, h), F3(h, 0, -h), F3(-h, 0, -h), F3(0, 1, 0), (white, white, white, white))
        m.computeBounds()
        return m
    }

    public static func sphere(segments: Int = 24, rings: Int = 16) -> MeshData {
        var m = MeshData()
        guard (3...256).contains(segments), (2...256).contains(rings) else { return m }
        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi
            for s in 0...segments {
                let u = Float(s) / Float(segments)
                let theta = u * 2 * .pi
                let n = F3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
                m.vertices.append(Vertex3D(n * 0.5, n, white))
            }
        }
        let row = UInt32(segments + 1)
        for r in 0..<UInt32(rings) {
            for s in 0..<UInt32(segments) {
                let a = r * row + s, b = a + row
                m.indices += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        m.computeBounds()
        return m
    }

    public static func cylinder(segments: Int = 24) -> MeshData {
        var m = MeshData()
        guard (3...256).contains(segments) else { return m }
        let h: Float = 0.5
        for s in 0...segments {
            let t = Float(s) / Float(segments) * 2 * .pi
            let n = F3(cos(t), 0, sin(t))
            m.vertices.append(Vertex3D(F3(n.x * 0.5, -h, n.z * 0.5), n, white))
            m.vertices.append(Vertex3D(F3(n.x * 0.5, h, n.z * 0.5), n, white))
        }
        for s in 0..<UInt32(segments) {
            let a = s * 2
            m.indices += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        for (y, n) in [(h, F3(0, 1, 0)), (-h, F3(0, -1, 0))] {
            let center = UInt32(m.vertices.count)
            m.vertices.append(Vertex3D(F3(0, y, 0), n, white))
            for s in 0...segments {
                let t = Float(s) / Float(segments) * 2 * .pi
                m.vertices.append(Vertex3D(F3(cos(t) * 0.5, y, sin(t) * 0.5), n, white))
            }
            for s in 0..<UInt32(segments) {
                if y > 0 { m.indices += [center, center + s + 2, center + s + 1] } else { m.indices += [center, center + s + 1, center + s + 2] }
            }
        }
        m.computeBounds()
        return m
    }
}

public struct VoxelModel {
    public let sx: Int, sy: Int, sz: Int
    public private(set) var cells: [UInt8]
    public private(set) var palette: [UInt32]
    public private(set) var scale: Float

    @inline(__always)
    public func at(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        guard x >= 0, y >= 0, z >= 0, x < sx, y < sy, z < sz else { return 0 }
        return cells[x + sx * (z + sz * y)]
    }

    public static let maxSide = 64

    public init?(_ v: Value3DSource) {
        guard v.size.count == 3, v.size.allSatisfy({ $0 >= 1 && $0 <= VoxelModel.maxSide }) else { return nil }
        sx = v.size[0]; sy = v.size[1]; sz = v.size[2]
        let total = sx * sy * sz
        guard !v.palette.isEmpty, v.palette.count <= 64, v.grid.utf8.count <= total * 8 else { return nil }
        palette = v.palette.map { c in
            let r = UInt32((c >> 16) & 255), g = UInt32((c >> 8) & 255), b = UInt32(c & 255)
            return r | g << 8 | b << 16 | 0xFF00_0000
        }
        scale = v.scale.isFinite && v.scale > 0 && v.scale <= 100 ? v.scale : 1.0 / 16
        var cells = [UInt8](repeating: 0, count: total)
        var i = 0
        var run = 0
        for u in v.grid.utf8 {
            if u >= 48 && u <= 57 {
                run = min(run * 10 + Int(u - 48), total + 1)
                continue
            }
            guard u >= 65 else { return nil }
            let index = Int(u - 65)
            guard index < palette.count else { return nil }
            let n = max(run, 1)
            run = 0
            guard i + n <= total else { return nil }
            if index != 0 { for k in i..<(i + n) { cells[k] = UInt8(index) } }
            i += n
        }
        guard i == total else { return nil }
        self.cells = cells
    }

    public init(sx: Int, sy: Int, sz: Int, cells: [UInt8], palette: [UInt32], scale: Float) {
        let dimension = 1...Self.maxSide
        guard dimension.contains(sx), dimension.contains(sy), dimension.contains(sz),
              cells.count == sx * sy * sz, (1...64).contains(palette.count),
              cells.allSatisfy({ Int($0) < palette.count }) else {
            self.sx = 0; self.sy = 0; self.sz = 0
            self.cells = []
            self.palette = []
            self.scale = 1
            return
        }
        self.sx = sx; self.sy = sy; self.sz = sz
        self.cells = cells
        self.palette = palette
        self.scale = scale.isFinite && scale > 0 && scale <= 100 ? scale : 1.0 / 16
    }
}

public struct Value3DSource {
    public var size: [Int]
    public var palette: [Int]
    public var grid: String
    public var scale: Float
}

public enum VoxelMesher {
    static let aoLevels: [Float] = [0.55, 0.72, 0.87, 1.0]

    public static func mesh(_ m: VoxelModel, ambientOcclusion: Bool = true) -> MeshData {
        var out = MeshData()
        let dims = [m.sx, m.sy, m.sz]
        let origin = F3(-Float(m.sx) / 2, 0, -Float(m.sz) / 2)
        var mask = [Int32](repeating: 0, count: max(m.sx, m.sy, m.sz) * max(m.sx, m.sy, m.sz))
        func solid(_ p: SIMD3<Int>) -> Bool { m.at(p.x, p.y, p.z) != 0 }
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            let du = dims[u], dv = dims[v]
            for dir in [1, -1] {
                for slice in 0..<dims[axis] {
                    for j in 0..<dv {
                        for i in 0..<du {
                            var p = SIMD3<Int>(0, 0, 0)
                            p[axis] = slice; p[u] = i; p[v] = j
                            let c = m.at(p.x, p.y, p.z)
                            var q = p
                            q[axis] += dir
                            guard c != 0, !solid(q) else { mask[i + j * du] = 0; continue }
                            var ao: Int32 = 0xFF
                            if ambientOcclusion && q[axis] >= 0 && q[axis] < dims[axis] {
                                func sample(_ offsetU: Int, _ offsetV: Int) -> Bool {
                                    var neighbor = q
                                    neighbor[u] += offsetU
                                    neighbor[v] += offsetV
                                    return solid(neighbor)
                                }
                                func level(_ sideU: Bool, _ sideV: Bool, _ offsetU: Int, _ offsetV: Int) -> Int32 {
                                    if sideU && sideV { return 0 }
                                    return 3 - (sideU ? 1 : 0) - (sideV ? 1 : 0) - (sample(offsetU, offsetV) ? 1 : 0)
                                }
                                let lowU = sample(-1, 0), highU = sample(1, 0)
                                let lowV = sample(0, -1), highV = sample(0, 1)
                                ao = level(lowU, lowV, -1, -1)
                                    | level(highU, lowV, 1, -1) << 2
                                    | level(highU, highV, 1, 1) << 4
                                    | level(lowU, highV, -1, 1) << 6
                            }
                            mask[i + j * du] = Int32(c) | ao << 8
                        }
                    }
                    var j = 0
                    while j < dv {
                        var i = 0
                        while i < du {
                            let key = mask[i + j * du]
                            guard key != 0 else { i += 1; continue }
                            var w = 1
                            while i + w < du && mask[i + w + j * du] == key { w += 1 }
                            var h = 1
                            grow: while j + h < dv {
                                for k in 0..<w where mask[i + k + (j + h) * du] != key { break grow }
                                h += 1
                            }
                            for y in j..<(j + h) { for x in i..<(i + w) { mask[x + y * du] = 0 } }
                            let color = m.palette[Int(key & 0xFF)]
                            let ao0 = Int(key >> 8 & 3), ao1 = Int(key >> 10 & 3)
                            let ao2 = Int(key >> 12 & 3), ao3 = Int(key >> 14 & 3)
                            func col(_ level: Int) -> UInt32 {
                                let a = UInt32(aoLevels[level] * 255)
                                return (color & 0x00FF_FFFF) | a << 24
                            }
                            var base = F3(0, 0, 0)
                            base[axis] = Float(slice + (dir > 0 ? 1 : 0))
                            base[u] = Float(i)
                            base[v] = Float(j)
                            var eu = F3(0, 0, 0); eu[u] = Float(w)
                            var ev = F3(0, 0, 0); ev[v] = Float(h)
                            var n = F3(0, 0, 0); n[axis] = Float(dir)
                            let s = m.scale
                            let p0 = (origin + base) * s, p1 = (origin + base + eu) * s, p2 = (origin + base + eu + ev) * s, p3 = (origin + base + ev) * s
                            let flip = ao0 + ao2 < ao1 + ao3
                            if dir > 0 {
                                out.quad(p0, p1, p2, p3, n, (col(ao0), col(ao1), col(ao2), col(ao3)), flip: flip)
                            } else {
                                out.quad(p0, p3, p2, p1, n, (col(ao0), col(ao3), col(ao2), col(ao1)), flip: flip)
                            }
                            i += w
                        }
                        j += 1
                    }
                }
            }
        }
        out.computeBounds()
        return out
    }
}
