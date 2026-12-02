import Foundation
import simd

public final class LoomNavMesh {
    public static let maxPolygons = 4096, maxPolygonPoints = 16
    static let maxCoordinate: Float = 1e7
    static let maxGridCells = 1 << 16
    static let maxGridEntries = 1 << 21
    static let maxPairChecks = 1 << 24
    static let minNormalY: Float = 0.01

    public let climb: Float
    public let weld: Float

    private(set) var vertices: [SIMD3<Float>] = []
    private(set) var polygonFirstVertex: [Int32] = [0]
    private(set) var centroids: [SIMD3<Float>] = []
    private(set) var normals: [SIMD3<Float>] = []
    private(set) var boundsMin: [SIMD2<Float>] = []
    private(set) var boundsMax: [SIMD2<Float>] = []

    private(set) var linkFirst: [Int32] = [0]
    private(set) var linkSource: [Int32] = []
    private(set) var linkTarget: [Int32] = []
    private(set) var linkLeft: [SIMD3<Float>] = []
    private(set) var linkRight: [SIMD3<Float>] = []
    private(set) var linkMid: [SIMD3<Float>] = []
    public private(set) var portalCount = 0

    private var components: [UInt16] = []

    private var gridOriginX: Float = 0
    private var gridOriginZ: Float = 0
    private var gridCell: Float = 1
    private var gridCellsX = 1
    private var gridCellsZ = 1
    private var gridFirst: [Int32] = [0, 0]
    private var gridPolygons: [Int32] = []

    private var heap: LoomPathHeap
    private var gScores: [Float] = []
    private var parentLinks: [Int32] = []
    private var entryPoints: [SIMD3<Float>] = []
    private var openStamps: [UInt32] = []
    private var closedStamps: [UInt32] = []
    private var searchGeneration: UInt32 = 0
    private var visitStamps: [UInt32] = []
    private var visitGeneration: UInt32 = 0
    private var chain: [Int32] = []
    private var portalLefts: [SIMD3<Float>] = []
    private var portalRights: [SIMD3<Float>] = []

    public var polygonCount: Int { centroids.count }

    public init(polygons: [[SIMD3<Float>]], climb: Float = 0.35, weld: Float = 0.01) {
        self.climb = climb.isFinite ? max(0, min(climb, 1e6)) : 0.35
        self.weld = weld.isFinite ? max(0, min(weld, 1e3)) : 0.01
        heap = LoomPathHeap(capacity: 16)
        addPolygons(polygons)
        buildGrid()
        buildLinks()
        let count = polygonCount
        gScores = [Float](repeating: 0, count: count)
        parentLinks = [Int32](repeating: -1, count: count)
        entryPoints = [SIMD3<Float>](repeating: .zero, count: count)
        openStamps = [UInt32](repeating: 0, count: count)
        closedStamps = [UInt32](repeating: 0, count: count)
        visitStamps = [UInt32](repeating: 0, count: count)
        chain.reserveCapacity(count + 1)
        buildComponents(pending: &chain)
        portalLefts.reserveCapacity(count + 2)
        portalRights.reserveCapacity(count + 2)
        heap.reserve(linkTarget.count + 16)
    }

    deinit {
        heap.deallocate()
    }

    var scratchCapacities: [Int] {
        [heap.capacity, chain.capacity, portalLefts.capacity, portalRights.capacity, gScores.capacity]
    }

    @inline(__always)
    static func orient(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float {
        (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z)
    }

    @inline(__always)
    static func flatDistanceSquared(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let dx = a.x - b.x, dz = a.z - b.z
        return dx * dx + dz * dz
    }

    private func addPolygons(_ input: [[SIMD3<Float>]]) {
        var points = [SIMD3<Float>](repeating: .zero, count: Self.maxPolygonPoints)
        for polygon in input {
            if centroids.count >= Self.maxPolygons { break }
            guard polygon.count >= 3, polygon.count <= Self.maxPolygonPoints else { continue }
            var finite = true
            for point in polygon {
                if !(point.x.isFinite && point.y.isFinite && point.z.isFinite) || abs(point.x) > Self.maxCoordinate || abs(point.y) > Self.maxCoordinate || abs(point.z) > Self.maxCoordinate {
                    finite = false
                    break
                }
            }
            guard finite else { continue }
            var count = 0
            for point in polygon {
                if count > 0 && simd_distance_squared(points[count - 1], point) <= 1e-12 { continue }
                points[count] = point
                count += 1
            }
            while count > 1 && simd_distance_squared(points[count - 1], points[0]) <= 1e-12 { count -= 1 }
            guard count >= 3 else { continue }

            var normal = SIMD3<Float>.zero
            for index in 0..<count {
                let a = points[index], b = points[(index + 1) % count]
                normal.x += (a.y - b.y) * (a.z + b.z)
                normal.y += (a.z - b.z) * (a.x + b.x)
                normal.z += (a.x - b.x) * (a.y + b.y)
            }
            let length = simd_length(normal)
            guard length.isFinite, length > 1e-10 else { continue }
            normal /= length
            guard abs(normal.y) >= Self.minNormalY else { continue }
            if normal.y < 0 {
                var low = 0, high = count - 1
                while low < high {
                    points.swapAt(low, high)
                    low += 1
                    high -= 1
                }
                normal = -normal
            }

            var convex = true
            for index in 0..<count {
                let a = points[index], b = points[(index + 1) % count], c = points[(index + 2) % count]
                let turn = Self.orient(a, b, c)
                if turn < 0 {
                    let scale = Self.flatDistanceSquared(a, b) * Self.flatDistanceSquared(b, c)
                    if turn * turn > 1e-8 * scale {
                        convex = false
                        break
                    }
                }
            }
            guard convex else { continue }

            var centroid = SIMD3<Float>.zero
            var low = SIMD2<Float>(repeating: .infinity)
            var high = SIMD2<Float>(repeating: -.infinity)
            for index in 0..<count {
                let point = points[index]
                vertices.append(point)
                centroid += point
                low = simd_min(low, SIMD2(point.x, point.z))
                high = simd_max(high, SIMD2(point.x, point.z))
            }
            centroid /= Float(count)
            polygonFirstVertex.append(Int32(vertices.count))
            centroids.append(centroid)
            normals.append(normal)
            boundsMin.append(low)
            boundsMax.append(high)
        }
    }

    @inline(__always)
    private func cellX(_ x: Float) -> Int {
        let value = ((x - gridOriginX) / gridCell).rounded(.down)
        if !(value > 0) { return 0 }
        if value >= Float(gridCellsX - 1) { return gridCellsX - 1 }
        return Int(value)
    }

    @inline(__always)
    private func cellZ(_ z: Float) -> Int {
        let value = ((z - gridOriginZ) / gridCell).rounded(.down)
        if !(value > 0) { return 0 }
        if value >= Float(gridCellsZ - 1) { return gridCellsZ - 1 }
        return Int(value)
    }

    private func configureGrid(cell: Float, low: SIMD2<Float>, high: SIMD2<Float>) {
        var size = cell
        while true {
            let cellsX = max(1, Int(min(((high.x - low.x) / size).rounded(.up), 1e6)))
            let cellsZ = max(1, Int(min(((high.y - low.y) / size).rounded(.up), 1e6)))
            if cellsX * cellsZ <= Self.maxGridCells {
                gridCellsX = cellsX
                gridCellsZ = cellsZ
                gridCell = size
                return
            }
            size *= 1.5
        }
    }

    private func entryCount(margin: Float) -> Int {
        var total = 0
        for polygon in 0..<polygonCount {
            let low = boundsMin[polygon], high = boundsMax[polygon]
            let spanX = cellX(high.x + margin) - cellX(low.x - margin) + 1
            let spanZ = cellZ(high.y + margin) - cellZ(low.y - margin) + 1
            let polygonEdges = Int(polygonFirstVertex[polygon + 1] - polygonFirstVertex[polygon])
            total += spanX * spanZ * (polygonEdges + 1)
        }
        return total
    }

    private func buildGrid() {
        let count = polygonCount
        guard count > 0 else { return }
        var low = SIMD2<Float>(repeating: .infinity)
        var high = SIMD2<Float>(repeating: -.infinity)
        var extent: Float = 0
        for polygon in 0..<count {
            low = simd_min(low, boundsMin[polygon])
            high = simd_max(high, boundsMax[polygon])
            let size = boundsMax[polygon] - boundsMin[polygon]
            extent += max(size.x, size.y)
        }
        let margin = weld + 1e-3
        low -= SIMD2(repeating: margin)
        high += SIMD2(repeating: margin)
        gridOriginX = low.x
        gridOriginZ = low.y
        let span = max(high.x - low.x, high.y - low.y)
        let average = extent / Float(count)
        var cell = max(average, span / 1024, 1e-3)
        configureGrid(cell: cell, low: low, high: high)
        while entryCount(margin: weld) > Self.maxGridEntries && gridCellsX * gridCellsZ > 1 {
            cell = gridCell * 2
            configureGrid(cell: cell, low: low, high: high)
        }

        let cellTotal = gridCellsX * gridCellsZ
        var first = [Int32](repeating: 0, count: cellTotal + 1)
        for polygon in 0..<count {
            let low = boundsMin[polygon], high = boundsMax[polygon]
            for z in cellZ(low.y)...cellZ(high.y) {
                for x in cellX(low.x)...cellX(high.x) {
                    first[z * gridCellsX + x + 1] += 1
                }
            }
        }
        for index in 0..<cellTotal { first[index + 1] += first[index] }
        var fill = first
        var entries = [Int32](repeating: 0, count: Int(first[cellTotal]))
        for polygon in 0..<count {
            let low = boundsMin[polygon], high = boundsMax[polygon]
            for z in cellZ(low.y)...cellZ(high.y) {
                for x in cellX(low.x)...cellX(high.x) {
                    let cellIndex = z * gridCellsX + x
                    entries[Int(fill[cellIndex])] = Int32(polygon)
                    fill[cellIndex] += 1
                }
            }
        }
        gridFirst = first
        gridPolygons = entries
    }

    private func buildLinks() {
        let count = polygonCount
        guard count > 1 else {
            linkFirst = [Int32](repeating: 0, count: count + 1)
            return
        }
        let edgeCount = vertices.count
        var edgePolygon = [Int32](repeating: 0, count: edgeCount)
        var edgeNext = [Int32](repeating: 0, count: edgeCount)
        var edgeCells = [SIMD4<Int32>](repeating: .zero, count: edgeCount)
        let cellTotal = gridCellsX * gridCellsZ
        var first = [Int32](repeating: 0, count: cellTotal + 1)
        for polygon in 0..<count {
            let begin = Int(polygonFirstVertex[polygon]), end = Int(polygonFirstVertex[polygon + 1])
            for edge in begin..<end {
                let next = edge + 1 < end ? edge + 1 : begin
                edgePolygon[edge] = Int32(polygon)
                edgeNext[edge] = Int32(next)
                let a = vertices[edge], b = vertices[next]
                let x0 = cellX(min(a.x, b.x) - weld), x1 = cellX(max(a.x, b.x) + weld)
                let z0 = cellZ(min(a.z, b.z) - weld), z1 = cellZ(max(a.z, b.z) + weld)
                edgeCells[edge] = SIMD4(Int32(x0), Int32(z0), Int32(x1), Int32(z1))
                for z in z0...z1 {
                    for x in x0...x1 { first[z * gridCellsX + x + 1] += 1 }
                }
            }
        }
        for index in 0..<cellTotal { first[index + 1] += first[index] }
        var fill = first
        var entries = [Int32](repeating: 0, count: Int(first[cellTotal]))
        for edge in 0..<edgeCount {
            let range = edgeCells[edge]
            for z in Int(range.y)...Int(range.w) {
                for x in Int(range.x)...Int(range.z) {
                    let cellIndex = z * gridCellsX + x
                    entries[Int(fill[cellIndex])] = Int32(edge)
                    fill[cellIndex] += 1
                }
            }
        }

        var pairSource: [Int32] = []
        var pairTarget: [Int32] = []
        var pairLeft: [SIMD3<Float>] = []
        var pairRight: [SIMD3<Float>] = []
        var checks = 0
        scan: for z in 0..<gridCellsZ {
            for x in 0..<gridCellsX {
                let cellIndex = z * gridCellsX + x
                let begin = Int(first[cellIndex]), end = Int(first[cellIndex + 1])
                if end - begin < 2 { continue }
                for i in begin..<(end - 1) {
                    let edgeA = Int(entries[i])
                    let rangeA = edgeCells[edgeA]
                    let polygonA = edgePolygon[edgeA]
                    let a = vertices[edgeA], b = vertices[Int(edgeNext[edgeA])]
                    let direction = SIMD2(b.x - a.x, b.z - a.z)
                    let length = simd_length(direction)
                    let unit = length > max(weld, 1e-6) ? direction / length : .zero
                    for j in (i + 1)..<end {
                        checks += 1
                        if checks > Self.maxPairChecks { break scan }
                        let edgeB = Int(entries[j])
                        let polygonB = edgePolygon[edgeB]
                        if polygonA == polygonB { continue }
                        let rangeB = edgeCells[edgeB]
                        if Int(max(rangeA.x, rangeB.x)) != x || Int(max(rangeA.y, rangeB.y)) != z { continue }
                        guard let portal = portal(a, b, vertices[edgeB], vertices[Int(edgeNext[edgeB])],
                                                  length: length, unit: unit) else { continue }
                        pairSource.append(polygonA)
                        pairTarget.append(polygonB)
                        pairLeft.append(portal.left)
                        pairRight.append(portal.right)
                        pairSource.append(polygonB)
                        pairTarget.append(polygonA)
                        pairLeft.append(portal.right)
                        pairRight.append(portal.left)
                    }
                }
            }
        }
        portalCount = pairSource.count / 2

        var linkStart = [Int32](repeating: 0, count: count + 1)
        for source in pairSource { linkStart[Int(source) + 1] += 1 }
        for index in 0..<count { linkStart[index + 1] += linkStart[index] }
        var cursor = linkStart
        let total = pairSource.count
        var sources = [Int32](repeating: 0, count: total)
        var targets = [Int32](repeating: 0, count: total)
        var lefts = [SIMD3<Float>](repeating: .zero, count: total)
        var rights = [SIMD3<Float>](repeating: .zero, count: total)
        var mids = [SIMD3<Float>](repeating: .zero, count: total)
        for pair in 0..<total {
            let source = Int(pairSource[pair])
            let slot = Int(cursor[source])
            cursor[source] += 1
            sources[slot] = Int32(source)
            targets[slot] = pairTarget[pair]
            lefts[slot] = pairLeft[pair]
            rights[slot] = pairRight[pair]
            mids[slot] = (pairLeft[pair] + pairRight[pair]) * 0.5
        }
        linkFirst = linkStart
        linkSource = sources
        linkTarget = targets
        linkLeft = lefts
        linkRight = rights
        linkMid = mids
    }

    private func buildComponents(pending: inout [Int32]) {
        var components = [UInt16](repeating: .max, count: polygonCount)
        var remaining = polygonCount
        for start in components.indices where components[start] == .max {
            let component = UInt16(start)
            components[start] = component
            remaining -= 1
            pending.append(Int32(start))
            while remaining > 0, let vertex = pending.popLast() {
                let polygon = Int(vertex)
                for link in Int(linkFirst[polygon])..<Int(linkFirst[polygon + 1]) {
                    let next = linkTarget[link]
                    if components[Int(next)] == .max {
                        components[Int(next)] = component
                        remaining -= 1
                        pending.append(next)
                    }
                }
            }
        }
        pending.removeAll(keepingCapacity: true)
        self.components = components
    }

    private func portal(_ a1: SIMD3<Float>, _ b1: SIMD3<Float>, _ a2: SIMD3<Float>, _ b2: SIMD3<Float>,
                        length: Float, unit: SIMD2<Float>) -> (left: SIMD3<Float>, right: SIMD3<Float>)? {
        let weldSquared = weld * weld
        if simd_distance_squared(a1, b2) <= weldSquared && simd_distance_squared(b1, a2) <= weldSquared {
            return (b1, a1)
        }
        guard length > weld, length > 1e-6 else { return nil }
        let other = SIMD2(b2.x - a2.x, b2.z - a2.z)
        guard simd_dot(unit, other) < 0 else { return nil }
        let offsetA = SIMD2(a2.x - a1.x, a2.z - a1.z)
        let offsetB = SIMD2(b2.x - a1.x, b2.z - a1.z)
        let distanceA = unit.x * offsetA.y - unit.y * offsetA.x
        let distanceB = unit.x * offsetB.y - unit.y * offsetB.x
        guard abs(distanceA) <= weld, abs(distanceB) <= weld else { return nil }
        let projectionA = simd_dot(unit, offsetA)
        let projectionB = simd_dot(unit, offsetB)
        let start = max(0, min(projectionA, projectionB))
        let end = min(length, max(projectionA, projectionB))
        guard end - start > weld else { return nil }
        let span = projectionA - projectionB
        guard abs(span) > 1e-9 else { return nil }
        func heights(_ t: Float) -> (Float, Float) {
            let first = a1.y + (b1.y - a1.y) * (t / length)
            let second = b2.y + (a2.y - b2.y) * ((t - projectionB) / span)
            return (first, second)
        }
        let (startFirst, startSecond) = heights(start)
        let (endFirst, endSecond) = heights(end)
        guard abs(startFirst - startSecond) <= climb, abs(endFirst - endSecond) <= climb else { return nil }
        let right = SIMD3(a1.x + unit.x * start, max(startFirst, startSecond), a1.z + unit.y * start)
        let left = SIMD3(a1.x + unit.x * end, max(endFirst, endSecond), a1.z + unit.y * end)
        return (left, right)
    }

    public func centroid(_ polygon: Int) -> SIMD3<Float> {
        guard polygon >= 0, polygon < polygonCount else { return .zero }
        return centroids[polygon]
    }

    public func neighbours(of polygon: Int) -> Range<Int> {
        guard polygon >= 0, polygon < polygonCount else { return 0..<0 }
        return Int(linkFirst[polygon])..<Int(linkFirst[polygon + 1])
    }

    public func height(of polygon: Int, x: Float, z: Float) -> Float {
        guard polygon >= 0, polygon < polygonCount else { return 0 }
        let normal = normals[polygon], center = centroids[polygon]
        return center.y - (normal.x * (x - center.x) + normal.z * (z - center.z)) / normal.y
    }

    func contains(_ polygon: Int, x: Float, z: Float) -> Bool {
        let low = boundsMin[polygon], high = boundsMax[polygon]
        let slack: Float = 1e-4
        if x < low.x - slack || x > high.x + slack || z < low.y - slack || z > high.y + slack { return false }
        let point = SIMD3<Float>(x, 0, z)
        let begin = Int(polygonFirstVertex[polygon]), end = Int(polygonFirstVertex[polygon + 1])
        for index in begin..<end {
            let a = vertices[index], b = vertices[index + 1 < end ? index + 1 : begin]
            let turn = Self.orient(a, b, point)
            if turn < 0 && turn * turn > 1e-8 * Self.flatDistanceSquared(a, b) { return false }
        }
        return true
    }

    public func polygon(at point: SIMD3<Float>, maxDistance: Float = .infinity) -> Int? {
        guard polygonCount > 0, point.x.isFinite, point.y.isFinite, point.z.isFinite, maxDistance >= 0 else { return nil }
        let fx = ((point.x - gridOriginX) / gridCell).rounded(.down)
        let fz = ((point.z - gridOriginZ) / gridCell).rounded(.down)
        guard fx >= 0, fz >= 0, fx < Float(gridCellsX), fz < Float(gridCellsZ) else { return nil }
        let cellIndex = Int(fz) * gridCellsX + Int(fx)
        var best = -1
        var bestDistance = maxDistance
        for entry in Int(gridFirst[cellIndex])..<Int(gridFirst[cellIndex + 1]) {
            let candidate = Int(gridPolygons[entry])
            guard contains(candidate, x: point.x, z: point.z) else { continue }
            let distance = abs(point.y - height(of: candidate, x: point.x, z: point.z))
            if distance < bestDistance || (distance == bestDistance && (best < 0 || candidate < best)) {
                best = candidate
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }

    func closestPoint(on polygon: Int, to point: SIMD3<Float>) -> SIMD3<Float> {
        let normal = normals[polygon], center = centroids[polygon]
        let projected = point - normal * simd_dot(normal, point - center)
        if contains(polygon, x: projected.x, z: projected.z) {
            return SIMD3(projected.x, height(of: polygon, x: projected.x, z: projected.z), projected.z)
        }
        let begin = Int(polygonFirstVertex[polygon]), end = Int(polygonFirstVertex[polygon + 1])
        var best = vertices[begin]
        var bestDistance = Float.infinity
        for index in begin..<end {
            let a = vertices[index], b = vertices[index + 1 < end ? index + 1 : begin]
            let edge = b - a
            let lengthSquared = simd_length_squared(edge)
            var t: Float = 0
            if lengthSquared > 0 { t = max(0, min(1, simd_dot(point - a, edge) / lengthSquared)) }
            let candidate = a + edge * t
            let distance = simd_distance_squared(candidate, point)
            if distance < bestDistance {
                bestDistance = distance
                best = candidate
            }
        }
        return best
    }

    public func nearest(_ point: SIMD3<Float>, maxDistance: Float = .infinity) -> (polygon: Int, point: SIMD3<Float>)? {
        guard polygonCount > 0, point.x.isFinite, point.y.isFinite, point.z.isFinite, maxDistance >= 0 else { return nil }
        if visitGeneration == UInt32.max {
            for index in 0..<visitStamps.count { visitStamps[index] = 0 }
            visitGeneration = 0
        }
        visitGeneration += 1
        let stamp = visitGeneration
        let limit = maxDistance * maxDistance
        let centerX = cellX(point.x), centerZ = cellZ(point.z)
        var best = -1
        var bestPoint = SIMD3<Float>.zero
        var bestDistance = limit
        var stamps = visitStamps
        visitStamps = []
        defer { visitStamps = stamps }
        var radius = 0
        while true {
            let zLow = centerZ - radius, zHigh = centerZ + radius
            for z in max(0, zLow)...min(gridCellsZ - 1, zHigh) {
                let edgeRow = z == zLow || z == zHigh
                var x = centerX - radius
                let xHigh = centerX + radius
                while x <= xHigh {
                    if x >= 0 && x < gridCellsX {
                        let cellIndex = z * gridCellsX + x
                        for entry in Int(gridFirst[cellIndex])..<Int(gridFirst[cellIndex + 1]) {
                            let candidate = Int(gridPolygons[entry])
                            if stamps[candidate] == stamp { continue }
                            stamps[candidate] = stamp
                            let low = boundsMin[candidate], high = boundsMax[candidate]
                            let gapX = max(0, low.x - point.x, point.x - high.x)
                            let gapZ = max(0, low.y - point.z, point.z - high.y)
                            let flat = gapX * gapX + gapZ * gapZ
                            if flat > bestDistance || (best >= 0 && flat == bestDistance) { continue }
                            let closest = closestPoint(on: candidate, to: point)
                            let distance = simd_distance_squared(closest, point)
                            if distance < bestDistance || (distance == bestDistance && (best < 0 || candidate < best)) {
                                best = candidate
                                bestDistance = distance
                                bestPoint = closest
                            }
                        }
                    }
                    if edgeRow || x == xHigh {
                        x += 1
                    } else {
                        x = xHigh
                    }
                }
            }
            var bound = Float.infinity
            if centerX - radius > 0 {
                bound = min(bound, max(0, point.x - (gridOriginX + Float(centerX - radius) * gridCell)))
            }
            if centerX + radius < gridCellsX - 1 {
                bound = min(bound, max(0, gridOriginX + Float(centerX + radius + 1) * gridCell - point.x))
            }
            if centerZ - radius > 0 {
                bound = min(bound, max(0, point.z - (gridOriginZ + Float(centerZ - radius) * gridCell)))
            }
            if centerZ + radius < gridCellsZ - 1 {
                bound = min(bound, max(0, gridOriginZ + Float(centerZ + radius + 1) * gridCell - point.z))
            }
            if bound == .infinity { break }
            if bound * bound > bestDistance { break }
            radius += 1
        }
        return best >= 0 ? (best, bestPoint) : nil
    }

    public func findPath(from: SIMD3<Float>, to: SIMD3<Float>, into path: inout [SIMD3<Float>]) -> Bool {
        path.removeAll(keepingCapacity: true)
        guard let start = nearest(from), let goal = nearest(to) else { return false }
        if start.polygon == goal.polygon {
            path.append(start.point)
            path.append(goal.point)
            return true
        }
        guard components[start.polygon] == components[goal.polygon],
              search(from: start.polygon, startPoint: start.point, to: goal.polygon, goalPoint: goal.point) else { return false }
        funnel(start: start.point, goal: goal.point, into: &path)
        return true
    }

    private func search(from startPolygon: Int, startPoint: SIMD3<Float>, to goalPolygon: Int, goalPoint: SIMD3<Float>) -> Bool {
        if searchGeneration == UInt32.max {
            for index in 0..<openStamps.count {
                openStamps[index] = 0
                closedStamps[index] = 0
            }
            searchGeneration = 0
        }
        searchGeneration += 1
        let stamp = searchGeneration
        var g = gScores, parent = parentLinks, entry = entryPoints, open = openStamps, closed = closedStamps
        gScores = []; parentLinks = []; entryPoints = []; openStamps = []; closedStamps = []
        var queue = heap
        defer {
            gScores = g; parentLinks = parent; entryPoints = entry; openStamps = open; closedStamps = closed
            heap = queue
        }
        queue.removeAll()
        g[startPolygon] = 0
        parent[startPolygon] = -1
        entry[startPolygon] = startPoint
        open[startPolygon] = stamp
        queue.push(node: Int32(startPolygon), score: simd_distance(startPoint, goalPoint), cost: 0)
        var found = false
        while queue.count > 0 {
            let (node, nodeCost) = queue.pop()
            let current = Int(node)
            if closed[current] == stamp || nodeCost > g[current] { continue }
            closed[current] = stamp
            if current == goalPolygon {
                found = true
                break
            }
            let position = entry[current]
            for link in Int(linkFirst[current])..<Int(linkFirst[current + 1]) {
                let next = Int(linkTarget[link])
                if closed[next] == stamp { continue }
                let mid = linkMid[link]
                var nextCost = nodeCost + simd_distance(position, mid)
                let remaining = simd_distance(mid, goalPoint)
                var score = nextCost + remaining
                if next == goalPolygon {
                    nextCost += remaining
                    score = nextCost
                }
                if open[next] != stamp || nextCost < g[next] {
                    open[next] = stamp
                    g[next] = nextCost
                    parent[next] = Int32(link)
                    entry[next] = mid
                    queue.push(node: Int32(next), score: score, cost: nextCost)
                }
            }
        }
        guard found else { return false }
        chain.removeAll(keepingCapacity: true)
        var current = goalPolygon
        var steps = 0
        while current != startPolygon && steps <= polygonCount {
            let link = parent[current]
            if link < 0 { return false }
            chain.append(link)
            current = Int(linkSource[Int(link)])
            steps += 1
        }
        guard current == startPolygon else { return false }
        chain.reverse()
        return true
    }

    @inline(__always)
    private static func same(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        flatDistanceSquared(a, b) < 1e-12
    }

    private func funnel(start: SIMD3<Float>, goal: SIMD3<Float>, into path: inout [SIMD3<Float>]) {
        var lefts = portalLefts, rights = portalRights
        portalLefts = []; portalRights = []
        defer { portalLefts = lefts; portalRights = rights }
        lefts.removeAll(keepingCapacity: true)
        rights.removeAll(keepingCapacity: true)
        lefts.append(start)
        rights.append(start)
        for link in chain {
            lefts.append(linkLeft[Int(link)])
            rights.append(linkRight[Int(link)])
        }
        lefts.append(goal)
        rights.append(goal)

        let count = lefts.count
        path.append(start)
        var apex = start, left = start, right = start
        var apexIndex = 0, leftIndex = 0, rightIndex = 0
        var index = 1
        var budget = count * count + 16
        while index < count && budget > 0 {
            budget -= 1
            let nextLeft = lefts[index], nextRight = rights[index]
            if Self.orient(apex, right, nextRight) >= 0 {
                if Self.same(apex, right) || Self.orient(apex, left, nextRight) < 0 {
                    right = nextRight
                    rightIndex = index
                } else {
                    if !Self.same(path[path.count - 1], left) { path.append(left) }
                    apex = left
                    apexIndex = leftIndex
                    right = apex
                    rightIndex = apexIndex
                    index = apexIndex + 1
                    continue
                }
            }
            if Self.orient(apex, left, nextLeft) <= 0 {
                if Self.same(apex, left) || Self.orient(apex, right, nextLeft) > 0 {
                    left = nextLeft
                    leftIndex = index
                } else {
                    if !Self.same(path[path.count - 1], right) { path.append(right) }
                    apex = right
                    apexIndex = rightIndex
                    left = apex
                    leftIndex = apexIndex
                    index = apexIndex + 1
                    continue
                }
            }
            index += 1
        }
        if Self.same(path[path.count - 1], goal) && path.count > 1 {
            path[path.count - 1] = goal
        } else {
            path.append(goal)
        }
    }
}
