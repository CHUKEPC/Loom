import Foundation
import simd
import LoomModelPayload
import LoomGLTF
import Loom3D

extension LoomFuzz {
    static let gltfCorpus: [Data] = {
        var tri = GLTFWriter()
        let pos = tri.floats([0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0], type: "VEC3", minMax: true)
        let uv = tri.floats([0, 0, 1, 0, 0, 1, 1, 1], type: "VEC2")
        let idx = tri.uint16([0, 1, 2, 2, 1, 3], type: "SCALAR")
        tri.materials = [["pbrMetallicRoughness": ["baseColorFactor": [0.5, 0.2, 0.1, 1.0], "metallicFactor": 0.3]]]
        tri.meshes = [["primitives": [["attributes": ["POSITION": pos, "TEXCOORD_0": uv], "indices": idx, "material": 0]]]]
        tri.nodes = [["children": [1], "rotation": [0, 0.7071, 0, 0.7071]], ["mesh": 0, "scale": [2, 2, 2]]]
        tri.sceneNodes = [0]
        return [DemoGLTF3D.glb(), tri.glb(), tri.gltf()]
    }()

    static let gltfExtremes: [Any] = [-1, 0, 1, 2, 3, 255, 65535, 65536, 2_147_483_647, 4_294_967_295, 1e300, -1e300, 0.5, "", "SCALAR", "MAT4", "STEP", "CUBICSPLINE", [Any](), [String: Any](), NSNull(), true, [0, 0, 0], [1e30, 1e30, 1e30, 1e30]]

    static func splitGLB(_ data: Data) -> (JSON: Data, bin: Data)? {
        guard data.count >= 20 else { return nil }
        func u32(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 | Int(data[o + 2]) << 16 | Int(data[o + 3]) << 24 }
        let jsonLength = u32(12)
        guard 20 + jsonLength <= data.count else { return nil }
        let json = data.subdata(in: 20 ..< 20 + jsonLength)
        let binStart = 20 + jsonLength + 8
        let bin = binStart <= data.count ? data.subdata(in: binStart ..< data.count) : Data()
        return (json, bin)
    }

    static func joinGLB(json: Data, bin: Data) -> Data {
        var j = json
        while j.count % 4 != 0 { j.append(0x20) }
        var out = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { out.append(contentsOf: $0) } }
        u32(0x4654_6C67); u32(2); u32(12 + 8 + j.count + (bin.isEmpty ? 0 : 8 + bin.count))
        u32(j.count); u32(0x4E4F_534A); out.append(j)
        if !bin.isEmpty { u32(bin.count); u32(0x004E_4942); out.append(bin) }
        return out
    }

    static func mutateJSON(_ value: Any, _ rng: inout LoomFuzzRng, depth: Int) -> Any {
        if depth > 0, rng.chance(20) { return rng.pick(gltfExtremes) }
        if var dict = value as? [String: Any], !dict.isEmpty {
            let keys = dict.keys.sorted()
            let k = rng.pick(keys)
            switch rng.below(10) {
            case 0: dict[k] = nil
            case 1: dict[k] = rng.pick(gltfExtremes)
            default: dict[k] = mutateJSON(dict[k]!, &rng, depth: depth + 1)
            }
            return dict
        }
        if var list = value as? [Any], !list.isEmpty {
            let i = rng.below(list.count)
            switch rng.below(8) {
            case 0: list.remove(at: i)
            case 1: list.append(list[i])
            case 2: list[i] = rng.pick(gltfExtremes)
            default: list[i] = mutateJSON(list[i], &rng, depth: depth + 1)
            }
            return list
        }
        return rng.pick(gltfExtremes)
    }

    static func mutateGLTF(_ rng: inout LoomFuzzRng) -> Data {
        let seed = rng.pick(gltfCorpus)
        if rng.chance(3) { return seed }
        if rng.chance(55), let parts = splitGLB(seed),
           let root = try? JSONSerialization.jsonObject(with: parts.JSON) {
            var mutated: Any = root
            for _ in 0 ..< 1 + rng.below(4) { mutated = mutateJSON(mutated, &rng, depth: 0) }
            if JSONSerialization.isValidJSONObject(mutated), let json = try? JSONSerialization.data(withJSONObject: mutated) {
                var bin = parts.bin
                if rng.chance(20), !bin.isEmpty { bin.removeSubrange(rng.below(bin.count) ..< bin.count) }
                return joinGLB(json: json, bin: bin)
            }
        }
        var bytes = [UInt8](seed)
        for _ in 0 ..< 1 + rng.below(6) {
            guard !bytes.isEmpty else { break }
            switch rng.below(6) {
            case 0: bytes[rng.below(bytes.count)] ^= UInt8(1 << rng.below(8))
            case 1: bytes[rng.below(bytes.count)] = UInt8(rng.below(256))
            case 2:
                if bytes.count >= 4 {
                    let at = rng.below(bytes.count / 4) * 4
                    var v = rng.pick(extremeU32).littleEndian
                    withUnsafeBytes(of: &v) { raw in for k in 0 ..< 4 { bytes[at + k] = raw[k] } }
                }
            case 3: bytes.removeSubrange(rng.below(bytes.count) ..< bytes.count)
            case 4:
                let at = rng.below(bytes.count)
                let n = min(bytes.count - at, 1 + rng.below(24))
                bytes.insert(contentsOf: Array(bytes[at ..< at + n]), at: rng.below(bytes.count))
            default:
                let a = rng.below(bytes.count)
                bytes.removeSubrange(a ..< min(bytes.count, a + 1 + rng.below(16)))
            }
        }
        return Data(bytes)
    }

    static func executeGLTF(_ data: Data, _ rng: inout LoomFuzzRng) {
        _ = try? GLTFImporter.payload(from: data, options: .untrusted)
        guard let payload = try? GLTFImporter.payload(from: data, options: .plugin) else { return }
        let encoded = payload.encoded()
        guard let decoded = try? ModelPreviewPayload.decode(encoded, limits: .plugin),
              let asset = try? Model3DAsset(id: "fuzz", payload: decoded, limits: .plugin) else {
            fatalError("glTF import produced a payload that does not decode")
        }
        let player = AnimationPlayer3D(asset: asset)
        for clip in asset.clips.prefix(2) {
            player.play(clip: clip.name, loop: rng.chance(50), blend: rng.chance(50) ? 0.1 : 0)
            if let other = asset.clips.last {
                player.setLayers([AnimationLayer3D(clip: other.name, weight: Float(rng.below(11)) / 10, joint: rng.chance(50) ? asset.skeleton?.joints.first?.name : nil)])
            }
            player.advance(dt: Float(rng.below(200)) * 0.01)
            player.evaluatePose()
        }
    }
}
