import Foundation
import simd

public struct LoomTileRect: Equatable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct LoomTileColliders: Equatable {
    public var solids: [LoomTileRect]
    public var oneWays: [LoomTileRect]
    public var polygons: [[SIMD2<Float>]]
    public var triggers: [(name: String, rect: LoomTileRect)]
    public var tileCount: Int

    public init(solids: [LoomTileRect] = [], oneWays: [LoomTileRect] = [], polygons: [[SIMD2<Float>]] = [], triggers: [(name: String, rect: LoomTileRect)] = [], tileCount: Int = 0) {
        self.solids = solids
        self.oneWays = oneWays
        self.polygons = polygons
        self.triggers = triggers
        self.tileCount = tileCount
    }

    public static func == (lhs: LoomTileColliders, rhs: LoomTileColliders) -> Bool {
        guard lhs.solids == rhs.solids, lhs.oneWays == rhs.oneWays, lhs.polygons == rhs.polygons, lhs.tileCount == rhs.tileCount, lhs.triggers.count == rhs.triggers.count else { return false }
        for (left, right) in zip(lhs.triggers, rhs.triggers) where left.name != right.name || left.rect != right.rect {
            return false
        }
        return true
    }
}

extension LoomTilemap {
    static let slopeRightTriangle: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 0), SIMD2(1, 1)]
    static let slopeLeftTriangle: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 1), SIMD2(0, 1)]

    public func colliders() -> LoomTileColliders {
        colliders(region: LoomTileRect(x: 0, y: 0, width: width, height: height))
    }

    public func colliders(region: LoomTileRect) -> LoomTileColliders {
        colliders(region: region, codeTable: nil)
    }

    package func colliders(region: LoomTileRect, codeTable: LoomTileCodeTable?) -> LoomTileColliders {
        var result = LoomTileColliders()
        guard Self.cellCount(width: width, height: height) != nil, layers.count <= Self.maxLayers,
              tilesets.count <= Self.maxTilesets else { return result }
        let left = max(0, region.x)
        let top = max(0, region.y)
        let right = Self.clippedEnd(region.x, region.width, limit: width)
        let bottom = Self.clippedEnd(region.y, region.height, limit: height)
        guard right > left, bottom > top else { return result }
        let regionWidth = right - left
        let regionHeight = bottom - top
        let count = regionWidth * regionHeight
        let table = codeTable ?? LoomTileCodeTable(self, cells: count)
        guard !table.isEmpty else { return result }
        var collisions = [UInt32](repeating: 0, count: count)
        var winners = [UInt32](repeating: 0, count: count)
        var triggers = [UInt32](repeating: 0, count: count)
        var anyTrigger = false

        for layer in layers {
            let columnEnd = min(layer.width, right)
            let rowEnd = min(layer.height, bottom)
            guard columnEnd > left, rowEnd > top, layer.hasValidExtent else { continue }
            let layerWidth = layer.width
            let collisionMask: UInt32 = layer.collides ? LoomTileCodeTable.collisionBits : 0
            layer.gids.withUnsafeBufferPointer { gidBuffer in
                table.dense.withUnsafeBufferPointer { denseBuffer in
                    collisions.withUnsafeMutableBufferPointer { collisionBuffer in
                        winners.withUnsafeMutableBufferPointer { winnerBuffer in
                            triggers.withUnsafeMutableBufferPointer { triggerBuffer in
                                guard let gids = gidBuffer.baseAddress, let dense = denseBuffer.baseAddress, let cellCollisions = collisionBuffer.baseAddress, let cellWinners = winnerBuffer.baseAddress, let cellTriggers = triggerBuffer.baseAddress else { return }
                                let denseCount = UInt32(denseBuffer.count)
                                let hasSparse = !table.sparse.isEmpty
                                var y = top
                                while y < rowEnd {
                                    let source = y * layerWidth
                                    let target = (y - top) * regionWidth - left
                                    y += 1
                                    var x = left
                                    while x < columnEnd {
                                        let gid = gids[source + x]
                                        x += 1
                                        if gid == 0 { continue }
                                        let masked = gid & LoomTilemap.gidMask
                                        let code = masked < denseCount ? dense[Int(masked)] : hasSparse ? table.sparseCode(masked) : 0
                                        if code == 0 { continue }
                                        let cell = target + x - 1
                                        let trigger = code >> 8
                                        if trigger != 0 && cellTriggers[cell] == 0 {
                                            cellTriggers[cell] = trigger
                                            anyTrigger = true
                                        }
                                        let collision = code & collisionMask
                                        if collision & LoomTileCodeTable.strengthBits > cellCollisions[cell] & LoomTileCodeTable.strengthBits {
                                            cellCollisions[cell] = collision
                                            cellWinners[cell] = gid
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        var visited = [Bool](repeating: false, count: count)
        var labeled: [(label: UInt32, rect: LoomTileRect)] = []
        Self.greedyRects(collisions, only: LoomTileCodeTable.code(.solid), width: regionWidth, height: regionHeight, origin: SIMD2(left, top), visited: &visited, into: &labeled)
        result.solids.reserveCapacity(labeled.count)
        for entry in labeled { result.solids.append(entry.rect) }

        let solid = LoomTileCodeTable.code(.solid)
        let oneWay = LoomTileCodeTable.code(.oneWay)
        let slopeRight = LoomTileCodeTable.code(.slopeRight)
        let slopeLeft = LoomTileCodeTable.code(.slopeLeft)
        let custom = LoomTileCodeTable.code(.custom)
        collisions.withUnsafeBufferPointer { collisionBuffer in
            guard let cells = collisionBuffer.baseAddress else { return }
            var tileCount = 0
            var y = 0
            while y < regionHeight {
                let row = y * regionWidth
                var x = 0
                while x < regionWidth {
                    let value = cells[row + x]
                    if value == 0 {
                        x += 1
                        continue
                    }
                    if value == oneWay {
                        var end = x + 1
                        while end < regionWidth && cells[row + end] == oneWay { end += 1 }
                        result.oneWays.append(LoomTileRect(x: left + x, y: top + y, width: end - x, height: 1))
                        tileCount += end - x
                        x = end
                        continue
                    }
                    tileCount += 1
                    if value != solid {
                        let gid = winners[row + x]
                        if value == slopeRight || value == slopeLeft {
                            appendPolygon(value == slopeRight ? Self.slopeRightTriangle : Self.slopeLeftTriangle, gid: gid, x: left + x, y: top + y, into: &result.polygons)
                        } else if value == custom, let info = info(for: gid) {
                            for shape in info.shapes where shape.points.count >= 3 && shape.points.count <= 8 {
                                appendPolygon(shape.points, gid: gid, x: left + x, y: top + y, into: &result.polygons)
                            }
                        }
                    }
                    x += 1
                }
                y += 1
            }
            result.tileCount = tileCount
        }

        if anyTrigger {
            visited.withUnsafeMutableBufferPointer { $0.update(repeating: false) }
            labeled.removeAll(keepingCapacity: true)
            Self.greedyRects(triggers, only: 0, width: regionWidth, height: regionHeight, origin: SIMD2(left, top), visited: &visited, into: &labeled)
            result.triggers.reserveCapacity(labeled.count)
            for entry in labeled {
                result.triggers.append((table.triggerNames[Int(entry.label) - 1], entry.rect))
            }
        }
        return result
    }

    static func clippedEnd(_ start: Int, _ length: Int, limit: Int) -> Int {
        let sum = start.addingReportingOverflow(max(0, length))
        return sum.overflow ? limit : min(limit, sum.partialValue)
    }

    func appendPolygon(_ points: [SIMD2<Float>], gid: UInt32, x: Int, y: Int, into polygons: inout [[SIMD2<Float>]]) {
        let flip = LoomTileFlip(gid)
        let origin = SIMD2<Float>(Float(x), Float(y))
        var placed = points.map { flip.apply($0) + origin }
        if Self.signedArea(placed) < 0 { placed.reverse() }
        polygons.append(placed)
    }

    static func signedArea(_ points: [SIMD2<Float>]) -> Float {
        var area: Float = 0
        var previous = points[points.count - 1]
        for point in points {
            area += previous.x * point.y - point.x * previous.y
            previous = point
        }
        return area * 0.5
    }

    static func greedyRects(_ labels: [UInt32], only: UInt32, width: Int, height: Int, origin: SIMD2<Int>, visited: inout [Bool], into output: inout [(label: UInt32, rect: LoomTileRect)]) {
        labels.withUnsafeBufferPointer { labelBuffer in
            visited.withUnsafeMutableBufferPointer { visitedBuffer in
                guard let cells = labelBuffer.baseAddress, let seen = visitedBuffer.baseAddress else { return }
                var y = 0
                while y < height {
                    let row = y * width
                    y += 1
                    var x = 0
                    while x < width {
                        let label = cells[row + x]
                        if label == 0 || (only != 0 && label != only) || seen[row + x] {
                            x += 1
                            continue
                        }
                        var end = x + 1
                        while end < width && cells[row + end] == label && !seen[row + end] { end += 1 }
                        (seen + row + x).update(repeating: true, count: end - x)
                        var bottom = y
                        extend: while bottom < height {
                            let below = bottom * width
                            var cell = below + x
                            while cell < below + end {
                                if cells[cell] != label || seen[cell] { break extend }
                                cell += 1
                            }
                            (seen + below + x).update(repeating: true, count: end - x)
                            bottom += 1
                        }
                        output.append((label, LoomTileRect(x: origin.x + x, y: origin.y + y - 1, width: end - x, height: bottom - y + 1)))
                        x = end
                    }
                }
            }
        }
    }
}
