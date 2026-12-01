import Foundation
import LoomWireBytes

typealias JObject = [String: Any]

enum J {
    static func parse(_ data: Data, maxDepth: Int) throws -> JObject {
        guard scanDepth(data, maxDepth: maxDepth) else {
            throw GLTFError.limitExceeded("JSON nesting is deeper than \(maxDepth)")
        }
        let value: Any
        do {
            value = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw GLTFError.malformed("JSON does not parse")
        }
        guard let root = value as? JObject else {
            throw GLTFError.malformed("JSON root is not an object")
        }
        return root
    }

    static func scanDepth(_ data: Data, maxDepth: Int) -> Bool {
        if #available(macOS 10.14.4, *) {
            let bytes = data.span
            return scanDepth(bytes.count, maxDepth: maxDepth) { bytes[$0] }
        }
        return scanDepth(data.count, maxDepth: maxDepth) { data[data.startIndex + $0] }
    }

    @inline(__always)
    private static func scanDepth(_ count: Int, maxDepth: Int, read: (Int) -> UInt8) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        for index in 0..<count {
            let byte = read(index)
            if byte == 0 { return false }
            if inString {
                if escaped { escaped = false } else if byte == 0x5c { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7b, 0x5b:
                depth += 1
                if depth > maxDepth { return false }
            case 0x7d, 0x5d:
                depth -= 1
                if depth < 0 { return false }
            default: break
            }
        }
        return true
    }

    @inline(__always)
    static func object(_ v: Any?) -> JObject? { v as? JObject }

    @inline(__always)
    static func array(_ v: Any?) -> [Any]? { v as? [Any] }

    static func string(_ v: Any?) -> String? { v as? String }

    static func isBool(_ n: NSNumber) -> Bool {
        CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, !isBool(n) else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    static func index(_ v: Any?) -> Int? {
        guard let d = number(v), d >= 0, d <= Double(Int32.max), d.rounded(.towardZero) == d else { return nil }
        return Int(d)
    }

    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, isBool(n) else { return nil }
        return n.boolValue
    }

    static func floats(_ v: Any?, count: Int) -> [Float]? {
        guard let list = v as? [Any], list.count == count else { return nil }
        var out = [Float](repeating: 0, count: count)
        for i in 0 ..< count {
            guard let d = number(list[i]), abs(d) <= Double(Float.greatestFiniteMagnitude) else { return nil }
            out[i] = Float(d)
        }
        return out
    }

    static func list(_ root: JObject, _ key: String, max: Int, what: String) throws -> [JObject] {
        guard let raw = root[key] else { return [] }
        guard let list = raw as? [Any] else { throw GLTFError.malformed("\(what) is not an array") }
        guard list.count <= max else { throw GLTFError.limitExceeded("more than \(max) \(what)") }
        var out: [JObject] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let o = item as? JObject else { throw GLTFError.malformed("\(what) entry is not an object") }
            out.append(o)
        }
        return out
    }

    static func optionalIndex(_ o: JObject, _ key: String, below count: Int, what: String) throws -> Int? {
        guard let raw = o[key] else { return nil }
        guard let i = index(raw), i < count else { throw GLTFError.malformed("\(what) \(key) is out of range") }
        return i
    }

    static func requiredIndex(_ o: JObject, _ key: String, below count: Int, what: String) throws -> Int {
        guard let i = try optionalIndex(o, key, below: count, what: what) else {
            throw GLTFError.malformed("\(what) has no \(key)")
        }
        return i
    }
}

enum GLTFBytes {
    @inline(__always)
    static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        LoomWireBytes.word(data, at: data.startIndex + offset, as: UInt32.self)
    }
}
