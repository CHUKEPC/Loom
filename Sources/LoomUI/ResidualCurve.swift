import QuartzCore

enum LoomResidualCurve {
    static func progress(_ a: CAAnimation, elapsed: Double) -> Double {
        let speed = a.speed == 0 ? 1 : Double(a.speed)
        let t = max(0, elapsed * speed)
        if let s = a as? CASpringAnimation { return t >= s.duration ? 1 : spring(s, t) }
        guard let b = a as? CABasicAnimation, b.duration > 0 else { return 1 }
        let x = min(max(t / b.duration, 0), 1)
        guard let f = b.timingFunction else { return x }
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        f.getControlPoint(at: 1, values: &c1)
        f.getControlPoint(at: 2, values: &c2)
        return min(max(bezier(x, Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1])), 0), 1)
    }

    static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func curve(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if curve(mid, x1, x2) < x { lo = mid } else { hi = mid }
        }
        return curve((lo + hi) / 2, y1, y2)
    }

    static func spring(_ s: CASpringAnimation, _ t: Double) -> Double {
        let m = Double(s.mass), k = Double(s.stiffness), c = Double(s.damping), v0 = Double(s.initialVelocity)
        guard m > 0, k > 0 else { return 1 }
        let w0 = (k / m).squareRoot()
        let zeta = c / (2 * (k * m).squareRoot())
        let x: Double
        if zeta < 1 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            x = exp(-zeta * w0 * t) * (cos(wd * t) + (zeta * w0 - v0) / wd * sin(wd * t))
        } else {
            x = exp(-w0 * t) * (1 + (w0 - v0) * t)
        }
        return 1 - x
    }
}
