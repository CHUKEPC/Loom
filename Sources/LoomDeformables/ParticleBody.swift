import Foundation
import simd

public enum ParticleKind: String {
    case soft, rope, chain, cloth, fluid, particles
}

public struct ParticleEdge {
    public let a: Int
    public let b: Int
    public let length: Float
    public private(set) var intact = true

    mutating func tear() { intact = false }
}

public struct ParticleBody {
    public static let interval: Float = SoftStep.interval
    public static let maxParticles = 96
    public static let maxEdges = 512

    public let kind: ParticleKind
    public let radius: Float
    public let triangles: [SIMD3<Int>]
    public let restMeasure: Float
    public let is3D: Bool
    public private(set) var positions: [SIMD3<Float>]
    public private(set) var previous: [SIMD3<Float>]
    public private(set) var edges: [ParticleEdge]
    public private(set) var sleeping = false
    public private(set) var torn = 0
    public var gravityScale: Float = 1
    public var category: UInt32 = 1
    public var mask: UInt32 = .max

    private let rest: [SIMD3<Float>]
    private let weights: [Float]
    private let pressure: Float
    private let compressibility: Float
    private let minimumMeasure: Float
    private let stiffness: Float
    private let tearRatio: Float
    private let damping: Float
    private var velocities: [SIMD3<Float>]
    private var gradients: [SIMD3<Float>]
    private var density: [Float] = []
    private var neighbors: [SIMD2<Int>] = []
    private var quietSteps = 0
    private var grab: (index: Int, target: SIMD3<Float>)?

    public init(kind: ParticleKind, center: SIMD3<Float>, size: SIMD3<Float>, count: Int, is3D: Bool = false,
                pressure: Float = 1, compressibility: Float = 0.001, minimumMeasure: Float = 0.55,
                stiffness: Float = 0.6, tearRatio: Float = 0, damping: Float = 3,
                pinned: Bool = false, velocity: SIMD3<Float> = .zero, seed: UInt64 = 1) {
        self.kind = kind
        self.is3D = is3D
        self.pressure = pressure
        self.compressibility = compressibility
        self.minimumMeasure = minimumMeasure
        self.stiffness = stiffness
        self.tearRatio = tearRatio
        self.damping = damping
        let count = min(max(count, 4), Self.maxParticles)
        let half = simd_max(size * 0.5, SIMD3<Float>(repeating: 0.001))
        var vertices: [SIMD3<Float>] = []
        var faces: [SIMD3<Int>] = []
        var pins: Set<Int> = []
        var pairs: [SIMD2<Int>] = []
        var uniquePairs: Set<SIMD2<Int>> = []
        func connect(_ first: Int, _ second: Int) {
            let pair = SIMD2(min(first, second), max(first, second))
            if uniquePairs.insert(pair).inserted { pairs.append(pair) }
        }
        switch kind {
        case .soft where is3D:
            vertices = [SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0), SIMD3(0, -1, 0)]
            for i in 0..<4 {
                faces.append(SIMD3(i, (i + 1) % 4, 4))
                faces.append(SIMD3((i + 1) % 4, i, 5))
            }
            while vertices.count + faces.count * 3 / 2 <= count {
                var midpoints: [SIMD2<Int>: Int] = [:]
                func midpoint(_ a: Int, _ b: Int) -> Int {
                    let key = SIMD2(min(a, b), max(a, b))
                    if let index = midpoints[key] { return index }
                    let index = vertices.count
                    vertices.append(simd_normalize(vertices[a] + vertices[b]))
                    midpoints[key] = index
                    return index
                }
                var refined: [SIMD3<Int>] = []
                for f in faces {
                    let a = midpoint(f.x, f.y), b = midpoint(f.y, f.z), c = midpoint(f.z, f.x)
                    refined.append(contentsOf: [SIMD3(f.x, a, c), SIMD3(a, f.y, b), SIMD3(c, b, f.z), SIMD3(a, b, c)])
                }
                faces = refined
            }
            vertices = vertices.map { $0 * half }
            for f in faces { connect(f.x, f.y); connect(f.y, f.z); connect(f.z, f.x) }
            radius = min(half.x, half.y, half.z) * 0.07
        case .soft:
            for i in 0..<max(8, count) {
                let angle = 2 * Float.pi * Float(i) / Float(max(8, count))
                vertices.append(SIMD3(cos(angle) * half.x, sin(angle) * half.y, 0))
                connect(i, (i + 1) % max(8, count))
            }
            radius = min(half.x, half.y) * 0.04
        case .rope, .chain:
            for i in 0..<count {
                vertices.append(SIMD3((2 * Float(i) / Float(count - 1) - 1) * half.x, 0, 0))
                if i > 0 { connect(i - 1, i) }
                if kind == .chain && i > 1 { connect(i - 2, i) }
            }
            if pinned { pins.insert(0) }
            radius = min(half.y, half.x / Float(count))
        case .cloth:
            let columns = Int(Float(count).squareRoot())
            let rows = count / columns
            for row in 0..<rows {
                for col in 0..<columns {
                    let i = row * columns + col
                    let x = (2 * Float(col) / Float(columns - 1) - 1) * half.x
                    let y = (2 * Float(row) / Float(rows - 1) - 1) * half.y
                    vertices.append(SIMD3(x, is3D ? -y : y, 0))
                    if col > 0 { connect(i - 1, i) }
                    if row > 0 { connect(i - columns, i) }
                    if row > 0 && col > 0 {
                        connect(i - columns - 1, i)
                        connect(i - 1, i - columns)
                        faces.append(SIMD3(i - columns - 1, i - columns, i))
                        faces.append(SIMD3(i - columns - 1, i, i - 1))
                    }
                }
            }
            if pinned { pins = [0, columns - 1] }
            radius = min(half.x, half.y) / Float(max(columns, rows)) * 0.25
        case .fluid, .particles:
            let columns = Int(Float(count).squareRoot())
            let rows = (count + columns - 1) / columns
            let spacing = min(2 * half.x / Float(columns), 2 * half.y / Float(rows))
            var random = seed
            for i in 0..<count {
                random = random &* 6364136223846793005 &+ 1442695040888963407
                let jitter = Float(random >> 48) / 65535 - 0.5
                let x = Float(i % columns) - Float(columns - 1) * 0.5
                let y = Float(i / columns) - Float(rows - 1) * 0.5
                vertices.append(SIMD3(x + jitter * 0.18, y - jitter * 0.18, 0) * spacing)
            }
            radius = spacing * 0.36
        }
        triangles = faces
        rest = vertices
        positions = vertices.map { $0 + center }
        previous = positions
        weights = vertices.indices.map { pins.contains($0) ? 0 : 1 }
        velocities = weights.map { velocity * $0 }
        gradients = Array(repeating: .zero, count: vertices.count)
        edges = pairs.map { ParticleEdge(a: $0.x, b: $0.y, length: simd_distance(vertices[$0.x], vertices[$0.y])) }
        restMeasure = Self.measure(vertices, triangles: faces, is3D: is3D)
    }

    public var center: SIMD3<Float> { positions.reduce(.zero, +) / Float(positions.count) }
    public var bounds: (lower: SIMD3<Float>, upper: SIMD3<Float>) {
        var lower = positions[0], upper = lower
        for p in positions {
            lower = simd_min(lower, p)
            upper = simd_max(upper, p)
        }
        return (lower, upper)
    }

    public var measure: Float { Self.measure(positions, triangles: triangles, is3D: is3D) }

    static func measure(_ points: [SIMD3<Float>], triangles: [SIMD3<Int>], is3D: Bool) -> Float {
        let origin = points[0]
        if is3D {
            return triangles.reduce(Float(0)) { sum, face in
                sum + simd_dot(points[face.x] - origin, simd_cross(points[face.y] - origin, points[face.z] - origin)) / 6
            }
        }
        return points.indices.reduce(Float(0)) { sum, i in
            sum + simd_cross(points[i] - origin, points[(i + 1) % points.count] - origin).z * 0.5
        }
    }

    public func sample(_ index: Int, alpha: Float) -> SIMD3<Float> {
        previous[index] + (positions[index] - previous[index]) * alpha
    }

    public mutating func wake() {
        sleeping = false
        quietSteps = 0
    }

    public mutating func move(by delta: SIMD3<Float>) {
        for i in positions.indices {
            positions[i] += delta
            previous[i] += delta
        }
        wake()
    }

    public mutating func kick(_ velocity: SIMD3<Float>, replacing: Bool = false) {
        for i in velocities.indices where weights[i] > 0 {
            velocities[i] = (replacing ? .zero : velocities[i]) + velocity
        }
        wake()
    }

    public mutating func beginGrab(at point: SIMD3<Float>, reach: Float = .greatestFiniteMagnitude) -> SIMD3<Float>? {
        var distance = reach * reach
        var nearest: Int?
        for i in positions.indices where weights[i] > 0 {
            let d = simd_distance_squared(point, positions[i])
            if d < distance { (nearest, distance) = (i, d) }
        }
        guard let nearest else { return nil }
        grab = (nearest, positions[nearest])
        wake()
        return positions[nearest] - point
    }

    public mutating func updateGrab(_ point: SIMD3<Float>?) {
        if let point { grab?.target = point } else { grab = nil }
        wake()
    }

    public mutating func step(gravity: SIMD3<Float>, acceleration: (SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float> = { _, _ in .zero },
                              project: (SIMD3<Float>, SIMD3<Float>, Float) -> SIMD3<Float> = { point, _, _ in point }) {
        guard !sleeping else { return }
        let h = Self.interval
        torn = 0
        let attenuation = 1 / (1 + damping * h)
        for i in positions.indices { previous[i] = positions[i] }
        for i in positions.indices where weights[i] > 0 {
            let total = gravity * gravityScale + acceleration(positions[i], velocities[i])
            velocities[i] = velocities[i] * attenuation + total * h
            positions[i] += velocities[i] * h
        }
        var pressureLambda: Float = 0
        for iteration in 0..<3 {
            if let grab { positions[grab.index] += (grab.target - positions[grab.index]) * 0.22 }
            if kind == .fluid || kind == .particles {
                if iteration == 0 { solveParticles() }
            } else {
                solveEdges()
            }
            if kind == .soft {
                if !is3D { matchRing() }
                solvePressure(&pressureLambda)
            }
            for i in positions.indices where weights[i] > 0 {
                positions[i] = project(positions[i], previous[i], radius)
            }
        }
        if kind == .soft && (measure < restMeasure * 0.08 || tangled()) {
            positions = previous
        }
        var speedSquared: Float = 0
        for i in positions.indices where weights[i] > 0 {
            let delta = positions[i] - previous[i]
            velocities[i] = delta / h
            speedSquared = max(speedSquared, simd_length_squared(delta))
        }
        let tolerance = max(radius * 0.0005, 0.000015)
        quietSteps = speedSquared < tolerance * tolerance && grab == nil ? quietSteps + 1 : 0
        if quietSteps >= 96 {
            sleeping = true
            previous = positions
        }
    }

    private func tangled() -> Bool {
        let center = self.center
        if is3D {
            for face in triangles {
                let u = positions[face.x] - center, v = positions[face.y] - center, w = positions[face.z] - center
                if simd_dot(u, simd_cross(v, w)) < 0 { return true }
            }
        } else {
            for i in positions.indices {
                let u = positions[i] - center, v = positions[(i + 1) % positions.count] - center
                if simd_cross(u, v).z < 0 { return true }
            }
        }
        return false
    }

    private mutating func solveEdges() {
        for i in edges.indices where edges[i].intact {
            let edge = edges[i]
            let delta = positions[edge.b] - positions[edge.a]
            let distance = simd_length(delta)
            let weight = weights[edge.a] + weights[edge.b]
            guard distance > 0.000001, weight > 0 else { continue }
            if kind != .soft, tearRatio > 1, distance > edge.length * tearRatio {
                edges[i].tear()
                torn += 1
                continue
            }
            let correction = delta * ((distance - edge.length) * stiffness / (distance * weight))
            positions[edge.a] += correction * weights[edge.a]
            positions[edge.b] -= correction * weights[edge.b]
        }
    }

    private mutating func matchRing() {
        let center = self.center
        var cosine: Float = 0, sine: Float = 0, norm: Float = 0
        for i in positions.indices {
            let local = positions[i] - center
            cosine += simd_dot(local, rest[i])
            sine += simd_cross(rest[i], local).z
            norm += simd_length_squared(rest[i])
        }
        let alignment = (cosine * cosine + sine * sine).squareRoot()
        guard alignment > 0.000001 else { return }
        let scale = min(max(alignment / norm, 0.5), 1.5) / alignment
        cosine *= scale
        sine *= scale
        for i in positions.indices {
            let point = rest[i]
            let target = center + SIMD3(cosine * point.x - sine * point.y, sine * point.x + cosine * point.y, 0)
            positions[i] += (target - positions[i]) * (stiffness * 0.18)
        }
    }

    private mutating func solvePressure(_ lambda: inout Float) {
        guard restMeasure > 0 else { return }
        let target = restMeasure * pressure
        let current = measure
        let floor = restMeasure * minimumMeasure
        let constraint = current - max(target, floor)
        let normalizer = 1 / restMeasure
        if is3D {
            let origin = center
            for i in gradients.indices { gradients[i] = .zero }
            for f in triangles {
                let a = positions[f.x] - origin, b = positions[f.y] - origin, c = positions[f.z] - origin
                gradients[f.x] += simd_cross(b, c) * (normalizer / 6)
                gradients[f.y] += simd_cross(c, a) * (normalizer / 6)
                gradients[f.z] += simd_cross(a, b) * (normalizer / 6)
            }
        } else {
            for i in gradients.indices {
                let delta = positions[(i + 1) % positions.count] - positions[(i + positions.count - 1) % positions.count]
                gradients[i] = SIMD3(delta.y, -delta.x, 0) * (0.5 * normalizer)
            }
        }
        var denominator: Float = 0
        for i in gradients.indices { denominator += simd_length_squared(gradients[i]) }
        guard denominator > 0.000000001 else { return }
        let compliance = SoftStep.gasCompliance(current: current, rest: restMeasure, floor: floor, compressibility: compressibility)
        let alpha = compliance * denominator
        let correction = (-constraint * normalizer - alpha * lambda) / (denominator + alpha)
        lambda += correction
        for i in positions.indices { positions[i] += gradients[i] * correction }
    }

    private mutating func solveParticles() {
        if kind == .fluid { solveFluid(); return }
        let diameter = radius * 2
        for i in positions.indices {
            for j in (i + 1)..<positions.count {
                let delta = positions[j] - positions[i]
                let squared = simd_length_squared(delta)
                guard squared < diameter * diameter else { continue }
                let distance = squared.squareRoot()
                let direction = distance > 0.000001 ? delta / distance : SIMD3<Float>(1, 0, 0)
                let correction = direction * ((diameter - distance) * 0.42)
                positions[i] -= correction
                positions[j] += correction
            }
        }
    }

    private mutating func solveFluid() {
        let diameter = radius * 2
        let reach = diameter * 1.7
        let reachSquared = reach * reach
        if density.count != positions.count { density = Array(repeating: 1, count: positions.count) }
        else { for i in density.indices { density[i] = 1 } }
        neighbors.removeAll(keepingCapacity: true)
        for i in positions.indices {
            for j in (i + 1)..<positions.count where neighbors.count < Self.maxEdges {
                let squared = simd_distance_squared(positions[j], positions[i])
                guard squared < reachSquared else { continue }
                let weight = 1 - squared / reachSquared
                let kernel = weight * weight * weight
                density[i] += kernel
                density[j] += kernel
                neighbors.append(SIMD2(i, j))
            }
        }
        for pair in neighbors {
            let delta = positions[pair.y] - positions[pair.x]
            let distance = simd_length(delta)
            guard distance < reach else { continue }
            let direction = distance > 0.000001 ? delta / distance : SIMD3<Float>(1, 0, 0)
            let weight = 1 - distance / reach
            let pressure = min(max(density[pair.x] + density[pair.y] - 3.2, 0), 2)
            let repel = max(diameter * 0.7 - distance, 0) * 0.38 + pressure * weight * diameter * 0.095
            let cohesion = weight * min(distance / diameter, 1) * diameter * 0.028
            let correction = direction * (repel - cohesion)
            positions[pair.x] -= correction
            positions[pair.y] += correction
        }
    }
}

extension ParticleBody {
    public mutating func rotate(by rotation: simd_quatf, around center: SIMD3<Float>) {
        for i in positions.indices {
            positions[i] = center + rotation.act(positions[i] - center)
            previous[i] = positions[i]
        }
    }

    public var activeTriangles: [SIMD3<Int>] {
        guard kind == .cloth else { return triangles }
        let broken = Set(edges.lazy.filter { !$0.intact }.map { SIMD2($0.a, $0.b) })
        guard !broken.isEmpty else { return triangles }
        func present(_ a: Int, _ b: Int) -> Bool { !broken.contains(SIMD2(min(a, b), max(a, b))) }
        return triangles.filter { present($0.x, $0.y) && present($0.y, $0.z) && present($0.z, $0.x) }
    }

    public func raycast(from origin: SIMD3<Float>, to end: SIMD3<Float>) -> (fraction: Float, normal: SIMD3<Float>)? {
        let delta = end - origin
        let magnitude = simd_length_squared(delta)
        guard magnitude > 0.00000001 else { return nil }
        var fraction: Float = 1
        var normal = SIMD3<Float>.zero
        if is3D && !triangles.isEmpty {
            for face in activeTriangles {
                let a = positions[face.x], u = positions[face.y] - a, v = positions[face.z] - a
                let p = simd_cross(delta, v)
                let determinant = simd_dot(u, p)
                guard abs(determinant) > 0.0000001 else { continue }
                let offset = origin - a
                let s = simd_dot(offset, p) / determinant
                let q = simd_cross(offset, u)
                let t = simd_dot(delta, q) / determinant
                let hit = simd_dot(v, q) / determinant
                if s >= 0, t >= 0, s + t <= 1, hit >= 0, hit < fraction {
                    fraction = hit
                    normal = simd_normalize(simd_cross(u, v))
                }
            }
        } else if kind == .soft {
            for i in positions.indices {
                let a = positions[i], edge = positions[(i + 1) % positions.count] - a
                let det = simd_cross(delta, edge).z
                guard abs(det) > 0.0000001 else { continue }
                let hit = simd_cross(a - origin, edge).z / det
                let along = simd_cross(a - origin, delta).z / det
                if along >= 0, along <= 1, hit >= 0, hit < fraction {
                    fraction = hit
                    normal = simd_normalize(SIMD3(edge.y, -edge.x, 0))
                }
            }
        } else {
            for p in positions {
                let offset = origin - p
                let b = simd_dot(offset, delta)
                let discriminant = b * b - magnitude * (simd_length_squared(offset) - radius * radius)
                guard discriminant >= 0 else { continue }
                let hit = (-b - discriminant.squareRoot()) / magnitude
                if hit >= 0, hit < fraction {
                    fraction = hit
                    normal = (origin + hit * delta - p) / radius
                }
            }
        }
        return fraction < 1 ? (fraction, simd_dot(normal, delta) > 0 ? -normal : normal) : nil
    }
}
