import Foundation
import LoomPayloadTransport
import XCTest

@available(macOS 10.15, *)
final class AssetPagingTests: XCTestCase {
    private let bytes = Data(repeating: 0xab, count: (3 << 20) + 17)
    private let owner = NSObject()
    private let kind: Int32 = 7

    func testPullChecksOrderOwnerAndDigest() throws {
        let (store, request, header) = try transfer()
        let id = ObjectIdentifier(owner)
        let receiver = try makeReceiver(header, request)
        XCTAssertThrowsError(try receiver.finish())
        let otherOwner = NSObject()
        store.add(ObjectIdentifier(otherOwner))
        XCTAssertNil(store.page(request, index: 0, owner: ObjectIdentifier(otherOwner)))
        let first = try XCTUnwrap(store.page(request, index: 0, owner: id))
        let second = try XCTUnwrap(store.page(request, index: 1, owner: id))
        let last = try XCTUnwrap(store.page(request, index: 2, owner: id))
        XCTAssertEqual(first.count, LoomPayloadPages.maximumPageBytes)
        XCTAssertThrowsError(try receiver.append(second, index: 1))
        try receiver.append((Data([9, 8, 7]) + first).dropFirst(3), index: 0)
        XCTAssertThrowsError(try receiver.append(first, index: 0))
        try receiver.append(second, index: 1)
        try receiver.append(last, index: 2)
        XCTAssertNil(store.page(request, index: 3, owner: id))
        XCTAssertEqual(try receiver.finish(), bytes)

        let corrupt = try makeReceiver(header, request)
        var mutated = first
        mutated[mutated.startIndex] ^= 1
        try corrupt.append(mutated, index: 0)
        try corrupt.append(second, index: 1)
        try corrupt.append(last, index: 2)
        XCTAssertThrowsError(try corrupt.finish())
    }

    func testRejectsUnboundAndMalformedHeaders() throws {
        let (_, request, header) = try transfer()
        XCTAssertThrowsError(try makeReceiver(header, UUID().uuidString))
        XCTAssertThrowsError(try LoomPayloadPages.Receiver(header: header, request: request, kind: kind + 1, maximumBytes: bytes.count))
        XCTAssertThrowsError(try LoomPayloadPages.Receiver(header: header, request: request, kind: kind, maximumBytes: bytes.count - 1))
        for length in Array(0..<88) + [header.count - 2, header.count - 1] {
            XCTAssertThrowsError(try makeReceiver(header.prefix(length), request))
        }
        for index in [0, 4, 8, 12, 16, 20, 55, 56, 87, 88, header.count - 1] {
            var malformed = header
            malformed[index] ^= 0xff
            XCTAssertThrowsError(try makeReceiver(malformed, request).finish())
        }
    }

    func testDiscardAndConnectionRemovalReleaseReservations() throws {
        let (store, request, _) = try transfer()
        let id = ObjectIdentifier(owner)
        let next = UUID().uuidString
        XCTAssertNil(store.offer(bytes, request: next, kind: kind, owner: id, deadline: .now() + 5))
        XCTAssertNotNil(store.page(request, index: 0, owner: id))
        store.discard(request, owner: id)
        XCTAssertNil(store.page(request, index: 1, owner: id))
        XCTAssertNotNil(store.offer(bytes, request: next, kind: kind, owner: id, deadline: .now() + 5))
        store.remove(id)
        XCTAssertNil(store.page(next, index: 0, owner: id))
        XCTAssertNil(store.offer(bytes, request: next, kind: kind, owner: id, deadline: .now() + 5))
    }

    func testInlineCarriesOnlyTheAdmittedBytes() throws {
        let small = Data([1, 2, 3])
        let request = UUID().uuidString
        let header = try XCTUnwrap(LoomPayloadPages.inline(small, request: request, kind: kind))
        let receiver = try makeReceiver(header, request)
        XCTAssertFalse(receiver.needsPage)
        XCTAssertEqual(try receiver.finish(), small)
        var corrupted = header
        corrupted[corrupted.index(before: corrupted.endIndex)] ^= 1
        XCTAssertThrowsError(try makeReceiver(corrupted, request).finish())
    }

    private func transfer() throws -> (LoomPayloadPages.Store, String, Data) {
        let store = LoomPayloadPages.Store(maximumBytes: bytes.count, maximumTransfers: 1)
        let id = ObjectIdentifier(owner)
        store.add(id)
        let request = UUID().uuidString
        let header = try XCTUnwrap(store.offer(bytes, request: request, kind: kind, owner: id, deadline: .now() + 5))
        return (store, request, header)
    }

    private func makeReceiver(_ header: Data, _ request: String) throws -> LoomPayloadPages.Receiver {
        try LoomPayloadPages.Receiver(header: header, request: request, kind: kind, maximumBytes: bytes.count)
    }
}
