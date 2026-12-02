import simd

public struct ParticleSurface {
    public let lower: SIMD3<Float>
    public let upper: SIMD3<Float>
    public let category: UInt32
    public let mask: UInt32

    private struct Edge {
        let origin: SIMD3<Float>
        let offset: SIMD3<Float>
        let normal: SIMD3<Float>
        let endY: Float
        let squaredLength: Float

        init(from origin: SIMD3<Float>, to end: SIMD3<Float>) {
            self.origin = origin
            self.endY = end.y
            let offset = end - origin
            self.offset = offset
            let squaredLength = simd_length_squared(offset)
            self.squaredLength = squaredLength
            self.normal = squaredLength > 1e-12 ? SIMD3(offset.y, -offset.x, 0) / squaredLength.squareRoot() : .zero
        }
    }

    private let edges: [Edge]
    private let faces: [SIMD3<Float>]
    private let anchors: [SIMD3<Float>]

    public init?(_ body: ParticleBody) {
        guard body.kind == .soft else { return nil }
        let points = body.positions
        edges = body.triangles.isEmpty ? points.indices.map { index in
            Edge(from: points[index], to: points[index + 1 == points.count ? 0 : index + 1])
        } : []
        (lower, upper) = body.bounds
        category = body.category
        mask = body.mask
        faces = body.triangles.map { face in
            let a = points[face.x], b = points[face.y], c = points[face.z]
            let cross = simd_cross(b - a, c - a)
            let normal = simd_length_squared(cross) > 1e-12 ? simd_normalize(cross) : .zero
            return normal
        }
        anchors = body.triangles.map { points[$0.x] }
    }

    public func overlaps(lower: SIMD3<Float>, upper: SIMD3<Float>, radius: Float) -> Bool {
        !any(self.lower - radius .> upper) && !any(self.upper + radius .< lower)
    }

    public func project(_ point: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        guard overlaps(lower: point, upper: point, radius: radius) else { return point }
        if !faces.isEmpty {
            var separation = -Float.infinity
            var nearest = SIMD3<Float>.zero
            for i in faces.indices where faces[i] != .zero {
                let distance = simd_dot(point - anchors[i], faces[i])
                if distance > radius { return point }
                if distance > separation { (separation, nearest) = (distance, faces[i]) }
            }
            guard separation.isFinite else { return point }
            return point + nearest * min(radius - separation, radius * 3)
        }
        var inside = false
        var distanceSquared = Float.infinity
        var normal = SIMD3<Float>.zero
        var closest = point
        for edge in edges {
            let a = edge.origin, offset = edge.offset
            if (a.y > point.y) != (edge.endY > point.y),
               point.x < a.x + offset.x * (point.y - a.y) / offset.y { inside.toggle() }
            guard edge.squaredLength > 1e-12 else { continue }
            let t = min(max(simd_dot(point - a, offset) / edge.squaredLength, 0), 1)
            let candidate = a + t * offset
            let squared = simd_distance_squared(point, candidate)
            if squared < distanceSquared {
                distanceSquared = squared
                normal = edge.normal
                closest = candidate
            }
        }
        guard inside || distanceSquared < radius * radius else { return point }
        var delta = closest + normal * radius - point
        let length = simd_length(delta)
        if length > radius * 3 { delta *= radius * 3 / length }
        return point + delta
    }
}
