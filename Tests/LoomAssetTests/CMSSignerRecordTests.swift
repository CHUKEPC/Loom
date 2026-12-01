import Foundation
import LoomAssetWire
import LoomCMSVerifierServer
import XCTest

final class CMSSignerRecordTests: XCTestCase {
    private func signatures() throws -> [Data] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try Data((0..<32).map { UInt8($0) }).write(to: folder.appendingPathComponent("digest"))
        func openssl(_ args: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = args
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=Fixture", "-keyout", "k.key", "-out", "k.pem"])
        return try [[], ["-noattr"], ["-stream"]].map { extra in
            try openssl(["cms", "-sign", "-binary", "-nodetach", "-md", "sha256", "-in", "digest", "-signer", "k.pem", "-inkey", "k.key",
                         "-outform", "DER", "-out", "s.cms"] + extra)
            return try Data(contentsOf: folder.appendingPathComponent("s.cms"))
        }
    }

    func testExtractorReadsDefiniteAndIndefiniteSignedDataAndRecordsRoundTrip() throws {
        for (index, signature) in try signatures().enumerated() {
            let record = try XCTUnwrap(LoomCMSSignerExtractor.record(signature))
            XCTAssertEqual(record.algorithm, .rsaSHA256)
            XCTAssertEqual(record.signature.count, 256)
            XCTAssertEqual(record.signedAttributes == nil, index == 1)
            XCTAssertEqual(record.signedAttributes?.first, index == 1 ? nil : 0x31)
            XCTAssertEqual(LoomCMSSignerRecord.decode(record.encoded), record)
            XCTAssertNil(LoomCMSSignerRecord.decode(record.encoded + Data([0])))
            XCTAssertNil(LoomCMSSignerRecord.decode(record.encoded.dropLast()))
        }
    }

    func testExtractorAndRecordDecoderSurviveMutations() throws {
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        func next() -> Int {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Int(truncatingIfNeeded: seed & 0x7fff_ffff)
        }
        for signature in try signatures() {
            let encoded = try XCTUnwrap(LoomCMSSignerExtractor.record(signature)).encoded
            for iteration in 0..<1500 {
                var bytes = [UInt8](signature)
                var record = [UInt8](encoded)
                switch iteration % 3 {
                case 0:
                    bytes = Array(bytes.prefix(next() % bytes.count))
                    record = Array(record.prefix(next() % record.count))
                case 1:
                    bytes[next() % bytes.count] = UInt8(truncatingIfNeeded: next())
                    record[next() % record.count] = UInt8(truncatingIfNeeded: next())
                default:
                    bytes[next() % bytes.count] ^= 0x80
                    bytes.insert(UInt8(truncatingIfNeeded: next()), at: next() % bytes.count)
                    record[next() % record.count] ^= 0x80
                }
                _ = LoomCMSSignerExtractor.record(Data(bytes))
                _ = LoomCMSSignerRecord.decode(Data(record))
            }
        }
        XCTAssertNil(LoomCMSSignerExtractor.record(Data([0x30, 0x80] + [UInt8](repeating: 0x30, count: 64) + [0x80])))
        XCTAssertNil(LoomCMSSignerExtractor.record(Data(repeating: 0x30, count: 4096)))
    }
}
