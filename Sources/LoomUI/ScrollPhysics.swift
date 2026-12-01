import CoreGraphics
import Foundation

public enum LoomScrollPhysics {
    public static var rubberBandCoefficient: CGFloat = 0.715
    public static var decelerationRate: CGFloat = 0.99673
    public static var restingFingerTimeout: Double = 0.06
    public static var velocityFloor: CGFloat = 0.02
    public static let settleTolerance: CGFloat = 0.5
    public static let bounceRate: CGFloat = 0.99
    static let maxSettleMs: CGFloat = 8000

    static var decayPerSecond: CGFloat { -log(decelerationRate) * 1000 }

    static func freeTravel(velocity v: CGFloat, vScale: CGFloat, ms: CGFloat) -> CGFloat {
        let r = decelerationRate
        return v * r * (1 - pow(r, ms)) / (1 - r) * vScale
    }

    static func freeDistance(velocity v: CGFloat, vScale: CGFloat) -> CGFloat {
        let r = decelerationRate
        return v * r / (1 - r) * vScale
    }

    static func stopMs(velocity v: CGFloat) -> CGFloat {
        guard abs(v) > velocityFloor else { return 0 }
        return log(velocityFloor / abs(v)) / log(decelerationRate)
    }

    static func crossingMs(velocity v: CGFloat, vScale: CGFloat, distance d: CGFloat) -> CGFloat? {
        let total = freeDistance(velocity: v, vScale: vScale)
        guard total != 0, d / total > 0, d / total < 1 else { return d == 0 ? 0 : nil }
        return log(1 - d / total) / log(decelerationRate)
    }

    static func spring(from x0: CGFloat, velocity v: CGFloat, ms: CGFloat) -> (offset: CGFloat, velocity: CGFloat) {
        let r = decelerationRate
        let k = pow(bounceRate, ms)
        let decay = pow(r, ms)
        let offset = k * (x0 + v * r * (1 - decay) / (1 - r))
        return (offset, v * decay * k)
    }

    static func springSettleMs(from x0: CGFloat, velocity v: CGFloat) -> CGFloat {
        var lo: CGFloat = 0
        var ms: CGFloat = 0
        while ms < maxSettleMs {
            let s = spring(from: x0, velocity: v, ms: ms)
            if abs(s.velocity) < velocityFloor, abs(s.offset) <= settleTolerance { break }
            lo = ms
            ms += 4
        }
        var hi = ms
        while hi - lo > 0.25 {
            let mid = (lo + hi) / 2
            let s = spring(from: x0, velocity: v, ms: mid)
            if abs(s.velocity) < velocityFloor, abs(s.offset) <= settleTolerance { hi = mid } else { lo = mid }
        }
        return hi
    }

    static func rubberBand(_ overscroll: CGFloat, dimension d: CGFloat, coefficient c: CGFloat = rubberBandCoefficient) -> CGFloat {
        guard d > 0, overscroll != 0 else { return 0 }
        let v = (1 - 1 / (abs(overscroll) * c / d + 1)) * d
        return overscroll < 0 ? -v : v
    }

    static func pixelRound(_ x: CGFloat, scale: CGFloat) -> CGFloat {
        guard abs(scale) >= .ulpOfOne else { return x }
        if scale == 1 { return x.rounded(.toNearestOrEven) }
        let f = x.rounded(.down)
        return f + ((x - f) * scale).rounded(.toNearestOrEven) / scale
    }
}

struct LoomScrollVelocityTracker {
    static let currentWeight: CGFloat = 0.2
    static let previousWeight: CGFloat = 0.8
    static let minPreviousSampleDt: TimeInterval = 0x1p-23
    static let minSampleDt: TimeInterval = 0.004

    struct Sample {
        var delta: CGPoint
        var dt: TimeInterval
        var velocity: CGPoint {
            guard dt > 0 else { return .zero }
            return CGPoint(x: delta.x / CGFloat(dt), y: delta.y / CGFloat(dt))
        }
    }

    private(set) var translation: CGPoint = .zero
    private(set) var lastTime: TimeInterval?
    private(set) var lastMoveTime: TimeInterval?
    private var unsampled: CGPoint = .zero
    private var current: Sample?
    private var previous: Sample?

    mutating func begin(at t: TimeInterval?) {
        translation = .zero
        lastTime = t
        lastMoveTime = nil
        unsampled = .zero
        current = nil
        previous = nil
    }

    mutating func move(by d: CGPoint, at t: TimeInterval) {
        translation.x += d.x
        translation.y += d.y
        unsampled.x += d.x
        unsampled.y += d.y
        if d != .zero { lastMoveTime = t }
        guard let last = lastTime else {
            lastTime = t
            unsampled = .zero
            return
        }
        let dt = t - last
        guard dt >= Self.minSampleDt else { return }
        previous = current
        current = Sample(delta: unsampled, dt: dt)
        unsampled = .zero
        lastTime = t
    }

    var velocity: CGPoint {
        guard let c = current else { return .zero }
        let cv = c.velocity
        var v = CGPoint(x: Self.currentWeight * cv.x, y: Self.currentWeight * cv.y)
        if let p = previous, p.dt > Self.minPreviousSampleDt {
            let pv = p.velocity
            v.x += Self.previousWeight * pv.x
            v.y += Self.previousWeight * pv.y
        }
        return v
    }
}

struct LoomScrollRelease {
    enum Outcome: Equatable {
        case decelerate(velocity: CGPoint, vScale: CGFloat)
        case stop
    }

    static let decelerateThresholdSquared: CGFloat = 0.0625
    static let previousWeight: CGFloat = 0.75
    static let latestWeight: CGFloat = 0.25
    static let recognizerVelocityScale: CGFloat = 0.001
    static let fastFlickThresholdSquared: CGFloat = 0.36
    static let streakBreakThresholdSquared: CGFloat = 0.0169
    static let streakTimeout: TimeInterval = 1.0
    static let streakDistanceScale: CGFloat = 240.0
    static let streakDistanceCap: CGFloat = 0.9
    static let multiplierCap: CGFloat = 16.0
    static let streakGrowthFloor = 3

    private(set) var latest: CGPoint = .zero
    private(set) var previous: CGPoint = .zero
    private(set) var streakCount = 0
    private(set) var multiplier: CGFloat = 1
    private(set) var startMultiplier: CGFloat = 1
    private var streakEndTime: TimeInterval?
    private var lastSignY: FloatingPointSign?

    mutating func beginGesture() {
        latest = .zero
        previous = .zero
        lastSignY = nil
    }

    mutating func beginTouchTracking(at t: TimeInterval) {
        previous = .zero
        if let end = streakEndTime, t > end + Self.streakTimeout {
            streakCount = 0
            multiplier = 1
        }
        startMultiplier = multiplier
    }

    mutating func resetStreakAfterDeceleration() {
        streakCount = 0
        multiplier = 1
    }

    mutating func note(recognizerVelocity: CGPoint, translation: CGPoint) {
        previous = latest
        latest = CGPoint(x: -recognizerVelocity.x * Self.recognizerVelocityScale,
                         y: -recognizerVelocity.y * Self.recognizerVelocityScale)
        if latest.y != 0 {
            let sign = latest.y.sign
            let reversed = lastSignY.map { $0 != sign } ?? false
            let magnitudeSquared = latest.x * latest.x + latest.y * latest.y
            if reversed || magnitudeSquared < Self.streakBreakThresholdSquared {
                streakCount = 0
                multiplier = 1
            }
            lastSignY = sign
        }
        if streakCount >= Self.streakGrowthFloor {
            let squared = Float(translation.x * translation.x + translation.y * translation.y)
            let distance = CGFloat(squared.squareRoot())
            let steps = 1 + CGFloat(streakCount - Self.streakGrowthFloor) / 2
            let term = steps * Swift.min(distance / Self.streakDistanceScale, Self.streakDistanceCap)
            multiplier = Swift.min(startMultiplier + term, Self.multiplierCap)
        }
    }

    mutating func release(recognizerVelocity: CGPoint, at t: TimeInterval) -> Outcome {
        if recognizerVelocity == .zero {
            latest = .zero
        }
        let magnitudeSquared = latest.x * latest.x + latest.y * latest.y
        guard magnitudeSquared >= Self.decelerateThresholdSquared else {
            latest = .zero
            previous = .zero
            streakCount = 0
            multiplier = 1
            return .stop
        }
        if magnitudeSquared < Self.fastFlickThresholdSquared {
            streakCount = 0
            multiplier = 1
        } else {
            streakCount += 1
            streakEndTime = t
        }
        if previous != .zero {
            latest = CGPoint(x: Self.previousWeight * previous.x + Self.latestWeight * latest.x,
                             y: Self.previousWeight * previous.y + Self.latestWeight * latest.y)
        }
        return .decelerate(velocity: latest, vScale: multiplier)
    }
}
