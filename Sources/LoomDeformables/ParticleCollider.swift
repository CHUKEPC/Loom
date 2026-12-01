import simd

public struct ParticleCollider {
    public var center: SIMD3<Float>
    public var half: SIMD3<Float>
    public var rotation: simd_quatf
    public var rounded: Float
    public var category: UInt32
    public var mask: UInt32
    public var oneWay: Bool
    public var is3D: Bool

    public init(center: SIMD3<Float>, half: SIMD3<Float>, rotation: simd_quatf,
                rounded: Float = 0, category: UInt32 = 1, mask: UInt32 = .max,
                oneWay: Bool = false, is3D: Bool = false) {
        self.center = center
        self.half = half
        self.rotation = rotation
        self.rounded = rounded
        self.category = category
        self.mask = mask
        self.oneWay = oneWay
        self.is3D = is3D
    }

    public func project(_ point: SIMD3<Float>, previous: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        let bound = simd_length_squared(half + (rounded + radius))
        guard simd_distance_squared(point, center) < bound else { return point }
        let inverse = rotation.conjugate
        let local = inverse.act(point - center)
        let shell = radius + rounded
        if oneWay {
            let surface = -half.y - shell
            let old = inverse.act(previous - center)
            guard old.y <= surface + 0.015, local.y > surface, abs(local.x) < half.x + shell else { return point }
            return center + rotation.act(SIMD3(local.x, surface, local.z))
        }
        let closest = simd_clamp(local, -half, half)
        let delta = local - closest
        let squared = simd_length_squared(delta)
        guard squared < shell * shell else { return point }
        if squared > 0.00000001 {
            return center + rotation.act(closest + delta * (shell / squared.squareRoot()))
        }
        let room = half - simd_abs(local)
        let axis = room.x < room.y ? (is3D && room.z < room.x ? 2 : 0) : (is3D && room.z < room.y ? 2 : 1)
        var result = local
        result[axis] = (half[axis] + shell) * (local[axis] < 0 ? -1 : 1)
        return center + rotation.act(result)
    }
}

public struct ParticleSensor {
    public let key: Int32
    public let name: String
    public let shape: ParticleCollider

    public init(key: Int32, name: String, shape: ParticleCollider) {
        self.key = key
        self.name = name
        self.shape = shape
    }
}

public struct ParticleSensorTracker {
    private var touched: [Int32: String] = [:]

    public init() {}

    public mutating func track(_ body: ParticleBody, sensors: [ParticleSensor], report: (String, Bool) -> Void) {
        guard !sensors.isEmpty || !touched.isEmpty else { return }
        var next: [Int32: String] = [:]
        for sensor in sensors where next[sensor.key] == nil {
            guard body.category & sensor.shape.mask != 0 && body.mask & sensor.shape.category != 0 else { continue }
            let overlap = body.positions.contains { sensor.shape.project($0, previous: $0, radius: body.radius) != $0 }
            if overlap {
                next[sensor.key] = sensor.name
                if touched[sensor.key] != sensor.name { report(sensor.name, true) }
            }
        }
        for (key, name) in touched.sorted(by: { $0.key < $1.key }) where next[key] != name { report(name, false) }
        touched = next
    }
}
