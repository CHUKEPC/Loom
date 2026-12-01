import Foundation
import simd
import LoomModelPayload

public enum GLTFError: Error, Equatable {
    case notGLTF
    case malformed(String)
    case limitExceeded(String)
    case unsupported(String)
}

public struct GLTFImportOptions {
    public var limits: ModelPreviewLimits
    public var maxJSONBytes: Int
    public var maxJSONDepth: Int
    public var maxNodes: Int
    public var maxAccessors: Int
    public var maxBufferViews: Int
    public var maxBuffers: Int
    public var maxImages: Int
    public var maxAnimations: Int
    public var maxChannels: Int
    public var maxNodeDepth: Int
    public var maxMorphTargets: Int
    public var maxBufferBytes: Int
    public var maxImageBytes: Int
    public var maxSourceImagePixels: Int
    public var maxReadComponents: Int
    public var resolveURI: ((String) -> Data?)?

    public init(limits: ModelPreviewLimits, resolveURI: ((String) -> Data?)? = nil) {
        self.limits = limits
        let file = Int(clamping: limits.maxFileSize)
        maxJSONBytes = min(16 << 20, max(4096, file))
        maxJSONDepth = 48
        maxNodes = min(65_536, max(1024, limits.maxMeshes * 8))
        maxAccessors = min(65_536, max(1024, limits.maxMeshes * 16))
        maxBufferViews = maxAccessors
        maxBuffers = 64
        maxImages = max(8, limits.maxTextures * 4)
        maxAnimations = max(1, limits.maxAnimationClips)
        maxChannels = min(65_536, max(256, limits.maxJoints * limits.maxAnimationClips * 3))
        maxNodeDepth = 256
        maxMorphTargets = 64
        maxBufferBytes = max(4096, file * 2)
        maxImageBytes = max(4096, file)
        maxSourceImagePixels = 64 << 20
        maxReadComponents = max(1 << 16, limits.maxPayloadBytes)
        self.resolveURI = resolveURI
    }

    public static let standard = GLTFImportOptions(limits: .standard)
    public static let plugin = GLTFImportOptions(limits: .plugin)
    public static let untrusted = GLTFImportOptions(limits: .untrusted)
}

public enum GLTFImporter {
    public static let fileExtensions: Set<String> = ["gltf", "glb"]
    public static let glbMagic: UInt32 = 0x4654_6C67

    public static func isGLB(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        return GLTFBytes.u32(data, 0) == glbMagic
    }

    public static func looksLikeJSON(_ data: Data) -> Bool {
        var i = data.startIndex
        if data.count >= 3, data[i] == 0xEF, data[i + 1] == 0xBB, data[i + 2] == 0xBF { i += 3 }
        while i < data.endIndex {
            let b = data[i]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { i += 1; continue }
            return b == 0x7B
        }
        return false
    }

    public static func payload(from data: Data, options: GLTFImportOptions = .standard) throws -> ModelPreviewPayload {
        guard Int64(data.count) <= options.limits.maxFileSize else {
            throw GLTFError.limitExceeded("file is larger than \(options.limits.maxFileSize) bytes")
        }
        let container = try GLTFContainer(data, options: options)
        var document = try GLTFDocument(container, options: options)
        let payload = try document.build()
        do {
            try payload.validate(limits: options.limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw GLTFError.limitExceeded("model exceeds the payload limits")
        } catch ModelPreviewPayloadError.empty {
            throw GLTFError.malformed("model has no triangle meshes")
        } catch {
            throw GLTFError.malformed("model does not form a valid payload")
        }
        return payload
    }

    public static func encodedPayload(from data: Data, options: GLTFImportOptions = .standard) throws -> Data {
        try payload(from: data, options: options).encoded()
    }
}
