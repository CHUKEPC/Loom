import Foundation
import LoomAssetWire
import LoomServiceSandbox

public final class LoomAssetService: NSObject, NSXPCListenerDelegate, LoomAssetServiceProtocol {
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var requests = 0
    private var pendingBytes = 0
    private let queue = DispatchQueue(label: "loom.assets", attributes: .concurrent)
    private let workers = DispatchSemaphore(value: 2)
    private let watchdog = LoomAssetWatchdog(queue: DispatchQueue(label: "loom.assets.watchdog")) { exit(EXIT_FAILURE) }
    private static let sandboxed = LoomServiceSandbox.isActive

    public static func run() -> Never {
        let service = LoomAssetService()
        let listener = NSXPCListener.service()
        listener.delegate = service
        listener.resume()
        exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = ObjectIdentifier(connection)
        lock.lock()
        guard Self.sandboxed, connections.count < LoomAssetServiceInterface.maxRequests else {
            lock.unlock()
            return false
        }
        connections[id] = connection
        lock.unlock()
        connection.invalidationHandler = { [weak self] in self?.removeConnection(id) }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.exportedInterface = LoomAssetServiceInterface.make()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    private func removeConnection(_ id: ObjectIdentifier) {
        lock.lock()
        connections.removeValue(forKey: id)
        lock.unlock()
    }

    public func prepare(_ input: Data, operation rawOperation: Int32, reply: @escaping (Int32, Data?, NSDictionary?) -> Void) {
        typealias Status = LoomAssetServiceInterface.Status
        guard Self.sandboxed, NSXPCConnection.current() != nil else { reply(Status.unavailable.rawValue, nil, nil); return }
        guard let operation = LoomAssetServiceInterface.Operation(rawValue: rawOperation),
              !input.isEmpty, input.count <= operation.maxInputBytes else {
            reply(Status.malformed.rawValue, nil, nil)
            return
        }
        let reservedBytes = input.count + operation.maxReplyBytes
        guard reserve(reservedBytes) else { reply(Status.busy.rawValue, nil, nil); return }
        let deadline = DispatchTime.now() + operation.executionSeconds
        queue.async {
            defer { self.release(reservedBytes) }
            guard self.workers.wait(timeout: deadline) == .success else {
                reply(Status.busy.rawValue, nil, nil)
                return
            }
            defer { self.workers.signal() }
            guard DispatchTime.now() < deadline else {
                reply(Status.busy.rawValue, nil, nil)
                return
            }
            let watch = self.watchdog.begin(until: deadline)
            defer { self.watchdog.end(watch) }
            do {
                let (payload, files): (Data?, [String: Data]?) = try autoreleasepool {
                    switch operation {
                    case .archive, .installedPackage:
                        let files = try operation == .archive ? LoomAssetArchiveParser.files(input) : LoomAssetArchiveParser.installedFiles(input)
                        try LoomAssetArchivePayload.checkedSize(files)
                        return (nil, files)
                    case .json, .widgetState, .pluginMetadata, .widgetCallback:
                        guard let limits = operation.valueLimits else { throw LoomAssetValuePayload.Failure.malformed }
                        let value = try LoomAssetJSONParser.parse(input, limits: limits, requiresRecord: operation == .widgetState || operation == .widgetCallback,
                                                                    uniqueKeys: operation == .pluginMetadata)
                        return (try LoomAssetValuePayload.encode(value, limits: limits), nil)
                    case .storeRegistry, .storeBlob:
                        guard let limits = operation.valueLimits else { throw LoomAssetValuePayload.Failure.malformed }
                        let value = try LoomAssetLegacyStoreParser.parse(input, blob: operation == .storeBlob, limits: limits)
                        return (try LoomAssetValuePayload.encode(value, limits: limits), nil)
                    case .localization:
                        return (try Self.localization(input), nil)
                    }
                }
                reply(Status.success.rawValue, payload, files.map { $0 as NSDictionary })
            } catch {
                reply(Status.malformed.rawValue, nil, nil)
            }
        }
    }

    package static func localization(_ input: Data) throws -> Data {
        let limits = LoomAssetValuePayload.Limits.storeRegistry
        guard !input.isEmpty, input.count <= limits.inputBytes,
              let strings = try PropertyListSerialization.propertyList(from: input, options: [], format: nil) as? [String: String],
              strings.count < limits.nodes else { throw LoomAssetValuePayload.Failure.malformed }
        return try LoomAssetValuePayload.encode(.record(strings.mapValues(LoomAssetValue.string)), limits: limits)
    }

    private func reserve(_ count: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard requests < LoomAssetServiceInterface.maxRequests,
              count <= LoomAssetServiceInterface.maxPendingBytes - pendingBytes else { return false }
        requests += 1
        pendingBytes += count
        return true
    }

    private func release(_ count: Int) {
        lock.lock()
        requests -= 1
        pendingBytes -= count
        lock.unlock()
    }

}
