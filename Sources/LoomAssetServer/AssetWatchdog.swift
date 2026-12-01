import Foundation

final class LoomAssetWatchdog {
    private let lock = NSLock()
    private let timer: DispatchSourceTimer
    private let terminate: () -> Void
    private var active: [Int: DispatchTime] = [:]
    private var nextID = 0
    private var armed: DispatchTime?

    init(queue: DispatchQueue, terminate: @escaping () -> Void) {
        self.terminate = terminate
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.fire() }
        timer.resume()
    }

    deinit { timer.cancel() }

    var pending: Int {
        lock.lock()
        defer { lock.unlock() }
        return active.count
    }

    func begin(until deadline: DispatchTime) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let id = nextID
        nextID &+= 1
        active[id] = deadline
        if armed.map({ deadline < $0 }) ?? true {
            armed = deadline
            timer.schedule(deadline: deadline)
        }
        return id
    }

    func end(_ id: Int) {
        lock.lock()
        active.removeValue(forKey: id)
        lock.unlock()
    }

    private func fire() {
        lock.lock()
        let now = DispatchTime.now()
        guard !active.values.contains(where: { $0 <= now }) else {
            lock.unlock()
            terminate()
            return
        }
        armed = active.values.min()
        if let armed { timer.schedule(deadline: armed) }
        lock.unlock()
    }
}
