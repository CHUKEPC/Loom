import Foundation
import LoomAssetClient
import LoomAssetServer
import LoomAssetWire
import XCTest

final class AssetArchiveTests: XCTestCase {
    private let archive = Data(base64Encoded: "UEsDBBQAAAAIAAAAIlA5wx6vDgAAAAwAAAALAAAAcGx1Z2luLmpzb26rVkrLL8pNLFGyMqwFAFBLAwQUAAAACAAAACJQ6Pbr6w8AAAANAAAAEwAAAGRvY3VtZW50cy9tYWluLmxvb20LSa0o0VDySM3JyVfSBABQSwECFAMUAAAACAAAACJQOcMerw4AAAAMAAAACwAAAAAAAAAAAAAAgAEAAAAAcGx1Z2luLmpzb25QSwECFAMUAAAACAAAACJQ6Pbr6w8AAAANAAAAEwAAAAAAAAAAAAAAgAE3AAAAZG9jdW1lbnRzL21haW4ubG9vbVBLBQYAAAAAAgACAHoAAAB3AAAAAAA=")!
    private let files = [
        "plugin.json": Data(#"{"format":1}"#.utf8),
        "documents/main.loom": Data(#"Text("Hello")"#.utf8)
    ]

    func testDeflatedArchiveAndLegacyInstalledPackage() throws {
        let framed = Data([7, 8, 9]) + archive + Data([10])
        XCTAssertEqual(try LoomAssetArchiveParser.files(framed.dropFirst(3).dropLast()), files)
        let old = try PropertyListSerialization.data(fromPropertyList: ["files": files], format: .binary, options: 0)
        XCTAssertEqual(try LoomAssetArchiveParser.installedFiles(old), files)
        let reply = try LoomAssetArchivePayload.encode(files)
        XCTAssertEqual(try LoomAssetArchivePayload.decode((Data([0, 0, 0]) + reply).dropFirst(3)), files)
    }

    func testIndependentDecoderRejectsDuplicatePathsAndTrailingBytes() throws {
        let payload = try LoomAssetArchivePayload.encode(["assets/x.png": Data([1])])
        var duplicate = payload
        duplicate[4] = 2
        duplicate.append(payload.dropFirst(8))
        XCTAssertThrowsError(try LoomAssetArchivePayload.decode(duplicate))
        XCTAssertThrowsError(try LoomAssetArchivePayload.decode(payload + Data([0])))
        XCTAssertThrowsError(try LoomAssetArchivePayload.encode(["assets/X.png": Data(), "assets/x.png": Data()]))
        XCTAssertThrowsError(try LoomAssetArchivePayload.encode(["signature.json": Data(count: 32 * 1024 + 1)]))
        for length in 0..<payload.count {
            XCTAssertThrowsError(try LoomAssetArchivePayload.decode(payload.prefix(length)))
        }
    }

    func testMutationFuzzArchiveReader() throws {
        var seed: UInt64 = 0x7ba1_31b5_81b3_4ee3
        var succeeded = 0
        var refused = 0
        for iteration in 0..<8192 {
            let input = mutate(archive, iteration: iteration, seed: &seed)
            do {
                let files = try LoomAssetArchiveParser.files(input)
                let bytes = try LoomAssetArchivePayload.encode(files)
                XCTAssertEqual(try LoomAssetArchivePayload.decode(bytes), files)
                succeeded += 1
            } catch {
                refused += 1
            }
        }
        XCTAssertGreaterThan(succeeded, 0)
        XCTAssertGreaterThan(refused, 0)
    }

    func testMutationFuzzIndependentReplyDecoder() throws {
        let payload = try LoomAssetArchivePayload.encode(files)
        var seed: UInt64 = 0xa03f_98e2_5d09_7412
        var succeeded = 0
        var refused = 0
        for iteration in 0..<8192 {
            let input = mutate(payload, iteration: iteration, seed: &seed)
            do {
                let files = try LoomAssetArchivePayload.decode(input)
                XCTAssertEqual(try LoomAssetArchivePayload.encode(files), input)
                succeeded += 1
            } catch {
                refused += 1
            }
        }
        XCTAssertGreaterThan(succeeded, 0)
        XCTAssertGreaterThan(refused, 0)
    }

    func testAnonymousConnectionCarriesTypedReplyAndRefusesMalformedArchive() {
        let fixture = archive
        let expected = files
        let delegate = ArchiveEndpoint()
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        defer { listener.invalidate() }
        let endpoint = listener.endpoint
        let client = LoomAssetClient { NSXPCConnection(listenerEndpoint: endpoint) }
        let finished = expectation(description: "The client decodes the reply on its worker")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            do {
                let decoded = try client.files(fixture, operation: .archive)
                XCTAssertEqual(decoded, expected)
                XCTAssertEqual(try client.files(fixture, operation: .archive), expected)
                XCTAssertThrowsError(try client.files(fixture.dropLast(), operation: .archive)) {
                    XCTAssertEqual($0 as? LoomAssetClient.Failure, .malformed)
                }
            } catch {
                XCTFail("Asset request failed: \(error)")
            }
        }
        wait(for: [finished], timeout: 5)
        withExtendedLifetime(delegate) {}
    }

    func testClientRejectsUnvalidatedFileRecords() {
        let records: [NSDictionary] = [
            ["../outside": Data([1])] as NSDictionary,
            [NSData(bytes: [1], length: 1): NSString(string: "plugin.json")],
            ["plugin.json": NSString(string: "{}")],
            [:]
        ]
        for record in records {
            let delegate = ArchiveEndpoint(overrideFiles: record)
            let listener = NSXPCListener.anonymous()
            listener.delegate = delegate
            listener.resume()
            defer { listener.invalidate() }
            let endpoint = listener.endpoint
            let client = LoomAssetClient { NSXPCConnection(listenerEndpoint: endpoint) }
            let archive = self.archive
            let finished = expectation(description: "The client rejects the file record")
            DispatchQueue.global().async {
                defer { finished.fulfill() }
                do {
                    _ = try client.files(archive, operation: .archive)
                    XCTFail("Expected the client to reject an unvalidated file record")
                } catch {
                    XCTAssertEqual(error as? LoomAssetClient.Failure, .invalidReply)
                }
            }
            wait(for: [finished], timeout: 5)
            withExtendedLifetime(delegate) {}
        }
    }

    func testMainThreadAndMissingConnectionFailClosed() {
        let client = LoomAssetClient { nil }
        XCTAssertThrowsError(try client.files(archive, operation: .archive)) {
            XCTAssertEqual($0 as? LoomAssetClient.Failure, .unavailable)
        }
        let fixture = archive
        let finished = expectation(description: "The client reports missing service")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            do {
                _ = try client.files(fixture, operation: .archive)
                XCTFail("Missing connection should fail")
            } catch {
                XCTAssertEqual(error as? LoomAssetClient.Failure, .unavailable)
            }
        }
        wait(for: [finished], timeout: 5)
    }

    private func mutate(_ bytes: Data, iteration: Int, seed: inout UInt64) -> Data {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        var input = Data([1, 2, 3]) + bytes
        let index = 3 + Int(seed % UInt64(bytes.count))
        switch iteration % 6 {
        case 0: return input.dropFirst(3)
        case 1: input = input.prefix(index)
        case 2: input.append(UInt8(truncatingIfNeeded: seed))
        case 3: input[index] = UInt8(truncatingIfNeeded: seed >> 8)
        case 4: input[index] ^= 1 << Int(seed & 7)
        default: input.remove(at: index)
        }
        return input.dropFirst(3)
    }
}

private final class ArchiveEndpoint: NSObject, NSXPCListenerDelegate, LoomAssetServiceProtocol {
    private let overrideFiles: NSDictionary?

    init(overrideFiles: NSDictionary? = nil) {
        self.overrideFiles = overrideFiles
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = LoomAssetServiceInterface.make()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func prepare(_ input: Data, operation: Int32, reply: @escaping (Int32, Data?, NSDictionary?) -> Void) {
        guard operation == LoomAssetServiceInterface.Operation.archive.rawValue,
              let files = try? LoomAssetArchiveParser.files(input) else {
            reply(LoomAssetServiceInterface.Status.malformed.rawValue, nil, nil)
            return
        }
        reply(LoomAssetServiceInterface.Status.success.rawValue, nil, overrideFiles ?? files as NSDictionary)
    }
}
