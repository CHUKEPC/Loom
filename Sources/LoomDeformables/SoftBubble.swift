import Foundation
import simd

public typealias P2BubbleVector = SIMD2<Float>

public struct P2BubbleShape: Equatable {
    public var strain: P2BubbleVector
    public var scale: Float

    public init(strain: P2BubbleVector = .zero, scale: Float = 1) {
        self.strain = strain
        self.scale = scale
    }

    public var diagonal: P2BubbleVector {
        let mean = sqrt(1 + lengthSquared(strain))
        return P2BubbleVector(mean + strain.x, mean - strain.x)
    }

    public var stretch: Float {
        sqrt(1 + lengthSquared(strain)) + length(strain)
    }
}

public struct P2BubbleObstacle {
    public let center: P2BubbleVector
    public let halfSize: P2BubbleVector
    public let radius: Float
    let interior: P2BubbleVector

    public init(center: P2BubbleVector, halfSize: P2BubbleVector, radius: Float) {
        self.center = center
        self.halfSize = halfSize
        self.radius = min(max(radius, 0), min(halfSize.x, halfSize.y))
        interior = halfSize - self.radius
    }

    public func distance(to point: P2BubbleVector) -> Float {
        let side = (point - center).absolute - interior
        return length(simd_max(side, .zero)) + min(0, max(side.x, side.y)) - radius
    }

    fileprivate func gapContact(at point: P2BubbleVector) -> (clearance: Float, normal: P2BubbleVector)? {
        let delta = point - center
        let outside = simd_max(delta.absolute - interior, .zero)
        let distance = length(outside)
        guard distance > radius else { return nil }
        let signs = P2BubbleVector(delta.x < 0 ? -1 : 1, delta.y < 0 ? -1 : 1)
        return (distance - radius, outside * signs / distance)
    }
}

public struct P2SoftBubble {
    public var target: P2BubbleVector
    public var radius: Float
    public var isHeld: Bool
    public private(set) var center: P2BubbleVector
    public private(set) var shape = P2BubbleShape()
    public private(set) var velocity = P2BubbleVector.zero
    public private(set) var previousCenter: P2BubbleVector
    public private(set) var previousShape = P2BubbleShape()
    private var strainVelocity = P2BubbleVector.zero
    private var scaleVelocity: Float = 0
    private var diagonal = P2BubbleVector(repeating: 1)
    private var mean: Float = 1
    fileprivate var pushIntent = P2BubbleVector.zero

    public init(center: P2BubbleVector, radius: Float, isHeld: Bool) {
        self.center = center
        previousCenter = center
        target = center
        self.radius = radius
        self.isHeld = isHeld
    }

    public func sample(_ fraction: Float) -> (center: P2BubbleVector, shape: P2BubbleShape) {
        (previousCenter + (center - previousCenter) * fraction,
         P2BubbleShape(strain: previousShape.strain + (shape.strain - previousShape.strain) * fraction,
                       scale: previousShape.scale + (shape.scale - previousShape.scale) * fraction))
    }

    fileprivate mutating func predict(reduceMotion: Bool) {
        previousCenter = center
        previousShape = shape
        pushIntent = .zero
        let frequency: Float = isHeld ? 82 : 24 * sqrt(min(1, shape.scale))
        let damping: Float = reduceMotion || isHeld ? 2 : 1.65
        velocity = Self.spring(velocity, offset: target - center, frequency: frequency, damping: damping)
        let speedSquared = lengthSquared(velocity)
        if speedSquared > 1_200 * 1_200 { velocity *= 1_200 / sqrt(speedSquared) }
        center += velocity * SoftStep.interval
        if reduceMotion {
            setStrain(shape.strain * 0.86)
            shape.scale += (1 - shape.scale) * 0.08
        } else {
            strainVelocity = Self.spring(strainVelocity, offset: -shape.strain, frequency: 36, damping: 1.45)
            setStrain(shape.strain + strainVelocity * SoftStep.interval)
            scaleVelocity = SoftStep.relaxScale(shape.scale, velocity: scaleVelocity, frequency: 34, damping: 1.5)
            shape.scale += scaleVelocity * SoftStep.interval
        }
    }

    fileprivate mutating func finish() {
        velocity = (center - previousCenter) / SoftStep.interval
        strainVelocity = (shape.strain - previousShape.strain) / SoftStep.interval
    }

    private static func spring(_ velocity: P2BubbleVector, offset: P2BubbleVector, frequency: Float, damping: Float) -> P2BubbleVector {
        let speed = frequency * SoftStep.interval
        return (velocity + offset * (frequency * speed)) / (1 + damping * speed + speed * speed)
    }

    fileprivate static func minimumAxisScale(isHeld: Bool) -> Float {
        1 / sqrt(isHeld ? 1.4 : 1.6)
    }

    private static func maximumStrain(isHeld: Bool) -> Float {
        let minor = minimumAxisScale(isHeld: isHeld)
        return (1 / minor - minor) * 0.5
    }

    private mutating func setStrain(_ strain: P2BubbleVector) {
        let limit = Self.maximumStrain(isHeld: isHeld)
        let squared = lengthSquared(strain)
        shape.strain = squared > limit * limit ? strain * (limit / sqrt(squared)) : strain
        mean = sqrt(1 + lengthSquared(shape.strain))
        diagonal = P2BubbleVector(mean + shape.strain.x, mean - shape.strain.x)
    }

    fileprivate var compressedRadius: Float { radius * shape.scale }

    fileprivate mutating func fitGap(axis: P2BubbleVector, strain: Float, scale: Float, offset: Float) {
        setStrain(-strain * P2BubbleVector(axis.x * axis.x - axis.y * axis.y, 2 * axis.x * axis.y))
        center += axis * offset
        if scale < shape.scale {
            shape.scale = scale
            scaleVelocity = 0
        }
    }

    fileprivate var extent: P2BubbleVector {
        let shear = shape.strain.y
        return P2BubbleVector(sqrt(diagonal.x * diagonal.x + shear * shear), sqrt(diagonal.y * diagonal.y + shear * shear)) * compressedRadius
    }

    fileprivate mutating func contain(in bounds: (lower: P2BubbleVector, upper: P2BubbleVector)) {
        let axisRadius = extent / shape.scale
        let space = simd_min(center - bounds.lower, bounds.upper - center) + 1
        let fit = space / axisRadius
        let capacity = (bounds.upper - bounds.lower) * 0.5 / axisRadius
        let scale = min(shape.scale, capacity.x, capacity.y, max(0.55, min(fit.x, fit.y)))
        if scale < shape.scale {
            shape.scale = scale
            scaleVelocity = 0
        }
        let inset = axisRadius * scale
        center = simd_min(simd_max(center, bounds.lower + inset), bounds.upper - inset)
    }

    fileprivate func support(_ direction: P2BubbleVector) -> (arm: P2BubbleVector, gradient: P2BubbleVector, distance: Float) {
        let shear = shape.strain.y
        let mapped = direction * diagonal + P2BubbleVector(direction.y, direction.x) * shear
        let norm = length(mapped)
        let unit = mapped / norm
        let arm = (unit * diagonal + P2BubbleVector(unit.y, unit.x) * shear) * compressedRadius
        let gradient = shape.strain * (dot(direction, unit) / mean) +
            P2BubbleVector(direction.x * unit.x - direction.y * unit.y, direction.y * unit.x + direction.x * unit.y)
        return (arm, gradient, norm * compressedRadius)
    }

    fileprivate func curvature(at supportDistance: Float) -> Float {
        let ratio = compressedRadius / supportDistance
        return compressedRadius * ratio * ratio * ratio
    }

    fileprivate var inverseMass: Float { isHeld ? 0.55 : 1 }
    fileprivate var shapeWeight: Float { isHeld ? 0.42 : 0.6 }

    fileprivate mutating func push(_ normal: P2BubbleVector, gradient: P2BubbleVector, amount: Float) {
        center += normal * (amount * inverseMass)
        setStrain(shape.strain - gradient * (amount * shapeWeight / compressedRadius))
    }
}

public struct P2SoftBubbleWorld {
    public static let interval: Float = SoftStep.interval
    private static let skin: Float = 0.16
    private static let minimumGapMinorRadius: Float = 3
    private typealias GapContact = (clearance: Float, normal: P2BubbleVector)
    private typealias GapFit = (axis: P2BubbleVector, strain: Float, scale: Float, offset: Float)

    public var bodies: [P2SoftBubble] = []
    public var obstacles: [P2BubbleObstacle] = []

    public init() {}

    public mutating func step(reduceMotion: Bool, freeBounds: (lower: P2BubbleVector, upper: P2BubbleVector)? = nil, returningBody: Int? = nil,
                              onImpact: ((Int, Int, Float) -> Void)? = nil) {
        for i in bodies.indices { bodies[i].predict(reduceMotion: reduceMotion) }
        var contacts: [GapContact] = []
        for iteration in 0..<(freeBounds == nil ? 3 : 5) {
            for i in bodies.indices {
                var body = bodies[i]
                var extent = body.extent
                for j in (i + 1)..<bodies.count {
                    let delta = body.center - bodies[j].center
                    guard Self.overlaps(delta, extent + bodies[j].extent) else { continue }
                    var other = bodies[j]
                    if Self.separate(&body, from: &other, delta: delta) {
                        bodies[j] = other
                        extent = body.extent
                    }
                }
                if obstacles.count > 1 {
                    fitGap(&body, contacts: &contacts)
                    extent = body.extent
                }
                for j in obstacles.indices {
                    let obstacle = obstacles[j]
                    guard Self.overlaps(body.center - obstacle.center, obstacle.halfSize + extent) else { continue }
                    let speed = Self.separate(&body, from: obstacle)
                    if speed > 0 {
                        if iteration == 0 { onImpact?(i, j, speed) }
                        extent = body.extent
                    }
                }
                if let freeBounds, !body.isHeld, i != returningBody {
                    body.contain(in: freeBounds)
                }
                bodies[i] = body
            }
        }
        for i in bodies.indices { bodies[i].finish() }
    }

    private func fitGap(_ body: inout P2SoftBubble, contacts: inout [GapContact]) {
        let minimumAxis = P2SoftBubble.minimumAxisScale(isHeld: body.isHeld)
        let reach = body.radius / minimumAxis
        var gap = gapFit(for: body, at: body.center, minimumAxis: minimumAxis, reach: reach, lead: 0, contacts: &contacts)
        let motion = body.isHeld ? body.target - body.center : body.pushIntent + (body.center - body.previousCenter)
        let distance = length(motion)
        if !contacts.isEmpty, distance > 0.1 {
            let direction = motion / distance
            let lead = body.isHeld ? min(reach, distance) : reach
            let probe = body.center + direction * lead
            if let ahead = gapFit(for: body, at: probe, minimumAxis: minimumAxis, reach: reach, lead: lead, contacts: &contacts),
               ahead.scale < (gap?.scale ?? 1) {
                gap = ahead
            }
        }
        if let gap { body.fitGap(axis: gap.axis, strain: gap.strain, scale: gap.scale, offset: gap.offset) }
    }

    private func gapFit(for body: P2SoftBubble, at point: P2BubbleVector, minimumAxis: Float, reach: Float, lead: Float,
                        contacts: inout [GapContact]) -> GapFit? {
        contacts.removeAll(keepingCapacity: true)
        for obstacle in obstacles where Self.overlaps(point - obstacle.center, obstacle.halfSize + reach) {
            if let contact = obstacle.gapContact(at: point), contact.clearance < reach {
                contacts.append(contact)
            }
        }
        let radius = body.radius
        let approachAllowance = lead * 0.16
        var fit: GapFit?
        for i in contacts.indices {
            let first = contacts[i]
            for second in contacts[(i + 1)...] {
                let alignment = dot(first.normal, second.normal)
                guard alignment <= -0.5 else { continue }
                let halfWidth = (first.clearance + second.clearance) * 0.5 - Self.skin + approachAllowance
                guard halfWidth > 0, halfWidth < radius else { continue }
                let minorAxis = max(minimumAxis, halfWidth / radius)
                let normalProjectionSquared = (1 - alignment) * 0.5
                let support = radius * sqrt(normalProjectionSquared * minorAxis * minorAxis + (1 - normalProjectionSquared) / (minorAxis * minorAxis))
                let scale = halfWidth / support
                guard radius * scale * minorAxis >= Self.minimumGapMinorRadius, scale < (fit?.scale ?? 1) else { continue }
                let spareRoom = max(0, halfWidth - support * body.shape.scale)
                let imbalance = (second.clearance - first.clearance) * 0.5
                let offset = (imbalance - min(max(imbalance, -spareRoom), spareRoom)) / sqrt(normalProjectionSquared)
                fit = (normalize(first.normal - second.normal), (1 / minorAxis - minorAxis) * 0.5, scale, lead == 0 ? offset : 0)
            }
        }
        return fit
    }

    private static func overlaps(_ delta: P2BubbleVector, _ extent: P2BubbleVector) -> Bool {
        abs(delta.x) < extent.x + skin && abs(delta.y) < extent.y + skin
    }

    private static func separate(_ body: inout P2SoftBubble, from obstacle: P2BubbleObstacle) -> Float {
        let delta = body.center - obstacle.center
        let x = P2BubbleVector(delta.x < 0 ? -1 : 1, 0)
        let y = P2BubbleVector(0, delta.y < 0 ? -1 : 1)
        let corner = (x + y) * obstacle.interior
        let outside = simd_max(delta.absolute - obstacle.interior, .zero) * (x + y)
        let side = delta - corner
        let initial = lengthSquared(outside) > 0.0001 ? normalize(outside) : x
        var normal = initial
        var support = body.support(normal)
        var separation = dot(delta, normal) - dot(obstacle.interior, normal.absolute) - obstacle.radius - support.distance
        if separation >= skin { return 0 }
        for direction in [x, y] where direction != initial {
            let candidate = body.support(direction)
            let gap = dot(delta, direction) - dot(obstacle.interior, direction.absolute) - obstacle.radius - candidate.distance
            if gap >= skin { return 0 }
            if gap > separation {
                (normal, support, separation) = (direction, candidate, gap)
            }
        }
        for _ in 0..<3 {
            let tangent = leftPerp(normal)
            let slope = dot(side - support.arm, tangent)
            let curvature = separation + obstacle.radius + body.curvature(at: support.distance)
            let turn = max(-0.55, min(0.55, slope / max(curvature, 1)))
            if abs(turn) < 0.001 { break }
            let direction = normalize(normal + tangent * turn)
            let candidate = body.support(direction)
            let gap = dot(delta, direction) - dot(obstacle.interior, direction.absolute) - obstacle.radius - candidate.distance
            if gap >= skin { return 0 }
            if gap <= separation { break }
            (normal, support, separation) = (direction, candidate, gap)
        }
        let depth = skin - separation
        let amount = min(depth, body.compressedRadius * 0.42) / (body.inverseMass + body.shapeWeight * lengthSquared(support.gradient))
        let speed = max(0, -dot(body.velocity, normal))
        body.push(normal, gradient: support.gradient, amount: amount)
        return max(0.001, speed)
    }

    private static func separate(_ a: inout P2SoftBubble, from b: inout P2SoftBubble, delta: P2BubbleVector) -> Bool {
        var normal = lengthSquared(delta) > 0.0001 ? normalize(delta) : P2BubbleVector(1, 0)
        var first = a.support(normal)
        var second = b.support(normal)
        var gap = dot(delta, normal) - first.distance - second.distance
        guard gap < skin else { return false }
        let tangent = leftPerp(normal)
        let slope = dot(delta - first.arm - second.arm, tangent)
        let turn = max(-0.7, min(0.7, slope / max(first.distance + second.distance, 1)))
        if abs(turn) > 0.012 {
            let direction = normalize(normal + tangent * turn)
            let candidateA = a.support(direction)
            let candidateB = b.support(direction)
            let separation = dot(delta, direction) - candidateA.distance - candidateB.distance
            if separation >= skin { return false }
            if separation > gap {
                (normal, first, second, gap) = (direction, candidateA, candidateB, separation)
            }
        }
        let weight = a.inverseMass + b.inverseMass + a.shapeWeight * lengthSquared(first.gradient) + b.shapeWeight * lengthSquared(second.gradient)
        let amount = min(skin - gap, min(a.compressedRadius, b.compressedRadius) * 0.42) / weight
        if a.isHeld, dot(a.target - a.center, -normal) > 0 {
            b.pushIntent = a.target - a.center
        } else if b.isHeld, dot(b.target - b.center, normal) > 0 {
            a.pushIntent = b.target - b.center
        }
        a.push(normal, gradient: first.gradient, amount: amount)
        b.push(-normal, gradient: second.gradient, amount: amount)
        return true
    }
}

private extension P2BubbleVector {
    var absolute: P2BubbleVector { P2BubbleVector(abs(x), abs(y)) }
}

@inline(__always) private func dot(_ a: P2BubbleVector, _ b: P2BubbleVector) -> Float { a.x * b.x + a.y * b.y }
@inline(__always) private func lengthSquared(_ v: P2BubbleVector) -> Float { v.x * v.x + v.y * v.y }
@inline(__always) private func length(_ v: P2BubbleVector) -> Float { lengthSquared(v).squareRoot() }
@inline(__always) private func leftPerp(_ v: P2BubbleVector) -> P2BubbleVector { P2BubbleVector(-v.y, v.x) }
@inline(__always) private func normalize(_ v: P2BubbleVector) -> P2BubbleVector {
    let l = length(v)
    return l < 1e-12 ? .zero : v / l
}
