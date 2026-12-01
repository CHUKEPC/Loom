import Foundation

public struct GLTFWriter {
    public var nodes: [[String: Any]] = []
    public var meshes: [[String: Any]] = []
    public var materials: [[String: Any]] = []
    public var textures: [[String: Any]] = []
    public var images: [[String: Any]] = []
    public var skins: [[String: Any]] = []
    public var animations: [[String: Any]] = []
    public var accessors: [[String: Any]] = []
    public var bufferViews: [[String: Any]] = []
    public var sceneNodes: [Int] = []
    public var extensionsUsed: [String] = []
    public var bin = Data()

    public init() {}

    public mutating func view(_ bytes: Data, target: Int? = nil) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        var v: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "byteLength": bytes.count]
        if let target { v["target"] = target }
        bin.append(bytes)
        bufferViews.append(v)
        return bufferViews.count - 1
    }

    public mutating func floats(_ values: [Float], type: String, minMax: Bool = false) -> Int {
        let comps = GLTFWriter.components(type)
        var data = Data(capacity: values.count * 4)
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let vi = view(data, target: minMax ? 34962 : nil)
        var a: [String: Any] = ["bufferView": vi, "componentType": 5126, "count": values.count / comps, "type": type]
        if minMax, !values.isEmpty {
            var lo = [Float](repeating: .greatestFiniteMagnitude, count: comps)
            var hi = [Float](repeating: -.greatestFiniteMagnitude, count: comps)
            for (i, v) in values.enumerated() {
                lo[i % comps] = min(lo[i % comps], v)
                hi[i % comps] = max(hi[i % comps], v)
            }
            a["min"] = lo.map { Double($0) }
            a["max"] = hi.map { Double($0) }
        }
        accessors.append(a)
        return accessors.count - 1
    }

    public mutating func uint16(_ values: [UInt16], type: String, target: Int? = nil) -> Int {
        var data = Data(capacity: values.count * 2)
        for v in values { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let vi = view(data, target: target)
        accessors.append(["bufferView": vi, "componentType": 5123, "count": values.count / GLTFWriter.components(type), "type": type])
        return accessors.count - 1
    }

    public mutating func uint32(_ values: [UInt32], type: String, target: Int? = nil) -> Int {
        var data = Data(capacity: values.count * 4)
        for v in values { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let vi = view(data, target: target)
        accessors.append(["bufferView": vi, "componentType": 5125, "count": values.count / GLTFWriter.components(type), "type": type])
        return accessors.count - 1
    }

    public mutating func uint8(_ values: [UInt8], type: String, normalized: Bool = false, target: Int? = nil) -> Int {
        let vi = view(Data(values), target: target)
        var a: [String: Any] = ["bufferView": vi, "componentType": 5121, "count": values.count / GLTFWriter.components(type), "type": type]
        if normalized { a["normalized"] = true }
        accessors.append(a)
        return accessors.count - 1
    }

    public mutating func image(png: Data) -> Int {
        let vi = view(png)
        images.append(["bufferView": vi, "mimeType": "image/png"])
        textures.append(["source": images.count - 1])
        return textures.count - 1
    }

    public static func components(_ type: String) -> Int {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4", "MAT2": return 4
        case "MAT3": return 9
        case "MAT4": return 16
        default: return 1
        }
    }

    public func document(bufferURI: String?) -> [String: Any] {
        var root: [String: Any] = [
            "asset": ["version": "2.0", "generator": "Loom GLTFWriter"],
            "scene": 0,
            "scenes": [["nodes": sceneNodes]],
            "nodes": nodes,
        ]
        if !meshes.isEmpty { root["meshes"] = meshes }
        if !materials.isEmpty { root["materials"] = materials }
        if !textures.isEmpty { root["textures"] = textures }
        if !images.isEmpty { root["images"] = images }
        if !skins.isEmpty { root["skins"] = skins }
        if !animations.isEmpty { root["animations"] = animations }
        if !accessors.isEmpty { root["accessors"] = accessors }
        if !bufferViews.isEmpty { root["bufferViews"] = bufferViews }
        if !extensionsUsed.isEmpty { root["extensionsUsed"] = extensionsUsed }
        if !bin.isEmpty {
            var buffer: [String: Any] = ["byteLength": bin.count]
            if let bufferURI { buffer["uri"] = bufferURI }
            root["buffers"] = [buffer]
        }
        return root
    }

    public func gltf() -> Data {
        let uri = "data:application/octet-stream;base64," + bin.base64EncodedString()
        return (try? JSONSerialization.data(withJSONObject: document(bufferURI: bin.isEmpty ? nil : uri), options: [.sortedKeys])) ?? Data()
    }

    public func glb() -> Data {
        var json = (try? JSONSerialization.data(withJSONObject: document(bufferURI: nil), options: [.sortedKeys])) ?? Data()
        while json.count % 4 != 0 { json.append(0x20) }
        var body = bin
        while body.count % 4 != 0 { body.append(0) }
        var out = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        let total = 12 + 8 + json.count + (body.isEmpty ? 0 : 8 + body.count)
        u32(0x4654_6C67)
        u32(2)
        u32(UInt32(total))
        u32(UInt32(json.count))
        u32(0x4E4F_534A)
        out.append(json)
        if !body.isEmpty {
            u32(UInt32(body.count))
            u32(0x004E_4942)
            out.append(body)
        }
        return out
    }
}
