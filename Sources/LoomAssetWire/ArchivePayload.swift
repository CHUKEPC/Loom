import Foundation
import LoomWireBytes

public enum LoomAssetArchivePayload {
    private static let magic: UInt32 = 0x3141_4d4c
    public static let maximumInputBytes = 8 << 20
    public static let maximumFiles = 128
    public static let maximumNameBytes = 200
    public static let maximumSourceBytes = 64 << 10
    public static let maximumSignatureBytes = 32 << 10
    public static let maximumReplyBytes = maximumInputBytes + maximumFiles * (2 + 4 + maximumNameBytes) + 8

    public enum Failure: Error {
        case malformed
    }

    public static func validPath(_ path: String) -> Bool {
        guard (1...maximumNameBytes).contains(path.utf8.count) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && !part.hasPrefix(".") && part.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }
        }
    }

    public static func byteLimit(for name: String) -> Int {
        if name == "signature.json" { return maximumSignatureBytes }
        if name.hasPrefix("assets/") { return maximumInputBytes }
        return maximumSourceBytes
    }

    public static func encode(_ files: [String: Data]) throws -> Data {
        let total = try checkedSize(files)
        var payload = Data(capacity: total)
        LoomWireBytes.append(magic, to: &payload)
        LoomWireBytes.append(UInt32(files.count), to: &payload)
        for (name, file) in files.sorted(by: { $0.key < $1.key }) {
            LoomWireBytes.append(UInt16(name.utf8.count), to: &payload)
            LoomWireBytes.append(UInt32(file.count), to: &payload)
            payload.append(contentsOf: name.utf8)
            payload.append(file)
        }
        return payload
    }

    @discardableResult
    public static func checkedSize(_ files: [String: Data]) throws -> Int {
        guard (1...maximumFiles).contains(files.count) else { throw Failure.malformed }
        var total = 8
        var remaining = maximumInputBytes
        var names = Set<String>()
        for (name, file) in files {
            guard validPath(name), names.insert(name.lowercased()).inserted,
                  file.count <= min(remaining, byteLimit(for: name)) else { throw Failure.malformed }
            remaining -= file.count
            total += 6 + name.utf8.count + file.count
        }

        return total
    }

    public static func recognizes(_ payload: Data) -> Bool {
        payload.count >= 4 && LoomWireBytes.word(payload, at: payload.startIndex, as: UInt32.self) == magic
    }

    public static func decode(_ payload: Data) throws -> [String: Data] {
        guard (8...maximumReplyBytes).contains(payload.count) else { throw Failure.malformed }
        let start = payload.startIndex
        guard recognizes(payload) else { throw Failure.malformed }
        let count = Int(LoomWireBytes.word(payload, at: start + 4, as: UInt32.self))
        guard (1...maximumFiles).contains(count), count <= (payload.count - 8) / 7 else { throw Failure.malformed }
        var cursor = start + 8
        var previous = ""
        var remaining = maximumInputBytes
        var files: [String: Data] = [:]
        var names = Set<String>()
        files.reserveCapacity(count)
        for _ in 0..<count {
            guard payload.endIndex - cursor >= 6 else { throw Failure.malformed }
            let nameLength = Int(LoomWireBytes.word(payload, at: cursor, as: UInt16.self))
            let length = Int(LoomWireBytes.word(payload, at: cursor + 2, as: UInt32.self))
            cursor += 6
            guard (1...maximumNameBytes).contains(nameLength), nameLength <= payload.endIndex - cursor,
                  length <= payload.endIndex - cursor - nameLength, length <= remaining else { throw Failure.malformed }
            let nameEnd = cursor + nameLength
            guard let name = String(data: payload[cursor..<nameEnd], encoding: .utf8), validPath(name), previous < name,
                  names.insert(name.lowercased()).inserted, length <= byteLimit(for: name) else { throw Failure.malformed }
            previous = name
            cursor = nameEnd + length
            files[name] = Data(payload[nameEnd..<cursor])
            remaining -= length
        }
        guard cursor == payload.endIndex else { throw Failure.malformed }
        return files
    }
}
