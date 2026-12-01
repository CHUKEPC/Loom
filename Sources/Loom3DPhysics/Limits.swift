import Foundation

public struct P3Limits: Equatable {
    public var maxBodies: Int
    public var maxJoints: Int
    public var maxTriangles: Int
    public var maxHullPoints: Int
    public var maxExtent: Float
    public var maxRestitution: Float
    public var maxEventsPerStep: Int
    public var stepBudgetMs: Double
    public var watchdogSteps: Int

    public static let untrusted = P3Limits(maxBodies: 200, maxJoints: 100, maxTriangles: 2000, maxHullPoints: 32, maxExtent: 100, maxRestitution: 1, maxEventsPerStep: 16, stepBudgetMs: 2, watchdogSteps: 60)
    public static let user = P3Limits(maxBodies: 1000, maxJoints: 1000, maxTriangles: 20000, maxHullPoints: 64, maxExtent: 1000, maxRestitution: 1.5, maxEventsPerStep: 64, stepBudgetMs: 4, watchdogSteps: 60)
    public static let app = P3Limits(maxBodies: 16000, maxJoints: 8000, maxTriangles: 200_000, maxHullPoints: 64, maxExtent: 10000, maxRestitution: 1.5, maxEventsPerStep: 256, stepBudgetMs: 8, watchdogSteps: 60)
}

public struct P3Watchdog {
    public var enabled = true
    public private(set) var overBudget = 0
    public private(set) var paused = false
    public var clock: (() -> Double)?

    public init() {}

    mutating func record(_ ms: Double, budget: Double, steps: Int) {
        let measured = clock?() ?? ms
        if measured > budget {
            overBudget += 1
        } else {
            overBudget = 0
        }
        if overBudget >= steps { paused = true }
    }

    public mutating func resume() {
        paused = false
        overBudget = 0
    }
}
