import Foundation
import simd

public enum LoomTileCollision: UInt8, Equatable {
    case none = 0, solid, oneWay, slopeRight, slopeLeft, custom

    var strength: UInt8 {
        switch self {
        case .none: return 0
        case .oneWay: return 1
        case .custom: return 2
        case .slopeRight, .slopeLeft: return 3
        case .solid: return 4
        }
    }

    var isSlope: Bool { self == .slopeRight || self == .slopeLeft }
}

public struct LoomTilePolygon: Equatable {
    public var points: [SIMD2<Float>]
    public init(_ points: [SIMD2<Float>]) { self.points = points }
}

public struct LoomTileInfo: Equatable {
    public var collision: LoomTileCollision
    public var shapes: [LoomTilePolygon]
    public var trigger: String?

    public init(collision: LoomTileCollision = .none, shapes: [LoomTilePolygon] = [], trigger: String? = nil) {
        self.collision = collision
        self.shapes = shapes
        self.trigger = trigger
    }
}

public struct LoomTileset: Equatable {
    public var firstGid: UInt32
    public var image: String
    public var imageWidth: Int, imageHeight: Int
    public var tileWidth: Int, tileHeight: Int
    public var columns: Int, tileCount: Int
    public var margin: Int, spacing: Int
    public var tiles: [UInt32: LoomTileInfo]

    public init(firstGid: UInt32 = 1, image: String, imageWidth: Int = 0, imageHeight: Int = 0, tileWidth: Int, tileHeight: Int, columns: Int, tileCount: Int, margin: Int = 0, spacing: Int = 0, tiles: [UInt32: LoomTileInfo] = [:]) {
        self.firstGid = firstGid
        self.image = image
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.columns = columns
        self.tileCount = tileCount
        self.margin = margin
        self.spacing = spacing
        self.tiles = tiles
    }

    public func sourceRect(local: UInt32) -> (x: Int, y: Int, width: Int, height: Int) {
        guard contains(local: local),
              let rect = LoomAtlasGeometry.frame(index: Int(local), columns: max(1, columns), width: tileWidth,
                                                 height: tileHeight, margin: margin, spacing: spacing) else {
            return (0, 0, 0, 0)
        }
        return rect
    }

    func contains(local: UInt32) -> Bool {
        tileCount <= 0 || Int(local) < tileCount
    }
}

public struct LoomTileLayer: Equatable {
    public var name: String
    public var width: Int, height: Int
    public var gids: [UInt32]
    public var visible: Bool
    public var opacity: Float
    public var collides: Bool
    public var offset: SIMD2<Float>
    public var parallax: SIMD2<Float>

    public init(name: String, width: Int, height: Int, gids: [UInt32], visible: Bool = true, opacity: Float = 1, collides: Bool = true, offset: SIMD2<Float> = .zero, parallax: SIMD2<Float> = SIMD2(1, 1)) {
        self.name = name
        self.width = width
        self.height = height
        self.gids = gids
        self.visible = visible
        self.opacity = opacity
        self.collides = collides
        self.offset = offset
        self.parallax = parallax
    }

    public func gid(_ x: Int, _ y: Int) -> UInt32 {
        guard let index = cellIndex(x, y) else { return 0 }
        return gids[index]
    }

    func cellIndex(_ x: Int, _ y: Int) -> Int? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let (row, rowOverflow) = y.multipliedReportingOverflow(by: width)
        let (index, indexOverflow) = row.addingReportingOverflow(x)
        guard !rowOverflow, !indexOverflow, gids.indices.contains(index) else { return nil }
        return index
    }

    package var hasValidExtent: Bool {
        LoomTilemap.cellCount(width: width, height: height) == gids.count
    }
}

public struct LoomMapObject: Equatable {
    public var id: Int, name: String, type: String
    public var x: Float, y: Float, width: Float, height: Float
    public var properties: [String: String]

    public init(id: Int = 0, name: String = "", type: String = "", x: Float = 0, y: Float = 0, width: Float = 0, height: Float = 0, properties: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.type = type
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.properties = properties
    }
}

public struct LoomTilemapError: Error, Equatable, CustomStringConvertible {
    public var message: String
    public var description: String { message }
    public init(_ message: String) { self.message = message }
}

public struct LoomTilemap: Equatable {
    public static let flipHorizontal: UInt32 = 0x8000_0000
    public static let flipVertical: UInt32 = 0x4000_0000
    public static let flipDiagonal: UInt32 = 0x2000_0000
    public static let gidMask: UInt32 = 0x0FFF_FFFF
    public static let maxSide = 4096, maxCells = 1 << 20, maxLayers = 16, maxTilesets = 32, maxObjects = 4096

    public var width: Int, height: Int, tileWidth: Int, tileHeight: Int
    public var tilesets: [LoomTileset]
    public var layers: [LoomTileLayer]
    public var objects: [LoomMapObject]

    public init(width: Int, height: Int, tileWidth: Int, tileHeight: Int, tilesets: [LoomTileset] = [], layers: [LoomTileLayer] = [], objects: [LoomMapObject] = []) {
        self.width = width
        self.height = height
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.tilesets = tilesets
        self.layers = layers
        self.objects = objects
    }

    public func tileset(for gid: UInt32) -> (index: Int, local: UInt32)? {
        let masked = gid & Self.gidMask
        guard masked != 0 else { return nil }
        var best = -1
        var bestFirst: UInt32 = 0
        for (index, tileset) in tilesets.enumerated() where tileset.firstGid <= masked && (best < 0 || tileset.firstGid > bestFirst) {
            best = index
            bestFirst = tileset.firstGid
        }
        guard best >= 0 else { return nil }
        let local = masked - bestFirst
        guard tilesets[best].contains(local: local) else { return nil }
        return (best, local)
    }

    public func info(for gid: UInt32) -> LoomTileInfo? {
        guard let found = tileset(for: gid) else { return nil }
        return tilesets[found.index].tiles[found.local]
    }

    public func collision(_ x: Int, _ y: Int) -> LoomTileCollision {
        guard x >= 0, y >= 0, x < width, y < height else { return .none }
        var best = LoomTileCollision.none
        for layer in layers where layer.collides {
            let gid = layer.gid(x, y)
            guard gid != 0, let collision = info(for: gid)?.collision, collision.strength > best.strength else { continue }
            best = collision.isSlope ? Self.orientedSlope(collision, gid: gid) : collision
        }
        return best
    }

    public mutating func setGid(layer: Int, x: Int, y: Int, gid: UInt32) {
        guard layers.indices.contains(layer), let index = layers[layer].cellIndex(x, y) else { return }
        layers[layer].gids[index] = gid
    }

    static func cellCount(width: Int, height: Int) -> Int? {
        guard width > 0, height > 0, width <= maxSide, height <= maxSide else { return nil }
        let count = width * height
        return count <= maxCells ? count : nil
    }

    private static let pathBlockingStrength = LoomTileCollision.custom.strength

    package func cellBlocksPath(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, y >= 0, x < width, y < height else { return false }
        return layers.contains { layer in
            layer.collides && layer.hasValidExtent &&
            (info(for: layer.gid(x, y))?.collision.strength ?? 0) >= Self.pathBlockingStrength
        }
    }

    public func blockedGrid() -> [UInt8] {
        guard let count = Self.cellCount(width: width, height: height), layers.count <= Self.maxLayers,
              tilesets.count <= Self.maxTilesets else { return [] }
        let table = LoomTileCodeTable(self, cells: count)
        var grid = [UInt8](repeating: 0, count: count)
        guard !table.isEmpty else { return grid }
        let threshold = UInt32(Self.pathBlockingStrength) << 4
        for layer in layers where layer.collides && layer.hasValidExtent {
            let columns = min(layer.width, width)
            let rows = min(layer.height, height)
            let layerWidth = layer.width
            let mapWidth = width
            layer.gids.withUnsafeBufferPointer { gidBuffer in
                table.dense.withUnsafeBufferPointer { denseBuffer in
                    grid.withUnsafeMutableBufferPointer { gridBuffer in
                        guard let gids = gidBuffer.baseAddress, let dense = denseBuffer.baseAddress, let cells = gridBuffer.baseAddress else { return }
                        let denseCount = UInt32(denseBuffer.count)
                        let hasSparse = !table.sparse.isEmpty
                        var y = 0
                        while y < rows {
                            let source = y * layerWidth
                            let target = y * mapWidth
                            y += 1
                            var x = 0
                            while x < columns {
                                let gid = gids[source + x]
                                let cell = target + x
                                x += 1
                                if gid == 0 || cells[cell] != 0 { continue }
                                let masked = gid & LoomTilemap.gidMask
                                let code = masked < denseCount ? dense[Int(masked)] : hasSparse ? table.sparseCode(masked) : 0
                                if code & LoomTileCodeTable.strengthBits >= threshold { cells[cell] = 1 }
                            }
                        }
                    }
                }
            }
        }
        return grid
    }

    public static func ascii(rows: [String], legend: [Character: UInt32]) throws -> (width: Int, height: Int, gids: [UInt32]) {
        guard !rows.isEmpty else { throw LoomTilemapError("ascii map has no rows") }
        guard rows.count <= maxSide else { throw LoomTilemapError("ascii map has \(rows.count) rows, limit \(maxSide)") }
        var width = 0
        var singleByteCells = true
        for row in rows {
            let count = row.count
            guard count <= maxSide else { throw LoomTilemapError("ascii row has \(count) columns, limit \(maxSide)") }
            width = max(width, count)
            if row.utf8.count != count { singleByteCells = false }
        }
        guard width > 0 else { throw LoomTilemapError("ascii map is empty") }
        guard width * rows.count <= maxCells else { throw LoomTilemapError("ascii map has \(width * rows.count) cells, limit \(maxCells)") }
        var gids = [UInt32](repeating: 0, count: width * rows.count)
        if singleByteCells {
            var codes = [UInt32?](repeating: nil, count: 128)
            codes[Int(UInt8(ascii: "."))] = legend["."] ?? 0
            codes[Int(UInt8(ascii: " "))] = legend[" "] ?? 0
            for (y, row) in rows.enumerated() {
                let start = y * width
                for (x, byte) in row.utf8.enumerated() {
                    let index = Int(byte)
                    if let gid = codes[index] {
                        gids[start + x] = gid
                    } else {
                        let character = Character(UnicodeScalar(byte))
                        guard let gid = legend[character] else {
                            throw LoomTilemapError("unknown ascii tile '\(character)' at \(x),\(y)")
                        }
                        codes[index] = gid
                        gids[start + x] = gid
                    }
                }
            }
            return (width, rows.count, gids)
        }
        for (y, row) in rows.enumerated() {
            var x = 0
            for character in row {
                if let gid = legend[character] {
                    gids[y * width + x] = gid
                } else if character != "." && character != " " {
                    throw LoomTilemapError("unknown ascii tile '\(character)' at \(x),\(y)")
                }
                x += 1
            }
        }
        return (width, rows.count, gids)
    }

    public func encodedGids(layer: Int) -> String {
        guard layers.indices.contains(layer) else { return "" }
        let gids = layers[layer].gids
        guard !gids.isEmpty else { return "" }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        var index = 0
        while index < gids.count {
            let gid = gids[index]
            var end = index + 1
            while end < gids.count && gids[end] == gid { end += 1 }
            Self.appendVarint(UInt32(end - index), to: &bytes)
            Self.appendVarint(gid, to: &bytes)
            index = end
        }
        return Data(bytes).base64EncodedString()
    }

    public static func decodeGids(_ s: String, count: Int) -> [UInt32]? {
        guard count >= 0, count <= maxCells else { return nil }
        if count == 0 { return s.isEmpty ? [] : nil }
        let maxEncoded = (count * 10 + 2) / 3 * 4 + 4
        guard s.utf8.count <= maxEncoded, let data = Data(base64Encoded: s) else { return nil }
        return decodeGids(data, count: count)
    }

    static func decodeGids(_ bytes: Data, count: Int) -> [UInt32]? {
        guard count >= 0, count <= maxCells, bytes.count <= count * 10 else { return nil }
        var gids: [UInt32] = []
        gids.reserveCapacity(min(count, bytes.count))
        var cursor = bytes.startIndex
        while gids.count < count {
            guard let run = readVarint(bytes, &cursor), run > 0, Int(run) <= count - gids.count,
                  let gid = readVarint(bytes, &cursor) else { return nil }
            gids.append(contentsOf: repeatElement(gid, count: Int(run)))
        }
        return cursor == bytes.endIndex ? gids : nil
    }

    static func appendVarint(_ value: UInt32, to bytes: inout [UInt8]) {
        var remaining = value
        while remaining >= 0x80 {
            bytes.append(UInt8(remaining & 0x7F) | 0x80)
            remaining >>= 7
        }
        bytes.append(UInt8(remaining))
    }

    private static func readVarint(_ bytes: Data, _ cursor: inout Int) -> UInt32? {
        var value: UInt32 = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            guard cursor < bytes.endIndex else { return nil }
            let byte = bytes[cursor]
            cursor += 1
            if shift == 28 && byte > 0x0F { return nil }
            value |= UInt32(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }

    static func orientedSlope(_ collision: LoomTileCollision, gid: UInt32) -> LoomTileCollision {
        let missing = LoomTileFlip(gid).apply(collision == .slopeRight ? SIMD2<Float>(0, 0) : SIMD2<Float>(1, 0))
        return missing.x < 0.5 ? .slopeRight : .slopeLeft
    }
}

struct LoomTileFlip {
    var horizontal: Bool
    var vertical: Bool
    var diagonal: Bool

    init(_ gid: UInt32) {
        horizontal = gid & LoomTilemap.flipHorizontal != 0
        vertical = gid & LoomTilemap.flipVertical != 0
        diagonal = gid & LoomTilemap.flipDiagonal != 0
    }

    func apply(_ point: SIMD2<Float>) -> SIMD2<Float> {
        var p = diagonal ? SIMD2(point.y, point.x) : point
        if horizontal { p.x = 1 - p.x }
        if vertical { p.y = 1 - p.y }
        return p
    }
}

package struct LoomTileCodeTable {
    static let collisionBits: UInt32 = 0xFF
    static let strengthBits: UInt32 = 0xF0

    static func code(_ collision: LoomTileCollision) -> UInt32 {
        UInt32(collision.rawValue) | UInt32(collision.strength) << 4
    }
    static let maxDenseGid: UInt32 = 1 << 20

    var dense: [UInt32] = []
    var sparse: [UInt32: UInt32] = [:]
    var triggerNames: [String] = []

    package init(_ map: LoomTilemap, cells: Int = LoomTilemap.maxCells) {
        var entries: [(gid: UInt32, code: UInt32)] = []
        var triggerIndex: [String: UInt32] = [:]
        for (index, tileset) in map.tilesets.enumerated() {
            for (local, info) in tileset.tiles.sorted(by: { $0.key < $1.key }) {
                let wide = UInt64(tileset.firstGid) + UInt64(local)
                guard wide <= UInt64(LoomTilemap.gidMask), wide > 0 else { continue }
                let gid = UInt32(wide)
                guard map.tileset(for: gid)?.index == index else { continue }
                var code = Self.code(info.collision)
                if let trigger = info.trigger, !trigger.isEmpty {
                    let id: UInt32
                    if let existing = triggerIndex[trigger] {
                        id = existing
                    } else {
                        triggerNames.append(trigger)
                        id = UInt32(triggerNames.count)
                        triggerIndex[trigger] = id
                    }
                    code |= id << 8
                }
                if code != 0 { entries.append((gid, code)) }
            }
        }
        dense = [0]
        guard let maxGid = entries.map(\.gid).max() else { return }
        if maxGid < Self.maxDenseGid && Int(maxGid) <= max(4096, cells * 4) {
            dense = [UInt32](repeating: 0, count: Int(maxGid) + 1)
            for entry in entries { dense[Int(entry.gid)] = entry.code }
        } else {
            for entry in entries { sparse[entry.gid] = entry.code }
        }
    }

    var isEmpty: Bool { dense.count <= 1 && sparse.isEmpty }

    func sparseCode(_ masked: UInt32) -> UInt32 {
        sparse.isEmpty ? 0 : sparse[masked] ?? 0
    }


}
