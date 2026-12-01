import CoreGraphics
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class StackShrinkOrderTests: XCTestCase {
    func testRandomizedStacksMatchTheQuadraticShrinkPass() throws {
        XCTAssertEqual(String(try ShrinkOrderFixture.combined(seeds: 0..<100), radix: 16), "59473b992b6b2267")
    }

    func testWideStackShrinksInLinearTime() throws {
        let doc = try LoomCompiler.compile(ShrinkOrderFixture.wide(count: 20_000))
        let rt = LoomRuntime(document: doc)
        let le = LayoutEngine(measurer: ShrinkOrderFixture.Measurer())
        let start = Date()
        le.layout(rt.root, in: CGSize(width: 900, height: 100_000))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual(rt.root.children.count, 20_000)
    }
}

enum ShrinkOrderFixture {
    struct RNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            let n = CGFloat(element.style.text.utf8.count) * 7.3
            if n <= maxWidth { return CGSize(width: n, height: 17) }
            return CGSize(width: maxWidth, height: 17 * (n / max(1, maxWidth)).rounded(.up))
        }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    static let priorities = ["", "", ".priority(1)", ".priority(2)", ".priority(-1)", ".priority(0.5)", ".priority(1)", ".priority(3)"]

    static func text(_ r: inout RNG) -> String {
        "Text(\"\(String(repeating: "a", count: 1 + r.int(40)))\")"
    }

    static func shrinkable(_ r: inout RNG, depth: Int) -> String {
        var s: String
        switch r.int(7) {
        case 0 where depth < 2:
            s = "HStack(spacing: \(r.int(9))) { \((0..<(1 + r.int(4))).map { _ in child(&r, depth: depth + 1) }.joined(separator: " ")) }"
        case 1 where depth < 2:
            s = "VStack(spacing: 2) { \((0..<(1 + r.int(3))).map { _ in child(&r, depth: depth + 1) }.joined(separator: " ")) }"
        case 2:
            s = text(&r) + ".frame(minWidth: \(r.int(80)))"
        case 3:
            s = text(&r) + ".frame(maxWidth: \(r.int(120)))"
        case 4:
            s = text(&r) + ".padding(h: \(r.int(12)))"
        default:
            s = text(&r)
        }
        return s + priorities[r.int(priorities.count)]
    }

    static func child(_ r: inout RNG, depth: Int) -> String {
        switch r.int(14) {
        case 0: return "Image(\"x\")"
        case 1: return "Rect().fill(.accent).frame(width: \(r.int(60)), height: 8)"
        case 2: return "Spacer()"
        case 3: return "Spacer().frame(width: \(r.int(10)))"
        case 4: return text(&r) + ".grow(\(1 + r.int(2)))"
        case 5: return text(&r) + ".frame(maxWidth: .infinity)"
        default: return shrinkable(&r, depth: depth)
        }
    }

    static func source(seed: UInt64) -> (source: String, width: CGFloat) {
        var r = RNG(state: seed)
        var rows: [String] = []
        for _ in 0..<(4 + r.int(8)) {
            let n: Int
            switch r.int(10) {
            case 0: n = 40 + r.int(160)
            case 1: n = 12 + r.int(20)
            default: n = 1 + r.int(8)
            }
            let kids = (0..<n).map { _ in r.int(5) == 0 ? child(&r, depth: 0) : shrinkable(&r, depth: 0) }
            rows.append("HStack(spacing: \(r.int(9))) { \(kids.joined(separator: " ")) }")
        }
        return ("VStack(spacing: 1) { \(rows.joined(separator: " ")) }", CGFloat(r.int(700)) + CGFloat(r.int(10)) / 10)
    }

    static func wide(count: Int) -> String {
        let kids = (0..<count).map { i in "Text(\"\(String(repeating: "a", count: 1 + i % 13))\")\(i % 3 == 0 ? ".priority(\(i % 5))" : "")" }
        return "HStack(spacing: 1) { \(kids.joined(separator: " ")) }"
    }

    static func digest(_ source: String, width: CGFloat) throws -> UInt64 {
        let doc = try LoomCompiler.compile(source)
        let rt = LoomRuntime(document: doc)
        let le = LayoutEngine(measurer: Measurer())
        le.layout(rt.root, in: CGSize(width: width, height: 100_000))
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(_ v: CGFloat) {
            var bits = Double(v).bitPattern
            for _ in 0..<8 {
                hash = (hash ^ (bits & 0xFF)) &* 0x0000_0100_0000_01B3
                bits >>= 8
            }
        }
        func walk(_ e: Element) {
            mix(e.frame.minX)
            mix(e.frame.minY)
            mix(e.frame.width)
            mix(e.frame.height)
            e.children.forEach(walk)
        }
        walk(rt.root)
        return hash
    }

    static func combined(seeds: Range<UInt64>) throws -> UInt64 {
        var hash: UInt64 = 0
        for seed in seeds {
            let (source, width) = source(seed: seed)
            hash = (hash &* 31) ^ (try digest(source, width: width))
        }
        hash = (hash &* 31) ^ (try digest(wide(count: 3000), width: 900))
        return hash
    }
}
