import AppKit
import LoomCore
import simd

public protocol LoomAudioAssetSource: AnyObject {
    var audioAssetScope: String { get }
    var audioAllowed: Bool { get }
    func audioPayloadData(named name: String) -> Data?
}

extension LoomAudioAssetSource {
    public var audioAllowed: Bool { true }
}

public struct LoomAudioListener: Equatable {
    public var position: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var up: SIMD3<Float>

    public init(position: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>) {
        self.position = position
        self.forward = forward
        self.up = up
    }
}

public protocol LoomSpatialAudioSource: AnyObject {
    var spatialIs3D: Bool { get }
    var spatialPaused: Bool { get }
    func spatialContains(_ element: Element) -> Bool
    func spatialPosition(of element: Element) -> SIMD3<Float>?
    func spatialListener() -> LoomAudioListener?
}

extension LoomView {
    public var spatialAudioSources: [LoomSpatialAudioSource] {
        plugins.compactMap { $0 as? LoomSpatialAudioSource }
    }
}
