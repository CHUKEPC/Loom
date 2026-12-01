import Foundation

public struct LoomFixedClock: Equatable {
    public static let subticks: Int64 = 240
    public static let maxFrameSeconds = 0.1
    public static let maxTimeScale = 8.0

    public private(set) var hz: Int
    public var maxSteps: Int {
        didSet { maxSteps = max(1, maxSteps) }
    }
    public var paused = false
    public private(set) var timeScale: Double = 1
    public private(set) var pending: Int64 = 0
    public private(set) var steps: Int64 = 0
    public private(set) var dropped: Int64 = 0
    var carry: Double = 0

    public init(hz: Int = 120, maxSteps: Int = 4) {
        self.hz = max(1, min(1000, hz))
        self.maxSteps = max(1, maxSteps)
    }

    public var dt: Double { 1 / Double(hz) }
    public var time: Double { Double(steps) / Double(hz) }
    public var alpha: Float { Float(Double(pending) / Double(Self.subticks)) }

    public mutating func setHz(_ value: Int) {
        let h = max(1, min(1000, value))
        guard h != hz else { return }
        hz = h
        pending = 0
        carry = 0
    }

    public mutating func setTimeScale(_ value: Double) {
        timeScale = value.isFinite ? max(0, min(Self.maxTimeScale, value)) : 1
    }

    public mutating func reset() {
        pending = 0
        carry = 0
        steps = 0
        dropped = 0
    }

    public mutating func advance(_ frameSeconds: Double) -> Int {
        guard !paused, frameSeconds.isFinite, frameSeconds > 0, timeScale > 0 else { return 0 }
        let raw = min(frameSeconds, Self.maxFrameSeconds) * timeScale * Double(hz) * Double(Self.subticks) + carry
        let nearest = raw.rounded()
        let whole: Double
        if abs(raw - nearest) < 1e-6 {
            whole = nearest
            carry = 0
        } else {
            whole = raw.rounded(.down)
            carry = raw - whole
        }
        pending += Int64(whole)
        var n = Int(pending / Self.subticks)
        pending -= Int64(n) * Self.subticks
        if n > maxSteps {
            dropped += Int64(n - maxSteps)
            n = maxSteps
        }
        steps += Int64(n)
        return n
    }

    public static func ticksEvery(hz: Int, tickHz: Double) -> Int {
        guard tickHz.isFinite, tickHz > 0 else { return Int.max }
        return max(1, Int(exactly: (Double(max(1, hz)) / tickHz).rounded(.up)) ?? Int.max)
    }
}
