import Foundation
import zlib

enum TiledCompression {
    static func inflate(_ input: Data, into output: inout Data) -> Int? {
        guard let inputCount = UInt32(exactly: input.count),
              let outputCount = UInt32(exactly: output.count), inputCount > 0, outputCount > 0 else { return nil }
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        let status = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                guard let inputStart = source.bindMemory(to: UInt8.self).baseAddress,
                      let outputStart = destination.bindMemory(to: UInt8.self).baseAddress else { return Z_STREAM_ERROR }
                stream.next_in = UnsafeMutablePointer(mutating: inputStart)
                stream.avail_in = inputCount
                stream.next_out = outputStart
                stream.avail_out = outputCount
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_in == inputCount else { return nil }
        return Int(stream.total_out)
    }
}
