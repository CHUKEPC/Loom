import Foundation
import LoomAssetWire

public enum LoomCMSSignerExtractor {
    private struct Element {
        let tag: UInt8
        let start: Int
        let content: Range<Int>
        let end: Int
        let definite: Bool
    }

    private static let signedData: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02]
    private static let sha256: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]
    private static let rsa: [[UInt8]] = [
        [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01],
        [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b]
    ]
    private static let ecdsa: [UInt8] = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]
    private static let maximumDepth = 16

    public static func record(_ message: Data) -> LoomCMSSignerRecord? {
        let bytes = [UInt8](message)
        guard bytes.count <= LoomCMSVerifierInterface.maxSignatureBytes,
              let root = element(bytes, at: 0, depth: 0), root.tag == 0x30, root.end == bytes.count,
              let top = children(bytes, of: root, depth: 1), top.count == 2,
              top[0].tag == 0x06, Array(bytes[top[0].content]) == signedData, top[1].tag == 0xa0,
              let wrapped = children(bytes, of: top[1], depth: 2), wrapped.count == 1, wrapped[0].tag == 0x30,
              let fields = children(bytes, of: wrapped[0], depth: 3), fields.count >= 4,
              fields[0].tag == 0x02, fields[1].tag == 0x31, fields[2].tag == 0x30,
              let signers = fields.last, signers.tag == 0x31,
              fields.dropFirst(3).dropLast().allSatisfy({ $0.tag == 0xa0 || $0.tag == 0xa1 }),
              let infos = children(bytes, of: signers, depth: 4), infos.count == 1, infos[0].tag == 0x30,
              let info = children(bytes, of: infos[0], depth: 5), info.count >= 5 else { return nil }
        guard info[0].tag == 0x02, [0x30, 0x80, 0xa0].contains(info[1].tag), info[2].tag == 0x30,
              algorithm(bytes, info[2], depth: 6) == sha256 else { return nil }
        var index = 3
        var attributes: Data?
        if info[index].tag == 0xa0 {
            let set = info[index]
            guard set.definite else { return nil }
            var encoded = Array(bytes[set.start..<set.end])
            encoded[0] = 0x31
            attributes = Data(encoded)
            index += 1
        }
        guard index + 1 < info.count, info[index].tag == 0x30, let oid = algorithm(bytes, info[index], depth: 6),
              info[index + 1].tag == 0x04, info[index + 1].definite,
              info.count == index + 2 || (info.count == index + 3 && info[index + 2].tag == 0xa1) else { return nil }
        let kind: LoomCMSSignerRecord.Algorithm
        if rsa.contains(oid) { kind = .rsaSHA256 }
        else if oid == ecdsa { kind = .ecdsaSHA256 }
        else { return nil }
        return LoomCMSSignerRecord(algorithm: kind, signature: Data(bytes[info[index + 1].content]), signedAttributes: attributes)
    }

    private static func algorithm(_ bytes: [UInt8], _ sequence: Element, depth: Int) -> [UInt8]? {
        guard let parts = children(bytes, of: sequence, depth: depth), (1...2).contains(parts.count), parts[0].tag == 0x06,
              parts.count == 1 || (parts[1].tag == 0x05 && parts[1].content.isEmpty) else { return nil }
        return Array(bytes[parts[0].content])
    }

    private static func element(_ bytes: [UInt8], at offset: Int, depth: Int) -> Element? {
        guard depth <= maximumDepth, offset + 2 <= bytes.count else { return nil }
        let tag = bytes[offset]
        guard tag & 0x1f != 0x1f else { return nil }
        let first = Int(bytes[offset + 1])
        var cursor = offset + 2
        if first == 0x80 {
            guard tag & 0x20 != 0 else { return nil }
            var children = cursor
            while true {
                guard children + 2 <= bytes.count else { return nil }
                if bytes[children] == 0, bytes[children + 1] == 0 {
                    return Element(tag: tag, start: offset, content: cursor..<children, end: children + 2, definite: false)
                }
                guard let child = element(bytes, at: children, depth: depth + 1) else { return nil }
                children = child.end
            }
        }
        var length = first
        if first > 0x80 {
            let count = first - 0x80
            guard count <= 3, cursor + count <= bytes.count else { return nil }
            length = 0
            for byte in bytes[cursor..<(cursor + count)] { length = length << 8 | Int(byte) }
            cursor += count
        }
        guard length <= bytes.count - cursor else { return nil }
        return Element(tag: tag, start: offset, content: cursor..<(cursor + length), end: cursor + length, definite: true)
    }

    private static func children(_ bytes: [UInt8], of parent: Element, depth: Int) -> [Element]? {
        guard parent.tag & 0x20 != 0 else { return nil }
        var result: [Element] = []
        var cursor = parent.content.lowerBound
        while cursor < parent.content.upperBound {
            guard result.count < 64, let child = element(bytes, at: cursor, depth: depth), child.end <= parent.content.upperBound else { return nil }
            result.append(child)
            cursor = child.end
        }
        return result
    }
}
