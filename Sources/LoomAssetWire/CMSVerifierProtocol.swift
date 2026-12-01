import Foundation

@objc public protocol LoomCMSVerifierProtocol {
    func verify(_ signature: Data, digest: Data, certificate: Data, reply: @escaping (Data?) -> Void)
}

public enum LoomCMSVerifierInterface {
    public static let bundleName = "LoomCMSVerifier.xpc"
    public static let maxSignatureBytes = 32 << 10
    public static let maxCertificateBytes = 16 << 10
    public static let maxRequests = 2
    public static let serviceTimeout: TimeInterval = 2
    public static let clientTimeout: TimeInterval = 3

    public static func make() -> NSXPCInterface {
        NSXPCInterface(with: LoomCMSVerifierProtocol.self)
    }

    public static func acceptable(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        !signature.isEmpty && signature.count <= maxSignatureBytes && digest.count == 32 &&
            !certificate.isEmpty && certificate.count <= maxCertificateBytes
    }
}

public struct LoomCMSSignerRecord: Equatable {
    public enum Algorithm: UInt8 {
        case rsaSHA256 = 1
        case ecdsaSHA256 = 2
    }

    public static let maxSignatureBytes = 1024
    public static let maxAttributeBytes = 4096
    private static let magic: [UInt8] = [0x43, 0x4d, 0x53, 0x31]

    public let algorithm: Algorithm
    public let signature: Data
    public let signedAttributes: Data?

    public init?(algorithm: Algorithm, signature: Data, signedAttributes: Data?) {
        guard (1...Self.maxSignatureBytes).contains(signature.count) else { return nil }
        if let signedAttributes {
            guard (2...Self.maxAttributeBytes).contains(signedAttributes.count), signedAttributes.first == 0x31 else { return nil }
        }
        self.algorithm = algorithm
        self.signature = Data(signature)
        self.signedAttributes = signedAttributes.map { Data($0) }
    }

    public var encoded: Data {
        var out = Data(Self.magic)
        out.append(algorithm.rawValue)
        Self.append(signature, to: &out)
        Self.append(signedAttributes ?? Data(), to: &out)
        return out
    }

    public static func decode(_ data: Data) -> LoomCMSSignerRecord? {
        let bytes = [UInt8](data)
        guard bytes.count >= 9, bytes.count <= 9 + maxSignatureBytes + maxAttributeBytes,
              Array(bytes[0..<4]) == magic, let algorithm = Algorithm(rawValue: bytes[4]) else { return nil }
        let signatureCount = Int(bytes[5]) << 8 | Int(bytes[6])
        guard signatureCount <= bytes.count - 9 else { return nil }
        let attributesAt = 7 + signatureCount
        let attributesCount = Int(bytes[attributesAt]) << 8 | Int(bytes[attributesAt + 1])
        guard attributesAt + 2 + attributesCount == bytes.count else { return nil }
        let attributes = attributesCount == 0 ? nil : Data(bytes[(attributesAt + 2)...])
        return LoomCMSSignerRecord(algorithm: algorithm, signature: Data(bytes[7..<attributesAt]), signedAttributes: attributes)
    }

    private static func append(_ field: Data, to out: inout Data) {
        out.append(UInt8(truncatingIfNeeded: field.count >> 8))
        out.append(UInt8(truncatingIfNeeded: field.count))
        out.append(field)
    }
}
