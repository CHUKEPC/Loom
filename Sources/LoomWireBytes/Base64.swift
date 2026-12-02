import Foundation

public enum LoomBase64 {
    public static func decode(_ source: String) -> Data? {
        let count = source.utf8.count
        guard count % 4 == 0 else { return nil }
        var output = Data(capacity: (count / 4) * 3)
        let chunkSize = 3072
        var chunk: [UInt8] = []
        chunk.reserveCapacity(min(chunkSize, (count / 4) * 3))
        var bits: UInt32 = 0
        var position = 0
        var padding = 0
        for byte in source.utf8 {
            let digit: UInt32
            switch byte {
            case 65...90: digit = UInt32(byte - 65)
            case 97...122: digit = UInt32(byte - 97) + 26
            case 48...57: digit = UInt32(byte - 48) + 52
            case 43: digit = 62
            case 47: digit = 63
            case 61:
                guard position >= count - 2 else { return nil }
                padding += 1
                digit = 0
            default: return nil
            }
            guard padding == 0 || byte == 61 else { return nil }
            bits = (bits << 6) | digit
            position += 1
            if position % 4 == 0 {
                chunk.append(UInt8(truncatingIfNeeded: bits >> 16))
                if padding < 2 { chunk.append(UInt8(truncatingIfNeeded: bits >> 8)) }
                if padding == 0 { chunk.append(UInt8(truncatingIfNeeded: bits)) }
                if chunk.count == chunkSize {
                    output.append(contentsOf: chunk)
                    chunk.removeAll(keepingCapacity: true)
                }
                bits = 0
            }
        }
        output.append(contentsOf: chunk)
        return output
    }
}
