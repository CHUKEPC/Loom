import simd

public struct ParticleSurface {
    public let lower: SIMD3<Float>
    public let upper: SIMD3<Float>
    public let category: UInt32
    public let mask: UInt32

    private let positions: [SIMD3<Float>]
    private let faces: [SIMD3<Float>]
    private let anchors: [SIMD3<Float>]

    public init?(_ body: ParticleBody) {
        guard body.kind == .soft else { return nil }
        let points = body.positions
        positions = points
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
        for i in positions.indices {
            let a = positions[i], b = positions[(i + 1) % positions.count], edge = b - a
            if (a.y > point.y) != (b.y > point.y),
               point.x < a.x + edge.x * (point.y - a.y) / edge.y { inside.toggle() }
            let denominator = simd_length_squared(edge)
            guard denominator > 1e-12 else { continue }
            let t = min(max(simd_dot(point - a, edge) / denominator, 0), 1)
            let candidate = a + t * edge
            let squared = simd_distance_squared(point, candidate)
            if squared < distanceSquared {
                distanceSquared = squared
                normal = SIMD3(edge.y, -edge.x, 0) / denominator.squareRoot()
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
