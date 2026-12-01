#if DEBUG
import Foundation
import LoomCore

public final class LoomLiveRevisions {
    public struct Snapshot {
        fileprivate let compiled: Data?
        fileprivate let retained: Document?
        public let revision: UInt64

        public var document: Document? {
            retained ?? compiled.flatMap { try? Document(data: $0, limits: .bundled) }
        }

        public var encodedByteCount: Int? { compiled?.count }
        package var hasDocument: Bool { compiled != nil || retained != nil }
    }

    public final class Subscription {
        private let cancel: () -> Void

        fileprivate init(_ cancel: @escaping () -> Void) {
            self.cancel = cancel
        }

        deinit { cancel() }
    }

    private let lock = NSLock()
    private var snapshots: [String: Snapshot] = [:]
    private var subscribers: [String: [UUID: () -> Void]] = [:]
    private var revision: UInt64 = 0

    public init() {}

    public func snapshot(for id: String) -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        return snapshots[id]
    }

    package var snapshotIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(snapshots.keys)
    }

    package var observedIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(subscribers.keys)
    }

    public func subscribe(id: String, _ handler: @escaping () -> Void) -> Subscription {
        let token = UUID()
        lock.lock()
        subscribers[id, default: [:]][token] = handler
        lock.unlock()
        return Subscription { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.subscribers[id]?[token] = nil
            if self.subscribers[id]?.isEmpty == true { self.subscribers[id] = nil }
            self.lock.unlock()
        }
    }

    public func publish(id: String, document: Document?) {
        publish(id: id, compiled: nil, retained: document)
    }

    package func publish(id: String, compiled: Data) {
        publish(id: id, compiled: compiled, retained: nil)
    }

    private func publish(id: String, compiled: Data?, retained: Document?) {
        lock.lock()
        revision &+= 1
        snapshots[id] = Snapshot(compiled: compiled, retained: retained, revision: revision)
        lock.unlock()
        notify(id: id)
    }

    package func notify(id: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let callbacks = self.subscribers[id].map { Array($0.values) } ?? []
            self.lock.unlock()
            for callback in callbacks { callback() }
        }
    }
}
#endif
