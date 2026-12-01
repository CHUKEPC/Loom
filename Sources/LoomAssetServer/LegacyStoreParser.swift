import Foundation
import LoomAssetWire
import LoomWireBytes

public enum LoomAssetLegacyStoreParser {
    private enum Tag: UInt8 {
        case null
        case no
        case yes
        case int
        case double
        case string
        case list
        case record
    }

    private static let blobMagic = Data("LST1".utf8)

    public static func parse(_ bytes: Data, blob: Bool, limits: LoomAssetValuePayload.Limits) throws -> LoomAssetValue {
        typealias Failure = LoomAssetValuePayload.Failure
        guard bytes.count <= limits.inputBytes else { throw Failure.malformed }
        var reader = Reader(data: bytes, remaining: limits.nodes)
        let result: LoomAssetValue?
        if blob {
            guard bytes.starts(with: blobMagic) else { throw Failure.malformed }
            reader.offset += blobMagic.count
            reader.remaining -= 1
            result = reader.record(depth: limits.depth - 1, maxKeys: 5000, maxKeyBytes: 256)
        } else {
            result = reader.value(depth: limits.depth)
        }
        guard reader.offset == bytes.endIndex, let result else { throw Failure.malformed }
        return result
    }

    private struct Reader {
        let data: Data
        var offset: Int
        var remaining: Int

        init(data: Data, remaining: Int) {
            self.data = data
            offset = data.startIndex
            self.remaining = remaining
        }

        mutating func byte() -> UInt8? {
            guard offset < data.endIndex else { return nil }
            defer { offset += 1 }
            return data[offset]
        }

        mutating func varint() -> UInt64? {
            var result: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard let byte = byte(), shift < 63 || byte <= 1 else { return nil }
                result |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return result }
            }
            return nil
        }

        mutating func string(maxBytes: Int = 1 << 20) -> String? {
            guard let count = varint(), count <= UInt64(maxBytes), count <= UInt64(data.endIndex - offset) else { return nil }
            let end = offset + Int(count)
            defer { offset = end }
            return String(data: data[offset..<end], encoding: .utf8)
        }

        mutating func count(max: Int, minBytes: Int) -> Int? {
            guard let count = varint(), count <= UInt64(max), count <= UInt64((data.endIndex - offset) / minBytes),
                  count <= UInt64(remaining) else { return nil }
            return Int(count)
        }

        mutating func record(depth: Int, maxKeys: Int, maxKeyBytes: Int) -> LoomAssetValue? {
            guard let count = count(max: maxKeys, minBytes: 2) else { return nil }
            var record: [String: LoomAssetValue] = [:]
            record.reserveCapacity(count)
            var previous: String?
            for _ in 0..<count {
                guard let key = string(maxBytes: maxKeyBytes),
                      previous.map({ $0 < key }) ?? true,
                      let value = value(depth: depth) else { return nil }
                previous = key
                record[key] = value
            }
            return .record(record)
        }

        mutating func value(depth: Int) -> LoomAssetValue? {
            guard depth >= 0, remaining > 0, let raw = byte(), let tag = Tag(rawValue: raw) else { return nil }
            remaining -= 1
            switch tag {
            case .null: return LoomAssetValue.null
            case .no: return .bool(false)
            case .yes: return .bool(true)
            case .int:
                guard let value = varint(),
                      let integer = Int(exactly: Int64(bitPattern: (value >> 1) ^ (0 &- (value & 1)))) else { return nil }
                return .int(integer)
            case .double:
                guard data.endIndex - offset >= 8 else { return nil }
                let bits = LoomWireBytes.word(data, at: offset, as: UInt64.self)
                offset += 8
                let number = Double(bitPattern: bits)
                return number.isFinite ? .double(number) : nil
            case .string: return string().map(LoomAssetValue.string)
            case .list:
                guard let count = count(max: remaining, minBytes: 1) else { return nil }
                var values: [LoomAssetValue] = []
                values.reserveCapacity(count)
                for _ in 0..<count {
                    guard let child = value(depth: depth - 1) else { return nil }
                    values.append(child)
                }
                return .list(values)
            case .record:
                return record(depth: depth - 1, maxKeys: remaining, maxKeyBytes: 1 << 20)
            }
        }
    }
}
