import Foundation
import Loom2DAtomics

final class P3WorkerPool {
    static let shared = P3WorkerPool(maxWorkers: max(1, min(6, ProcessInfo.processInfo.activeProcessorCount / 2)))

    let maxWorkers: Int
    private let lock = NSLock()
    private var wake: [DispatchSemaphore] = []
    private var threads: [Thread] = []
    private var job: ((Int) -> Void)?
    private let exited = UnsafeMutablePointer<Int32>.allocate(capacity: 1)

    init(maxWorkers: Int) {
        self.maxWorkers = maxWorkers
        exited.initialize(to: 0)
    }

    private func startIfNeeded() {
        guard threads.isEmpty, maxWorkers > 1 else { return }
        for i in 1..<maxWorkers {
            let semaphore = DispatchSemaphore(value: 0)
            wake.append(semaphore)
            let thread = Thread { [unowned self] in
                while true {
                    semaphore.wait()
                    self.job?(i)
                    l2d_fetch_add(self.exited, 1)
                }
            }
            thread.name = "Loom3DPhysics worker \(i)"
            thread.qualityOfService = .userInteractive
            thread.stackSize = 1 << 20
            threads.append(thread)
            thread.start()
        }
    }

    func run(workers requested: Int, _ body: (Int) -> Void) {
        let workers = min(requested, maxWorkers)
        if workers <= 1 {
            body(0)
            return
        }
        lock.lock()
        defer { lock.unlock() }
        startIfNeeded()
        withoutActuallyEscaping(body) { b in
            job = b
            l2d_store(exited, 0)
            for i in 1..<workers { wake[i - 1].signal() }
            b(0)
            var spins = 0
            while l2d_load(exited) < Int32(workers - 1) {
                spins += 1
                if spins < 256 { l2d_pause() } else { sched_yield() }
            }
            job = nil
        }
    }
}

struct P3StageSync {
    let claim: UnsafeMutablePointer<Int32>
    let done: UnsafeMutablePointer<Int32>
}

struct P3StageRunner {
    let sync: P3StageSync
    let worker: Int
    let workers: Int
    var index = 0

    @inline(__always) mutating func parallel(_ n: Int, block: Int, _ work: (Int, Int) -> Void) {
        if workers == 1 {
            if n > 0 { work(0, n) }
            return
        }
        let s = index
        index += 1
        let blocks = (n + block - 1) / block
        while true {
            let b = Int(l2d_fetch_add(sync.claim + s, 1))
            if b >= blocks { break }
            work(b * block, min(n, (b + 1) * block))
        }
        barrier(s)
    }

    @inline(__always) mutating func serial(_ work: () -> Void) {
        if workers == 1 {
            work()
            return
        }
        let s = index
        index += 1
        if worker == 0 { work() }
        barrier(s)
    }

    @inline(__always) func barrier(_ s: Int) {
        l2d_fetch_add(sync.done + s, 1)
        var spins = 0
        let target = Int32(workers)
        while l2d_load(sync.done + s) < target {
            spins += 1
            if spins < 256 { l2d_pause() } else { sched_yield() }
        }
    }
}
