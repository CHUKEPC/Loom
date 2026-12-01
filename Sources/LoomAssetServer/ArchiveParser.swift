import Foundation
import LoomAssetWire
import LoomWireBytes
import zlib

public enum LoomAssetArchiveParser {
    public static func files(_ input: Data) throws -> [String: Data] {
        let failure = LoomAssetArchivePayload.Failure.malformed
        guard (22...LoomAssetArchivePayload.maximumInputBytes).contains(input.count) else { throw failure }
        let data = input.startIndex == 0 ? input : Data(input)
        let end = data.count - 22
        guard data.word(end) == 0x06054b50,
              data.short(end + 4) == 0, data.short(end + 6) == 0, data.short(end + 20) == 0 else { throw failure }
        let count = data.short(end + 10)
        let start = data.word(end + 16)
        guard (1...LoomAssetArchivePayload.maximumFiles).contains(count), data.short(end + 8) == count,
              start <= end, start + data.word(end + 12) == end else { throw failure }
        var cursor = start
        var spans: [Range<Int>] = []
        var files: [String: Data] = [:]
        var names = Set<String>()
        var remaining = LoomAssetArchivePayload.maximumInputBytes
        for _ in 0..<count {
            guard cursor + 46 <= end, data.word(cursor) == 0x02014b50 else { throw failure }
            let flags = data.short(cursor + 8)
            let method = data.short(cursor + 10)
            let crc = data.word(cursor + 16)
            let packed = data.word(cursor + 20)
            let size = data.word(cursor + 24)
            let nameLength = data.short(cursor + 28)
            let extraLength = data.short(cursor + 30)
            let commentLength = data.short(cursor + 32)
            let attributes = data.word(cursor + 38) >> 16
            let offset = data.word(cursor + 42)
            let nameStart = cursor + 46
            let next = nameStart + nameLength + extraLength + commentLength
            guard flags & ~0x0806 == 0, [0, 8].contains(method), size <= remaining,
                  (1...LoomAssetArchivePayload.maximumNameBytes).contains(nameLength), next <= end,
                  data.short(cursor + 34) == 0, [0, 0x8000].contains(attributes & 0xf000),
                  offset + 30 <= start, data.word(offset) == 0x04034b50,
                  data.short(offset + 6) == flags, data.short(offset + 8) == method,
                  data.word(offset + 14) == crc, data.word(offset + 18) == packed, data.word(offset + 22) == size,
                  data.short(offset + 26) == nameLength else { throw failure }
            let body = offset + 30 + nameLength + data.short(offset + 28)
            guard body <= start, packed <= start - body else { throw failure }
            let nameBytes = data[nameStart..<(nameStart + nameLength)]
            guard nameBytes.elementsEqual(data[(offset + 30)..<(offset + 30 + nameLength)]),
                  let name = String(data: nameBytes, encoding: .utf8),
                  LoomAssetArchivePayload.validPath(name), names.insert(name.lowercased()).inserted,
                  size <= LoomAssetArchivePayload.byteLimit(for: name) else { throw failure }
            let payload = Data(data[body..<(body + packed)])
            let value: Data
            if method == 0 {
                guard packed == size else { throw failure }
                value = payload
            } else {
                guard let inflated = ArchiveCompression.inflateRaw(payload, length: size) else { throw failure }
                value = inflated
            }
            guard ArchiveCompression.checksum(value) == crc else { throw failure }
            remaining -= size
            files[name] = value
            spans.append(offset..<(body + packed))
            cursor = next
        }
        var nextOffset = 0
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard span.lowerBound == nextOffset else { throw failure }
            nextOffset = span.upperBound
        }
        guard cursor == end, nextOffset == start else { throw failure }
        return files
    }

    public static func installedFiles(_ data: Data) throws -> [String: Data] {
        guard data.count <= LoomAssetServiceInterface.Operation.installedPackage.maxInputBytes,
              let package = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let files = package["files"] as? [String: Data] else {
            throw LoomAssetArchivePayload.Failure.malformed
        }
        return files
    }
}

private enum ArchiveCompression {
    static func checksum(_ data: Data) -> Int {
        data.withUnsafeBytes { Int(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(data.count))) }
    }

    static func inflateRaw(_ input: Data, length: Int) -> Data? {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var output = Data(count: length + 1)
        let result = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(input.count)
                stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(destination.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard result == Z_STREAM_END, stream.total_out == length, stream.total_in == input.count else { return nil }
        output.count = length
        return output
    }
}

private extension Data {
    func short(_ offset: Int) -> Int {
        Int(LoomWireBytes.word(self, at: offset, as: UInt16.self))
    }

    func word(_ offset: Int) -> Int {
        Int(LoomWireBytes.word(self, at: offset, as: UInt32.self))
    }
}
