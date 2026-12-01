import LoomTiledImport
import XCTest
@testable import LoomGame

struct GameFuzzRandom: RandomNumberGenerator {
    var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x2545_F491_4F6C_DD1D }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(bitPattern: Int64(range.upperBound &- range.lowerBound)) &+ 1
        return span == 0 ? Int(truncatingIfNeeded: next()) : range.lowerBound &+ Int(truncatingIfNeeded: next() % span)
    }

    mutating func chance(_ percent: Int) -> Bool { int(0...99) < percent }

    static let ints: [Int] = [0, -1, 1, 2, 3, 7, 64, 4095, 4096, 4097, 1 << 20, (1 << 20) + 1, Int(Int32.max), Int(Int32.min), Int.max, Int.min, Int.max / 2]
    static let doubles: [Double] = [0, -0.0, 1e-300, 1e9, 1e18, 9.3e18, -9.3e18, 1e300, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .infinity, -.infinity, .nan]
    static let floats: [Float] = [0, 1, -1, 1e-30, 1e7, 1e30, .greatestFiniteMagnitude, .infinity, -.infinity, .nan]

    mutating func size() -> Int { chance(85) ? int(0...24) : GameFuzzRandom.ints[int(0...(GameFuzzRandom.ints.count - 1))] }
    mutating func extremeInt() -> Int { chance(60) ? int(-20...200) : GameFuzzRandom.ints[int(0...(GameFuzzRandom.ints.count - 1))] }
    mutating func double() -> Double { chance(60) ? Double(int(-1000...1000)) / 10 : GameFuzzRandom.doubles[int(0...(GameFuzzRandom.doubles.count - 1))] }
    mutating func float() -> Float { chance(70) ? Float(int(-300...300)) / 100 : GameFuzzRandom.floats[int(0...(GameFuzzRandom.floats.count - 1))] }

    mutating func gid() -> UInt32 {
        switch int(0...5) {
        case 0: return 0
        case 1: return UInt32(truncatingIfNeeded: next())
        default: return UInt32(int(1...40)) | (chance(20) ? UInt32(int(0...7)) << 29 : 0)
        }
    }
}

final class GameAdmissionFuzzTests: XCTestCase {
    func randomMap(_ r: inout GameFuzzRandom) -> LoomTilemap {
        let width = r.size(), height = r.size()
        var tilesets: [LoomTileset] = []
        for _ in 0..<r.int(0...3) {
            var tiles: [UInt32: LoomTileInfo] = [:]
            for _ in 0..<r.int(0...10) {
                let collisions: [LoomTileCollision] = [.none, .solid, .oneWay, .slopeLeft, .slopeRight, .custom]
                let shapes = (0..<r.int(0...2)).map { _ in LoomTilePolygon((0..<r.int(0...10)).map { _ in SIMD2(r.float(), r.float()) }) }
                tiles[UInt32(r.int(0...40))] = LoomTileInfo(collision: collisions[r.int(0...5)], shapes: shapes, trigger: r.chance(30) ? "t\(r.int(0...3))" : nil)
            }
            tilesets.append(LoomTileset(firstGid: r.chance(80) ? UInt32(r.int(1...20)) : r.gid(), image: "a", imageWidth: r.extremeInt(), imageHeight: r.extremeInt(),
                                        tileWidth: r.extremeInt(), tileHeight: r.extremeInt(), columns: r.extremeInt(), tileCount: r.extremeInt(),
                                        margin: r.extremeInt(), spacing: r.extremeInt(), tiles: tiles))
        }
        var layers: [LoomTileLayer] = []
        for i in 0..<r.int(0...3) {
            let lw = r.chance(70) ? width : r.size(), lh = r.chance(70) ? height : r.size()
            let expected = lw > 0 && lh > 0 && lw <= 64 && lh <= 64 ? lw * lh : r.int(0...16)
            let count = r.chance(80) ? expected : max(0, expected + r.int(-3...3))
            layers.append(LoomTileLayer(name: "l\(i)", width: lw, height: lh, gids: (0..<count).map { _ in r.gid() }, collides: r.chance(80)))
        }
        return LoomTilemap(width: width, height: height, tileWidth: r.extremeInt(), tileHeight: r.extremeInt(), tilesets: tilesets, layers: layers)
    }

    func testRandomTilemapsBuildCollidersAndGridsInBounds() {
        var cases = 0
        for seed in 0..<60_000 {
            var r = GameFuzzRandom(UInt64(seed))
            var map = randomMap(&r)
            let region = LoomTileRect(x: r.extremeInt(), y: r.extremeInt(), width: r.extremeInt(), height: r.extremeInt())
            let colliders = r.chance(50) ? map.colliders() : map.colliders(region: region)
            for rect in colliders.solids + colliders.oneWays {
                XCTAssertTrue(rect.x >= 0 && rect.y >= 0 && rect.width > 0 && rect.height > 0 && rect.x + rect.width <= map.width && rect.y + rect.height <= map.height)
            }
            cases += 1
            let grid = map.blockedGrid()
            XCTAssertTrue(grid.isEmpty || grid.count == map.width * map.height)
            cases += 1
            for _ in 0..<4 {
                _ = map.collision(r.extremeInt(), r.extremeInt())
                map.setGid(layer: r.int(-1...4), x: r.extremeInt(), y: r.extremeInt(), gid: r.gid())
                _ = map.layers.first?.gid(r.extremeInt(), r.extremeInt())
                _ = map.info(for: r.gid())
                _ = map.tilesets.first?.sourceRect(local: r.gid())
                cases += 1
            }
            if !map.layers.isEmpty {
                let layer = r.int(0...(map.layers.count - 1))
                let encoded = map.encodedGids(layer: layer)
                if map.layers[layer].hasValidExtent {
                    XCTAssertEqual(LoomTilemap.decodeGids(encoded, count: map.layers[layer].gids.count), map.layers[layer].gids)
                }
                cases += 1
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 300_000)
    }

    func testRandomGidStreamsAndTiledDocumentsAreRejectedCleanly() {
        var cases = 0
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        for seed in 0..<100_000 {
            var r = GameFuzzRandom(UInt64(seed) &+ 99)
            let count = r.chance(80) ? r.int(0...64) : r.extremeInt()
            let text: String
            if r.chance(50) {
                var bytes: [UInt8] = []
                for _ in 0..<r.int(0...40) { bytes.append(UInt8(truncatingIfNeeded: r.next())) }
                text = Data(bytes).base64EncodedString()
            } else {
                text = String((0..<r.int(0...60)).map { _ in alphabet[r.int(0...(alphabet.count - 1))] })
            }
            if let gids = LoomTilemap.decodeGids(text, count: count) { XCTAssertEqual(gids.count, count) }
            cases += 1
        }
        let base = """
        {"width":4,"height":3,"tilewidth":16,"tileheight":16,"orientation":"orthogonal","infinite":false,
         "tilesets":[{"firstgid":1,"image":"t.png","imagewidth":64,"imageheight":64,"tilewidth":16,"tileheight":16,"columns":4,"tilecount":16,
           "tiles":[{"id":1,"properties":[{"name":"collision","type":"string","value":"solid"}]}]}],
         "layers":[{"type":"tilelayer","name":"g","width":4,"height":3,"data":[0,1,2,0,2,2,2,2,1,1,1,1],"visible":true,"opacity":1,"parallaxx":1,"parallaxy":1}]}
        """
        let tokens = ["4", "3", "16", "1", "0", "-1", "1e300", "4096", "99999999999", "-9223372036854775808", "\"x\"", "null", "true", "[]", "{}", "1.5e38", "NaN"]
        let numberPattern = try! NSRegularExpression(pattern: "-?[0-9]+(\\.[0-9]+)?")
        let matches = numberPattern.matches(in: base, range: NSRange(base.startIndex..., in: base))
        for seed in 0..<20_000 {
            var r = GameFuzzRandom(UInt64(seed) &+ 7)
            var text = base
            for _ in 0..<r.int(1...4) {
                let m = matches[r.int(0...(matches.count - 1))]
                guard let range = Range(m.range, in: text), text.indices.contains(range.lowerBound) else { continue }
                text.replaceSubrange(range, with: tokens[r.int(0...(tokens.count - 1))])
            }
            if let map = try? LoomTiled.parse(text) {
                _ = map.colliders()
                _ = map.blockedGrid()
            }
            cases += 1
        }
        XCTAssertGreaterThanOrEqual(cases, 120_000)
    }

    func testRandomPathfindingSpritesAndClocks() {
        var cases = 0
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        for seed in 0..<60_000 {
            var r = GameFuzzRandom(UInt64(seed) &+ 1234)
            let width = r.chance(90) ? r.int(0...32) : r.extremeInt(), height = r.chance(90) ? r.int(0...32) : r.extremeInt()
            let expected = width > 0 && height > 0 && width <= 64 && height <= 64 ? width * height : r.int(0...8)
            let blocked = (0..<(r.chance(85) ? expected : max(0, expected + r.int(-2...2)))).map { _ in UInt8(r.chance(25) ? 1 : 0) }
            func point() -> SIMD2<Int32> { SIMD2(Int32(clamping: r.chance(85) ? r.int(-1...max(0, width)) : r.extremeInt()), Int32(clamping: r.chance(85) ? r.int(-1...max(0, height)) : r.extremeInt())) }
            let from = point(), to = point()
            if finder.findPath(width: width, height: height, blocked: blocked, from: from, to: to, diagonal: r.chance(50), smooth: r.chance(50), maxExpanded: r.chance(90) ? 1 << 12 : r.extremeInt(), into: &path) {
                XCTAssertEqual(path.first, from)
                XCTAssertEqual(path.last, to)
                for p in path { XCTAssertTrue(p.x >= 0 && p.y >= 0 && Int(p.x) < width && Int(p.y) < height) }
            }
            _ = LoomGridPathfinder.lineIsClear(width: width, height: height, blocked: blocked, from: point(), to: point())
            cases += 2

            let clips = (0..<r.int(0...3)).map { i in
                LoomSpriteClip(name: "c\(i)", frames: (0..<r.int(0...5)).map { _ in Int32(clamping: r.extremeInt()) }, fps: r.float(), loop: r.chance(50), next: r.chance(30) ? "c0" : nil,
                               events: r.chance(30) ? [LoomSpriteEvent(frame: Int32(clamping: r.extremeInt()), name: "e")] : [])
            }
            let sheet = LoomSpriteSheet(image: "s", frameWidth: r.extremeInt(), frameHeight: r.extremeInt(), columns: r.extremeInt(), margin: r.extremeInt(), spacing: r.extremeInt(), clips: clips)
            let rect = sheet.sourceRect(frame: Int32(clamping: r.extremeInt()))
            XCTAssertTrue(rect.width >= 0 && rect.height >= 0)
            var animator = LoomSpriteAnimator(clip: r.int(-1...3))
            animator.play(r.int(-2...4), restart: r.chance(50))
            animator.seek(r.double(), sheet: sheet)
            for _ in 0..<3 { _ = animator.advance(r.double(), sheet: sheet, event: { _, _ in }, ended: { _ in }) }
            _ = animator.frame(in: sheet)
            animator.start(sheet) { _, _ in }
            cases += 2

            var clock = LoomFixedClock(hz: r.extremeInt(), maxSteps: r.extremeInt())
            clock.setHz(r.extremeInt())
            clock.setTimeScale(r.double())
            clock.maxSteps = r.extremeInt()
            XCTAssertGreaterThanOrEqual(clock.maxSteps, 1)
            for _ in 0..<3 { XCTAssertLessThanOrEqual(clock.advance(r.double()), max(1, clock.maxSteps)) }
            _ = LoomFixedClock.ticksEvery(hz: r.extremeInt(), tickHz: r.double())
            cases += 1
        }
        XCTAssertGreaterThanOrEqual(cases, 300_000)
    }

    func testRandomNavMeshes() {
        var cases = 0
        var path: [SIMD3<Float>] = []
        for seed in 0..<8_000 {
            var r = GameFuzzRandom(UInt64(seed) &+ 555)
            let polygons = (0..<r.int(0...12)).map { _ in
                (0..<r.int(0...20)).map { _ in SIMD3(r.chance(90) ? Float(r.int(-20...20)) : r.float(), r.chance(90) ? 0 : r.float(), r.chance(90) ? Float(r.int(-20...20)) : r.float()) }
            }
            let mesh = LoomNavMesh(polygons: polygons, climb: r.float(), weld: r.float())
            for _ in 0..<6 {
                let p = SIMD3(r.float() * 10, r.float(), r.float() * 10), q = SIMD3(r.float() * 10, r.float(), r.float() * 10)
                let i = r.int(-2...(mesh.polygonCount + 2))
                _ = mesh.centroid(i)
                _ = mesh.neighbours(of: i)
                _ = mesh.height(of: i, x: p.x, z: p.z)
                _ = mesh.polygon(at: p, maxDistance: r.float())
                _ = mesh.nearest(q, maxDistance: r.float())
                _ = mesh.findPath(from: p, to: q, into: &path)
                cases += 1
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 40_000)
    }
}
