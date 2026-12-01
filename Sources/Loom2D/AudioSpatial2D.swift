import LoomCore
import LoomUI
import simd

extension LoomPhysicsPlugin: LoomSpatialAudioSource {
    public var spatialIs3D: Bool { false }

    public var spatialPaused: Bool {
        if let c = container, case let .record(r) = c.style.physics, let p = r["paused"] { return p.isTruthy }
        return config.paused
    }

    public func spatialContains(_ element: Element) -> Bool {
        index[ObjectIdentifier(element)] != nil
    }

    public func spatialPosition(of element: Element) -> SIMD3<Float>? {
        guard let i = index[ObjectIdentifier(element)], let view, let container else { return nil }
        let origin = view.absoluteFrame(container).origin
        let p = world.position(bodies[i].id) * config.scale
        return SIMD3(Float(origin.x) + p.x, Float(origin.y) + p.y, 0)
    }

    public func spatialListener() -> LoomAudioListener? { nil }
}
