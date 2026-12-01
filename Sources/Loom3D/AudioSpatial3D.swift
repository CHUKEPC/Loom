import LoomCore
import LoomUI
import simd

extension LoomScenePlugin: LoomSpatialAudioSource {
    public var spatialIs3D: Bool { true }

    public var spatialPaused: Bool {
        if let c = container, case let .record(r) = c.style.scene3d, let p = r["paused"] { return p.isTruthy }
        return config.paused
    }

    public func spatialContains(_ element: Element) -> Bool {
        scene.existing(element) != nil
    }

    public func spatialPosition(of element: Element) -> SIMD3<Float>? {
        scene.existing(element)?.worldPosition
    }

    public func spatialListener() -> LoomAudioListener? {
        let d = lookTarget - eye
        let len = simd_length(d)
        let forward = len > 1e-5 ? d / len : SIMD3<Float>(0, 0, -1)
        var up = SIMD3<Float>(0, 1, 0)
        if abs(simd_dot(forward, up)) > 0.999 { up = SIMD3<Float>(0, 0, -1) }
        return LoomAudioListener(position: eye, forward: forward, up: up)
    }
}
