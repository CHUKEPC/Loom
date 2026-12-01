import AppKit

public enum LoomFrameRateMode: Equatable {
    case auto
    case native
    case fixed(Double)

    init?(setting: String?) {
        guard let setting = setting?.lowercased() else { return nil }
        switch setting {
        case "auto": self = .auto
        case "native", "max": self = .native
        default:
            guard let rate = Double(setting), rate > 0 else { return nil }
            self = rate >= 120 ? .native : .fixed(rate)
        }
    }

    func divisor(top: Double) -> Int? {
        switch self {
        case .auto: return nil
        case .native: return 1
        case .fixed(let rate): return min(LoomFramePacer.lowest, max(1, Int((top / rate).rounded())))
        }
    }
}

public struct LoomFrameSample {
    public let timestamp: CFTimeInterval
    public let target: CFTimeInterval
    public let start: CFTimeInterval
    public let end: CFTimeInterval
    public let nativeRate: Double
    public let divisor: Int
}

struct LoomFramePacer {
    enum Reason {
        case none
        case projected
        case hot
        case late
        case probe
    }

    static let lowest = 5
    static let lateWindow = 64
    static let lateFrames = 32
    static let lateShare = 8
    static let missedGap: CFTimeInterval = 1.5
    static let hotLoad = 0.8
    static let hotWindow: UInt64 = 0xFFFF_FFFF
    static let hotFrames = 4
    static let warmup: CFTimeInterval = 0.125
    static let warmupFrames = 4
    static let levelGain = 0.3
    static let trendGain = 0.1
    static let peakDecay = 0.9
    static let outlier = 2.0
    static let jump = 0.25
    static let longestFrame: CFTimeInterval = 0.25
    static let horizon: CFTimeInterval = 0.15
    static let headroomMargin = 0.18
    static let projectionFloor = 0.5
    static let projectedFrames = 4
    static let dwell: CFTimeInterval = 1
    static let descent: CFTimeInterval = 0.25
    static let recoverySeconds: CFTimeInterval = 2
    static let longestRecovery: CFTimeInterval = 8
    static let relapse: CFTimeInterval = 4
    static let recoveryFrames = 30
    static let recoveryLoad = 0.55
    static let recoveryWarmShare = 10
    static let probeFrames = 16
    static let staleHistory: CFTimeInterval = 1

    private(set) var divisor = 1
    private(set) var transitions = 0
    private(set) var reason = Reason.none
    private(set) var recoveryDelay = LoomFramePacer.recoverySeconds
    private(set) var level: CFTimeInterval = 0
    private(set) var trend: CFTimeInterval = 0
    private(set) var peak: CFTimeInterval = 0
    private var late: UInt64 = 0
    private var hot: UInt64 = 0
    private var observed = 0
    private var projectedRun = 0
    private var last: CFTimeInterval = 0
    private var changedAt = -CFTimeInterval.infinity
    private var steppedUp = false
    private var warmSince: CFTimeInterval = 0
    private var recoverySince: CFTimeInterval = 0
    private var recoveryCount = 0
    private var recoveryWarm = 0
    private var probe = 0

    var halved: Bool { divisor > 1 }
    var lateFrames: Int { late.nonzeroBitCount }
    var hotFrames: Int { (hot & LoomFramePacer.hotWindow).nonzeroBitCount }
    var observedFrames: Int { observed }
    var probing: Bool { probe > 0 }

    mutating func resume(at now: CFTimeInterval) {
        if now - last > LoomFramePacer.staleHistory { forget() }
        last = 0
    }

    mutating func frame(timestamp: CFTimeInterval, period: CFTimeInterval, end: CFTimeInterval, work: CFTimeInterval, nativePeriod: CFTimeInterval) -> Bool {
        let gap = last > 0 ? timestamp - last : 0
        last = timestamp
        let missed = gap > period * LoomFramePacer.missedGap
        let isLate = missed || work > period || end > timestamp + period
        let isHot = work > period * LoomFramePacer.hotLoad
        late = late << 1 | (isLate ? 1 : 0)
        hot = hot << 1 | (isHot ? 1 : 0)
        if observed == 0 { warmSince = timestamp }
        if observed < LoomFramePacer.lateWindow { observed += 1 }
        let y = min(work, period * LoomFramePacer.outlier)
        let sample = min(work, LoomFramePacer.longestFrame)
        if observed == 1, level == 0 {
            level = y
            trend = 0
            peak = sample
        } else if abs(y - level - trend) > period * LoomFramePacer.jump {
            level = y
            trend = 0
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        } else {
            let previous = level
            level = previous + trend + LoomFramePacer.levelGain * (y - previous - trend)
            trend += LoomFramePacer.trendGain * (level - previous - trend)
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        }
        if probe > 0 {
            probe -= 1
            if isLate || isHot { return step(to: divisor + 1, at: timestamp, .probe) }
        }
        let floor = period * LoomFramePacer.projectionFloor
        let projected = level + max(0, trend) * (LoomFramePacer.horizon / period)
        let short = projected > period * (1 - LoomFramePacer.headroomMargin)
        projectedRun = short && level > floor && work > floor ? projectedRun + 1 : 0
        let warm = observed >= LoomFramePacer.warmupFrames && timestamp - warmSince >= LoomFramePacer.warmup
        let wait = steppedUp ? LoomFramePacer.dwell : LoomFramePacer.descent
        if divisor < LoomFramePacer.lowest, warm, timestamp - changedAt >= wait {
            let lateShare = observed >= LoomFramePacer.lateFrames && lateFrames * LoomFramePacer.lateShare >= observed
            let why: Reason? = projectedRun >= LoomFramePacer.projectedFrames ? .projected
                : hotFrames >= LoomFramePacer.hotFrames ? .hot
                : lateShare ? .late : nil
            if let why { return step(to: fitting(peak, nativePeriod: nativePeriod), at: timestamp, why) }
        }
        return divisor > 1 ? recover(timestamp: timestamp, missed: missed, work: work, nativePeriod: nativePeriod) : false
    }

    func fitting(_ demand: CFTimeInterval, nativePeriod: CFTimeInterval) -> Int {
        var k = divisor + 1
        while k < LoomFramePacer.lowest, demand > Double(k) * nativePeriod * (1 - LoomFramePacer.headroomMargin) { k += 1 }
        return k
    }

    private mutating func recover(timestamp: CFTimeInterval, missed: Bool, work: CFTimeInterval, nativePeriod: CFTimeInterval) -> Bool {
        let budget = Double(divisor - 1) * nativePeriod
        if missed || work > budget {
            restartRecovery(at: timestamp)
            return false
        }
        recoveryCount += 1
        if work > budget * LoomFramePacer.recoveryLoad { recoveryWarm += 1 }
        guard timestamp - recoverySince >= recoveryDelay, timestamp - changedAt >= LoomFramePacer.dwell,
              recoveryCount >= LoomFramePacer.recoveryFrames else { return false }
        guard recoveryWarm * LoomFramePacer.recoveryWarmShare <= recoveryCount else {
            restartRecovery(at: timestamp)
            return false
        }
        divisor -= 1
        transitions += 1
        reason = .none
        changedAt = timestamp
        steppedUp = true
        forget()
        last = 0
        probe = LoomFramePacer.probeFrames
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func step(to target: Int, at timestamp: CFTimeInterval, _ why: Reason) -> Bool {
        if steppedUp {
            let relapsed = timestamp - changedAt < LoomFramePacer.relapse
            recoveryDelay = relapsed ? min(LoomFramePacer.longestRecovery, recoveryDelay * 2) : LoomFramePacer.recoverySeconds
        }
        divisor = min(LoomFramePacer.lowest, max(divisor + 1, target))
        transitions += 1
        reason = why
        changedAt = timestamp
        steppedUp = false
        probe = 0
        late = 0
        hot = 0
        observed = 0
        trend = 0
        projectedRun = 0
        last = 0
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func forget() {
        late = 0
        hot = 0
        observed = 0
        level = 0
        trend = 0
        peak = 0
        projectedRun = 0
    }

    private mutating func restartRecovery(at timestamp: CFTimeInterval) {
        recoverySince = timestamp
        recoveryCount = 0
        recoveryWarm = 0
    }
}

enum LoomFramePacing {
    static let topRate: Float = 120
    static let pacedScreenRate: Float = 80

    static var mode: LoomFrameRateMode = LoomFrameRateMode(setting: ProcessInfo.processInfo.environment["LOOM_FRAME_RATE"]) ?? .auto {
        didSet { if mode != oldValue { generation &+= 1 } }
    }

    static var systemCapped = false {
        didSet { if systemCapped != oldValue { generation &+= 1 } }
    }

    private(set) static var generation = 0
    static var probe: ((LoomFrameSample) -> Void)?
    private static var observers: [NSObjectProtocol] = []

    static func observeSystem() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in readSystem() })
        if #available(macOS 12.0, *) {
            observers.append(center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in readSystem() })
        }
        readSystem()
    }

    static func readSystem() {
        let info = ProcessInfo.processInfo
        let hot = info.thermalState == .serious || info.thermalState == .critical
        systemCapped = hot || info.loomLowPowerMode
    }
}
