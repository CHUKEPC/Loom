import Foundation
import LoomAssetWire

public final class LoomAssetClient {
    public static let shared = LoomAssetClient {
        let services = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
        let url = services.appendingPathComponent(LoomAssetServiceInterface.bundleName, isDirectory: true)
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: bundleID)
    }

    public enum Failure: Error, Equatable {
        case malformed
        case invalidReply
        case unavailable
        case busy
    }

    private let makeConnection: () -> NSXPCConnection?
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var requests = 0
    private var pendingBytes = 0
    private var reconnectAfter = DispatchTime.now()

    public init(makeConnection: @escaping () -> NSXPCConnection?) {
        self.makeConnection = makeConnection
    }

    public func files(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws -> [String: Data] {
        guard operation.valueLimits == nil else { throw Failure.malformed }
        guard case let .files(files) = try request(input, operation: operation) else { throw Failure.invalidReply }
        return files
    }

    public func value(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws -> LoomAssetValue {
        guard let limits = operation.valueLimits else { throw Failure.malformed }
        guard case let .value(value) = try request(input, operation: operation, limits: limits) else { throw Failure.invalidReply }
        return value
    }

    private enum Payload {
        case value(LoomAssetValue)
        case files([String: Data])
    }

    private func request(_ input: Data, operation: LoomAssetServiceInterface.Operation,
                         limits: LoomAssetValuePayload.Limits? = nil) throws -> Payload {
        guard !Thread.isMainThread else { throw Failure.unavailable }
        guard !input.isEmpty, input.count <= operation.maxInputBytes else { throw Failure.malformed }
        let maximumReply = operation.maxReplyBytes
        let deadline = DispatchTime.now() + operation.totalSeconds
        let reservedBytes = input.count + maximumReply
        let connection = try reserve(reservedBytes)
        defer { release(reservedBytes) }
        let result = Reply()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in result.resolve(.failure(.unavailable)) })
            as? LoomAssetServiceProtocol else { throw Failure.unavailable }
        proxy.prepare(input, operation: operation.rawValue) { status, data, files in
            let reply: Result<Payload, Failure>
            do {
                switch (LoomAssetServiceInterface.Status(rawValue: status), data, files) {
                case let (.success?, data?, nil) where (1...maximumReply).contains(data.count):
                    guard let limits else { throw Failure.invalidReply }
                    reply = .success(.value(try LoomAssetValuePayload.decode(data, limits: limits)))
                case let (.success?, nil, records?) where limits == nil:
                    let files = try Self.files(records)
                    try LoomAssetArchivePayload.checkedSize(files)
                    reply = .success(.files(files))
                case (.malformed?, nil, nil):
                    reply = .failure(.malformed)
                case (.busy?, nil, nil):
                    reply = .failure(.busy)
                case (.unavailable?, nil, nil):
                    reply = .failure(.unavailable)
                default:
                    reply = .failure(.invalidReply)
                }
            } catch {
                reply = .failure(.invalidReply)
            }
            result.resolve(reply)
        }
        guard let outcome = result.wait(until: deadline) else {
            invalidate(connection, retryDelay: 2)
            throw Failure.unavailable
        }
        if case .failure(.invalidReply) = outcome {
            invalidate(connection, retryDelay: 2)
        }
        let payload = try outcome.get()
        lock.lock()
        defer { lock.unlock() }
        guard self.connection === connection else { throw Failure.unavailable }
        return payload
    }

    private static func files(_ records: NSDictionary) throws -> [String: Data] {
        guard (1...LoomAssetArchivePayload.maximumFiles).contains(records.count) else { throw Failure.invalidReply }
        var files: [String: Data] = [:]
        files.reserveCapacity(records.count)
        for case let (name as String, file as Data) in records {
            files[name] = file
        }
        guard files.count == records.count else { throw Failure.invalidReply }
        return files
    }

    private func reserve(_ count: Int) throws -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        guard requests < LoomAssetServiceInterface.maxRequests,
              count <= LoomAssetServiceInterface.maxPendingBytes - pendingBytes else { throw Failure.busy }
        guard DispatchTime.now() >= reconnectAfter else { throw Failure.unavailable }
        let current: NSXPCConnection
        if let connection {
            current = connection
        } else {
            guard let created = makeConnection() else { throw Failure.unavailable }
            created.remoteObjectInterface = LoomAssetServiceInterface.make()
            created.invalidationHandler = { [weak self, weak created] in
                if let created { self?.invalidate(created, retryDelay: 1) }
            }
            created.interruptionHandler = created.invalidationHandler
            created.resume()
            connection = created
            current = created
        }
        requests += 1
        pendingBytes += count
        return current
    }

    private func invalidate(_ disconnected: NSXPCConnection, retryDelay: TimeInterval) {
        lock.lock()
        guard connection === disconnected else { lock.unlock(); return }
        connection = nil
        reconnectAfter = .now() + retryDelay
        lock.unlock()
        disconnected.invalidate()
    }

    private func release(_ count: Int) {
        lock.lock()
        requests -= 1
        pendingBytes -= count
        lock.unlock()
    }

    private final class Reply {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var result: Result<Payload, Failure>?

        func resolve(_ outcome: Result<Payload, Failure>) {
            lock.lock()
            guard result == nil else { lock.unlock(); return }
            result = outcome
            lock.unlock()
            semaphore.signal()
        }

        func wait(until deadline: DispatchTime) -> Result<Payload, Failure>? {
            guard semaphore.wait(timeout: deadline) == .success else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }
}
