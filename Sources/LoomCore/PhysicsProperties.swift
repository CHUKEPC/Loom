import Foundation
import simd

public struct LoomPhysicsMaterial {
    public var density: Float
    public var friction: Float
    public var restitution: Float

    public init(_ name: String?) {
        switch name {
        case "rubber": (density, friction, restitution) = (1.1, 0.85, 0.78)
        case "ice": (density, friction, restitution) = (0.92, 0.025, 0.08)
        case "wood": (density, friction, restitution) = (0.65, 0.55, 0.22)
        case "metal": (density, friction, restitution) = (7.8, 0.35, 0.15)
        case "jelly": (density, friction, restitution) = (1, 0.75, 0.05)
        default: (density, friction, restitution) = (1, 0.6, 0)
        }
    }

    public static func bits(_ value: Value?, default fallback: UInt32) -> UInt32 {
        guard let n = value?.asDouble, n.isFinite else { return fallback }
        return UInt32(clamping: Int64(min(max(n, 0), Double(UInt32.max))))
    }

    public static func pairs(_ value: Value?) -> [(UInt32, UInt32)] {
        value?.asList?.prefix(16).compactMap { pair in
            guard let p = pair.asList, p.count == 2 else { return nil }
            return (bits(p[0], default: 0), bits(p[1], default: 0))
        } ?? []
    }

    public static func pairMatches(_ pairs: [(UInt32, UInt32)], _ a: UInt32, _ b: UInt32) -> Bool {
        pairs.contains { (a & $0.0 != 0 && b & $0.1 != 0) || (a & $0.1 != 0 && b & $0.0 != 0) }
    }

    public static func number(_ value: Value?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let n = value?.asDouble, n.isFinite else { return fallback }
        return min(max(Float(n), range.lowerBound), range.upperBound)
    }

    public static func vector(_ value: Value?, dimensions: Int, limit: Float = 100_000) -> SIMD3<Float>? {
        guard let a = value?.asList, a.count == dimensions else { return nil }
        return SIMD3(number(a[0], 0, -limit...limit), number(a[1], 0, -limit...limit),
                     dimensions == 3 ? number(a[2], 0, -limit...limit) : 0)
    }
}

public struct LoomPhysicsField {
    enum Kind: String { case gravity, wind, magnet, drag, buoyancy, vortex }
    let kind: Kind
    let center: SIMD3<Float>
    let halfSize: SIMD3<Float>?
    let radius: Float
    let vector: SIMD3<Float>
    let strength: Float
    let mask: UInt32

    public static func parse(_ value: Value?, dimensions: Int) -> [Self] {
        value?.asList?.prefix(16).compactMap { field in
            guard case let .record(r) = field, let name = r["case"]?.asString, let kind = Kind(rawValue: name) else { return nil }
            let center = LoomPhysicsMaterial.vector(r["center"], dimensions: dimensions) ?? .zero
            let size = LoomPhysicsMaterial.vector(r["size"], dimensions: dimensions)
            let vector = kind == .vortex && dimensions == 2 ? .zero : LoomPhysicsMaterial.vector(r["vector"], dimensions: dimensions) ?? .zero
            let radius = LoomPhysicsMaterial.number(r["radius"], 0, 0...100_000)
            let strength = LoomPhysicsMaterial.number(r["strength"], 1, -20_000...20_000)
            let mask = LoomPhysicsMaterial.bits(r["mask"], default: .max)
            return Self(kind: kind, center: center, halfSize: size.map { simd_abs($0) * 0.5 }, radius: radius, vector: vector, strength: strength, mask: mask)
        } ?? []
    }

    public func acceleration(at point: SIMD3<Float>, velocity: SIMD3<Float>, gravity: SIMD3<Float>, category: UInt32) -> SIMD3<Float> {
        guard mask & category != 0 else { return .zero }
        let delta = center - point
        if let halfSize, any(simd_abs(delta) .> halfSize) { return .zero }
        let distanceSquared = simd_length_squared(delta)
        if radius > 0 && distanceSquared > radius * radius { return .zero }
        switch kind {
        case .gravity: return vector - gravity
        case .wind: return vector * strength
        case .magnet:
            guard distanceSquared > 0.000001 else { return .zero }
            let distance = distanceSquared.squareRoot()
            let falloff: Float = radius > 0 ? 1 - distance / radius : 1
            return delta * (strength * falloff / distance)
        case .drag: return velocity * -min(max(strength, 0), 60)
        case .buoyancy: return -gravity * strength - velocity * 2
        case .vortex:
            guard distanceSquared > 0.000001 else { return .zero }
            let distance = distanceSquared.squareRoot()
            let falloff: Float = radius > 0 ? 1 - distance / radius : 1
            let length = simd_length(vector)
            let axis = length > 0.000001 ? vector / length : SIMD3<Float>(0, 0, 1)
            let swirl = simd_cross(axis, -delta)
            let swirlLength = simd_length(swirl)
            guard swirlLength > 0.000001 else { return .zero }
            return swirl * (strength * falloff / swirlLength)
        }
    }
}
