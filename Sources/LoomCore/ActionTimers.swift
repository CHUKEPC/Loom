import Foundation

public extension LoomRuntimeDelegate {
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
}

public enum LoomTimerKind: UInt8 {
    case after, every, debounce, throttle
}

public enum LoomTimerTarget: Hashable {
    case discard
    case bind
    case local(Int32)
    case state(Int32)
}

final class LoomActionTimers {
    enum Scheduling {
        case scheduled(Value)
        case suppressed
        case rejected
    }

    private struct Key: Hashable {
        let kind: LoomTimerKind
        let name: String
    }

    static var scheduleFactory: ((LoomTimerKind, Double, @escaping () -> Void) -> () -> Void)?

    private let clock: ((LoomTimerKind, Double, @escaping () -> Void) -> (() -> Void)?)?

    init(clock: ((LoomTimerKind, Double, @escaping () -> Void) -> (() -> Void)?)? = nil) {
        self.clock = clock
    }

    private struct Entry {
        let cancel: () -> Void
        let key: Key?
    }

    private var active: [String: Entry] = [:]
    private var keyed: [Key: String] = [:]

    var inventory: [(id: String, kind: LoomTimerKind?, key: String?)] {
        active.map { ($0.key, $0.value.key?.kind, $0.value.key?.name) }.sorted { $0.0 < $1.0 }
    }

    deinit { cancelAll() }

    func schedule(_ kind: LoomTimerKind, key name: String?, seconds: Double, trust: LoomTrust, fire: @escaping (Value) -> Void) -> Scheduling {
        let maximumSeconds = trust == .app ? 3600.0 : 300.0
        guard Thread.isMainThread, seconds.isFinite, seconds >= 0, seconds <= maximumSeconds else { return .rejected }
        let key = name.map { Key(kind: kind, name: $0) }
        if let key, let existing = keyed[key] {
            if kind == .throttle { return .suppressed }
            cancel(.string(existing))
        }
        let limit = trust == .app ? 256 : trust == .user ? 32 : 8
        guard active.count < limit else { return .rejected }
        let minimumSeconds: Double
        switch kind {
        case .after, .debounce: minimumSeconds = trust == .app ? 0.001 : 0.01
        case .every, .throttle: minimumSeconds = trust == .app ? 0.01 : 0.1
        }
        let interval = max(seconds, minimumSeconds)
        let handle = "loom-timer:" + UUID().uuidString
        let eventHandler: () -> Void
        switch kind {
        case .every:
            eventHandler = { [weak self] in
                guard self?.active[handle] != nil else { return }
                fire(.string(handle))
            }
        case .throttle:
            eventHandler = { [weak self] in self?.cancel(.string(handle)) }
        case .after, .debounce:
            eventHandler = { [weak self] in
                guard let self, self.active[handle] != nil else { return }
                self.cancel(.string(handle))
                fire(.string(handle))
            }
        }
        let cancelTimer: () -> Void
        if let clock, let cancel = clock(kind, interval, eventHandler) {
            cancelTimer = cancel
        } else if let scheduleFactory = LoomActionTimers.scheduleFactory {
            cancelTimer = scheduleFactory(kind, interval, eventHandler)
        } else {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            let start = DispatchTime.now()
            let delay = DispatchTimeInterval.milliseconds(Int((interval * 1000).rounded(.up)))
            let leeway = DispatchTimeInterval.milliseconds(1)
            switch kind {
            case .every:
                timer.schedule(deadline: start + delay, repeating: delay, leeway: leeway)
            case .throttle, .after, .debounce:
                timer.schedule(deadline: start + delay, leeway: leeway)
            }
            timer.setEventHandler(handler: eventHandler)
            timer.resume()
            cancelTimer = { timer.cancel() }
        }
        active[handle] = Entry(cancel: cancelTimer, key: key)
        if let key { keyed[key] = handle }
        return .scheduled(.string(handle))
    }

    func cancel(_ value: Value) {
        guard let handle = value.asString, let entry = active.removeValue(forKey: handle) else { return }
        if let key = entry.key { keyed.removeValue(forKey: key) }
        entry.cancel()
    }

    func cancelAll() {
        for entry in active.values { entry.cancel() }
        active.removeAll()
        keyed.removeAll()
    }
}

extension LoomTimerTarget {
    func storeLocally(_ value: Value, in locals: inout [Value]) {
        switch self {
        case .bind: locals.append(value)
        case let .local(index) where locals.indices.contains(Int(index)): locals[Int(index)] = value
        default: break
        }
    }
}
