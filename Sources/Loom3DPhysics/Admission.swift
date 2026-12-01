import simd

let p3MaxMagnitude: Float = 1e12
let p3MaxShapes = 1 << 22
let p3MaxContacts = 1 << 22
let p3MaxGeometryRows = 1 << 24
let p3MaxWorkers = 64

@inline(__always) func p3Valid(_ x: Float) -> Bool { abs(x) <= p3MaxMagnitude }
@inline(__always) func p3Valid(_ v: V3) -> Bool { all(simd_abs(v) .<= V3(repeating: p3MaxMagnitude)) }
@inline(__always) func p3Valid(_ q: Quat) -> Bool { all(simd_abs(q.vector) .<= SIMD4(repeating: p3MaxMagnitude)) }

extension P3Limits {
    var validated: P3Limits {
        let cap = P3Limits.app
        var l = self
        l.maxBodies = min(max(l.maxBodies, 0), cap.maxBodies)
        l.maxJoints = min(max(l.maxJoints, 0), cap.maxJoints)
        l.maxTriangles = min(max(l.maxTriangles, 0), cap.maxTriangles)
        l.maxHullPoints = min(max(l.maxHullPoints, 0), cap.maxHullPoints)
        l.maxExtent = l.maxExtent > 0 && l.maxExtent <= cap.maxExtent ? l.maxExtent : cap.maxExtent
        l.maxRestitution = l.maxRestitution >= 0 && l.maxRestitution <= cap.maxRestitution ? l.maxRestitution : 1
        l.maxEventsPerStep = min(max(l.maxEventsPerStep, 0), cap.maxEventsPerStep)
        l.stepBudgetMs = l.stepBudgetMs.isFinite && l.stepBudgetMs > 0 ? min(l.stepBudgetMs, 1000) : cap.stepBudgetMs
        l.watchdogSteps = min(max(l.watchdogSteps, 1), 1 << 20)
        return l
    }
}

extension P3WorldDef {
    var validated: P3WorldDef {
        let base = P3WorldDef()
        var d = self
        func number(_ value: Float, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
            p3Valid(value) ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        if !p3Valid(d.gravity) { d.gravity = base.gravity }
        d.contactHertz = number(d.contactHertz, base.contactHertz, 0...1000)
        d.contactDampingRatio = number(d.contactDampingRatio, base.contactDampingRatio, 0...1000)
        d.jointHertz = number(d.jointHertz, base.jointHertz, 0...1000)
        d.jointDampingRatio = number(d.jointDampingRatio, base.jointDampingRatio, 0...1000)
        d.contactPushMaxVelocity = number(d.contactPushMaxVelocity, base.contactPushMaxVelocity, 0...1e6)
        d.restitutionThreshold = number(d.restitutionThreshold, base.restitutionThreshold, 0...1e6)
        d.maxLinearSpeed = number(d.maxLinearSpeed, base.maxLinearSpeed, 0...1e6)
        d.sleepThreshold = number(d.sleepThreshold, base.sleepThreshold, 0...1e6)
        d.timeToSleep = number(d.timeToSleep, base.timeToSleep, 0...1e6)
        d.workers = min(max(d.workers, 1), p3MaxWorkers)
        d.parallelSolveBundles = max(d.parallelSolveBundles, 1)
        d.limits = d.limits.validated
        return d
    }
}
