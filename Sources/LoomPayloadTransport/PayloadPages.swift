import CryptoKit
import Foundation
import LoomWireBytes

@objc public protocol LoomPayloadPagingProtocol {
    func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void)
    func discardPayload(_ request: String)
}

public enum LoomPayloadPages {
    public static let maximumMetadataBytes = 64 << 10
    public static let maximumPageBytes = 1 << 20
    private static let headerBytes = 88
    private static let bulkBytes = maximumPageBytes
    private static let inlineBytes = maximumMetadataBytes - headerBytes
    private static let magic: UInt32 = 0x3150_414c

    public enum Failure: Error {
        case invalid
    }

    private static func word(_ bytes: Data, _ offset: Int) -> UInt32 {
        LoomWireBytes.word(bytes, at: bytes.startIndex + offset, as: UInt32.self)
    }

    private static func pageCount(_ bytes: Int) -> Int { (bytes - 1) / bulkBytes + 1 }

    @available(macOS 10.15, *)
    public static func inline(_ payload: Data, request: String, kind: Int32) -> Data? {
        guard payload.count <= inlineBytes else { return nil }
        return header(payload, request: request, kind: kind)
    }

    @available(macOS 10.15, *)
    fileprivate static func header(_ payload: Data, request: String, kind: Int32) -> Data? {
        guard !payload.isEmpty, let count = UInt32(exactly: payload.count),
              let uuid = UUID(uuidString: request), uuid.uuidString == request else { return nil }
        let prefixBytes = min(inlineBytes, payload.count)
        let remaining = payload.count - prefixBytes
        var data = Data(capacity: headerBytes + prefixBytes)
        LoomWireBytes.append(magic, to: &data)
        LoomWireBytes.append(UInt32(bitPattern: kind), to: &data)
        LoomWireBytes.append(count, to: &data)
        LoomWireBytes.append(UInt32(remaining == 0 ? 0 : pageCount(remaining)), to: &data)
        LoomWireBytes.append(UInt32(bulkBytes), to: &data)
        data.append(contentsOf: request.utf8)
        data.append(contentsOf: SHA256.hash(data: payload))
        data.append(payload.prefix(prefixBytes))
        return data
    }

    @available(macOS 10.15, *)
    public final class Receiver {
        private let count: Int
        private let pages: Int
        private let digest: Data
        private var hash = SHA256()
        private var data: Data
        public private(set) var index: Int32 = 0

        public init(header: Data, request: String, kind: Int32, maximumBytes: Int) throws {
            guard (headerBytes...maximumMetadataBytes).contains(header.count),
                  word(header, 0) == magic,
                  word(header, 4) == UInt32(bitPattern: kind),
                  word(header, 16) == UInt32(bulkBytes),
                  request.utf8.count == 36,
                  header.dropFirst(20).prefix(36).elementsEqual(request.utf8) else { throw Failure.invalid }
            count = Int(word(header, 8))
            pages = Int(word(header, 12))
            digest = Data(header.dropFirst(56).prefix(32))
            guard count > 0, count <= maximumBytes else { throw Failure.invalid }
            let prefix = header.dropFirst(headerBytes)
            let expectedPrefix = min(inlineBytes, count)
            let remaining = count - expectedPrefix
            guard prefix.count == expectedPrefix, pages == (remaining == 0 ? 0 : pageCount(remaining)) else { throw Failure.invalid }
            data = Data(prefix)
            hash.update(data: prefix)
        }

        public var declaredBytes: Int { count }
        public var needsPage: Bool { Int(index) < pages }

        public func append(_ page: Data, index pageIndex: Int32) throws {
            guard needsPage, page.count == min(bulkBytes, count - data.count),
                  pageIndex == index else { throw Failure.invalid }
            if index == 0 { data.reserveCapacity(count) }
            hash.update(data: page)
            data.append(page)
            index += 1
        }

        public func finish() throws -> Data {
            guard !needsPage, data.count == count, hash.finalize().elementsEqual(digest) else { throw Failure.invalid }
            return data
        }

        public func fetch(
            request: String,
            service: LoomPayloadPagingProtocol,
            on queue: DispatchQueue,
            isActive: @escaping () -> Bool,
            completion: @escaping (Result<Data, Error>) -> Void
        ) {
            guard isActive() else { service.discardPayload(request); return }
            guard needsPage else { completion(Result { try finish() }); return }
            let window = Window(end: min(Int(index) + 2, pages))
            for pageIndex in Int(index)..<window.end {
                service.readPayloadPage(request, index: Int32(pageIndex)) { received, page in
                    queue.async {
                        guard !window.closed else { return }
                        guard isActive() else {
                            window.closed = true
                            service.discardPayload(request)
                            return
                        }
                        do {
                            guard received == Int32(pageIndex), received >= self.index, let page, page.count <= bulkBytes,
                                  window.pages.updateValue(page, forKey: received) == nil else { throw Failure.invalid }
                            while let next = window.pages.removeValue(forKey: self.index) {
                                try self.append(next, index: self.index)
                            }
                            if Int(self.index) == window.end {
                                window.closed = true
                                self.fetch(request: request, service: service, on: queue, isActive: isActive, completion: completion)
                            }
                        } catch {
                            window.closed = true
                            service.discardPayload(request)
                            completion(.failure(error))
                        }
                    }
                }
            }
        }

        private final class Window {
            let end: Int
            var pages: [Int32: Data] = [:]
            var closed = false

            init(end: Int) { self.end = end }
        }
    }

    public final class Store {
        private struct Key: Hashable {
            let request: String
            let owner: ObjectIdentifier
        }

        private struct Transfer {
            let data: Data
            let generation: UUID
            var next = 0
        }

        private let lock = NSLock()
        private let expiryQueue = DispatchQueue(label: "loom.payload.expiry")
        private let maximumBytes: Int
        private let maximumTransfers: Int
        private var bytes = 0
        private var transfers: [Key: Transfer] = [:]
        private var owners = Set<ObjectIdentifier>()

        public init(maximumBytes: Int, maximumTransfers: Int) {
            self.maximumBytes = maximumBytes
            self.maximumTransfers = maximumTransfers
        }

        public func add(_ owner: ObjectIdentifier) {
            lock.lock()
            owners.insert(owner)
            lock.unlock()
        }

        public func remove(_ owner: ObjectIdentifier) {
            lock.lock()
            owners.remove(owner)
            for key in Array(transfers.keys) where key.owner == owner { remove(key) }
            lock.unlock()
        }

        @available(macOS 10.15, *)
        public func offer(_ data: Data, request: String, kind: Int32, owner: ObjectIdentifier, deadline: DispatchTime) -> Data? {
            guard DispatchTime.now() < deadline,
                  let header = LoomPayloadPages.header(data, request: request, kind: kind) else { return nil }
            lock.lock()
            defer { lock.unlock() }
            guard owners.contains(owner) else { return nil }
            if data.count <= inlineBytes { return header }
            let key = Key(request: request, owner: owner)
            guard transfers[key] == nil, transfers.count < maximumTransfers, data.count <= maximumBytes - bytes else { return nil }
            let generation = UUID()
            transfers[key] = Transfer(data: data, generation: generation)
            bytes += data.count
            expiryQueue.asyncAfter(deadline: deadline) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                if self.transfers[key]?.generation == generation { self.remove(key) }
                self.lock.unlock()
            }
            return header
        }

        public func page(_ request: String, index: Int32, owner: ObjectIdentifier) -> Data? {
            guard request.utf8.count == 36, index >= 0 else { return nil }
            let key = Key(request: request, owner: owner)
            lock.lock()
            guard var transfer = transfers[key], transfer.next == Int(index) else {
                remove(key)
                lock.unlock()
                return nil
            }
            let start = inlineBytes + transfer.next * bulkBytes
            let count = min(bulkBytes, transfer.data.count - start)
            if start + count == transfer.data.count {
                remove(key)
            } else {
                transfer.next += 1
                transfers[key] = transfer
            }
            lock.unlock()
            let offset = transfer.data.startIndex + start
            return transfer.data[offset..<(offset + count)]
        }

        public func discard(_ request: String, owner: ObjectIdentifier) {
            guard request.utf8.count == 36 else { return }
            lock.lock()
            remove(Key(request: request, owner: owner))
            lock.unlock()
        }

        private func remove(_ key: Key) {
            if let entry = transfers.removeValue(forKey: key) { bytes -= entry.data.count }
        }
    }
}
