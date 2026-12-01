import Foundation
import LoomGame
import LoomWireBytes

enum LoomGIDPayload {
    static func decode(_ source: String, count: Int) -> [UInt32]? {
        guard (0...LoomTilemap.maxCells).contains(count) else { return nil }
        if count == 0 { return source.isEmpty ? [] : nil }
        let maximum = (count * 10 + 2) / 3 * 4 + 4
        guard source.utf8.count <= maximum, let data = LoomBase64.decode(source), !data.isEmpty else { return nil }
        if #available(macOS 10.14.4, *) {
            return decodeBorrowedBytes(data, count: count)
        }
        return decode(data, count: count)
    }

    @available(macOS 10.14.4, *)
    @inline(never)
    private static func decodeBorrowedBytes(_ owner: Data, count: Int) -> [UInt32]? {
        let bytes = owner.span
        return decode(bytes, count: count)
    }

    @available(macOS 10.14.4, *)
    private static func decode(_ bytes: Span<UInt8>, count: Int) -> [UInt32]? {
        var result = [UInt32]()
        result.reserveCapacity(count)
        var cursor = 0
        while cursor < bytes.count {
            guard let run = varint(bytes, cursor: &cursor), run > 0, run <= count - result.count,
                  let gid = varint(bytes, cursor: &cursor) else { return nil }
            result.append(contentsOf: repeatElement(gid, count: Int(run)))
        }
        return result.count == count ? result : nil
    }

    @available(macOS 10.14.4, *)
    private static func varint(_ bytes: Span<UInt8>, cursor: inout Int) -> UInt32? {
        var value: UInt32 = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            guard cursor < bytes.count else { return nil }
            let byte = bytes[cursor]
            cursor += 1
            guard shift < 28 || byte <= 15 else { return nil }
            value |= UInt32(byte & 127) << shift
            if byte < 128 { return value }
        }
        return nil
    }

    private static func decode(_ bytes: Data, count: Int) -> [UInt32]? {
        var result = [UInt32]()
        result.reserveCapacity(count)
        var cursor = bytes.startIndex
        func varint() -> UInt32? {
            var value: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard cursor < bytes.endIndex else { return nil }
                let byte = bytes[cursor]
                cursor += 1
                guard shift < 28 || byte <= 15 else { return nil }
                value |= UInt32(byte & 127) << shift
                if byte < 128 { return value }
            }
            return nil
        }
        while cursor < bytes.endIndex {
            guard let run = varint(), run > 0, run <= count - result.count, let gid = varint() else { return nil }
            result.append(contentsOf: repeatElement(gid, count: Int(run)))
        }
        return result.count == count ? result : nil
    }
}
