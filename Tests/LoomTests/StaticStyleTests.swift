import XCTest
import LoomCompiler
@testable import LoomCore
@_spi(LoomBench) import LoomCore

final class StaticStyleTests: XCTestCase {
    private struct Generator {
        var state: UInt64
        mutating func next(_ count: Int) -> Int {
            state = state &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            return Int((state >> 33) % UInt64(count))
        }
    }

    private static let keys: [PropKey] = [
        .tint, .borderColor, .borderWidth, .shadow, .offsetX, .scale, .minWidth, .margin, .marginH, .marginTop,
        .placeholder, .accessibilityLabel, .contentTransition, .animation, .padding, .paddingH, .paddingLeading,
        .paddingV, .cornerRadius, .opacity, .fontSize, .font, .fontWeight, .monospaced, .lineHeight, .background,
        .foreground, .hidden, .align, .spacing, .width, .height, .lineLimit, .textAlign, .text, .spans, .clip,
        .disabled, .grow, .tooltip, .key, .markdown, .columns, .minCellWidth, .selectable, .pixelCenter
    ]

    private static func pick(_ options: [Value], _ g: inout Generator) -> Value {
        options[g.next(options.count)]
    }

    private static func constant(_ key: PropKey, _ g: inout Generator) -> Value {
        let weights: [Value] = [.string("medium"), .string("bold"), .int(11), .string("title")]
        let animations: [Value] = [.double(0), .double(0.25), .record(["duration": .double(0.2), "appear": .string("fade")])]
        let markdown: [Value] = [.bool(true), .string("bold"), .record(["weight": .string("medium"), "color": .string("#abc")])]
        let selections: [Value] = [.bool(true), .string("all"), .string("round"), .bool(false)]
        switch key {
        case .tint, .borderColor, .background, .foreground: return .string(["#ace", "#123456", "clear", "accent", "#10203040", "#fff|#000"][g.next(6)])
        case .align, .textAlign: return .string(["leading", "bottom", "center", "trailing", "natural", "firstTextBaseline"][g.next(6)])
        case .text, .placeholder, .accessibilityLabel, .tooltip, .contentTransition, .key: return .string(["", "a", "hello", "textMorph"][g.next(4)])
        case .fontWeight, .font: return pick(weights, &g)
        case .animation: return pick(animations, &g)
        case .hidden, .clip, .disabled, .monospaced: return .bool(g.next(2) == 0)
        case .width, .height: return g.next(4) == 0 ? .string("50%") : .int(g.next(80))
        case .spans: return .list([.record(["text": .string("span")])])
        case .markdown: return pick(markdown, &g)
        case .selectable, .pixelCenter: return pick(selections, &g)
        default: return .int(g.next(32))
        }
    }

    private struct Fixture {
        let document: Document
        let rows: (inout Generator, Int) -> Value
        let global: (inout Generator) -> Value
    }

    private static func fixture(seed: UInt64) -> Fixture {
        var g = Generator(state: seed)
        var exprs = [Expr(code: [.slot(0)])]
        var rowFields: [(String, PropKey)] = []
        var globalFields: [(String, PropKey)] = []
        let kinds: [NodeKind] = [.rect, .text, .zstack, .vstack, .text, .rect, .text]
        var nodes: [Node] = []
        for index in 0..<kinds.count {
            var props: [Prop] = []
            let constants = g.next(6)
            for _ in 0..<constants {
                let key = keys[g.next(keys.count)]
                props.append(Prop(key, .constant(constant(key, &g))))
            }
            for _ in 0..<g.next(4) {
                let key = keys[g.next(keys.count)]
                let field = "p\(exprs.count)"
                if g.next(3) == 0 {
                    globalFields.append((field, key))
                    exprs.append(Expr(code: [.slot(1), .field(.make(field))]))
                } else {
                    rowFields.append((field, key))
                    exprs.append(Expr(code: [.local(0), .field(.make(field))]))
                }
                props.append(Prop(key, .expr(Int32(exprs.count - 1))))
                for _ in 0..<g.next(3) {
                    let key = keys[g.next(keys.count)]
                    props.append(Prop(key, .constant(constant(key, &g))))
                }
            }
            nodes.append(Node(kind: kinds[index], props: props, children: index == 3 ? [4, 5] : []))
        }
        nodes.append(Node(kind: .forEach, props: [Prop(.items, .expr(0))], children: [0, 1, 2, 3, 6]))
        nodes.append(Node(kind: .vstack, props: [Prop(.spacing, .constant(.int(2)))], children: [7]))
        let rows: (inout Generator, Int) -> Value = { g, count in
            var items: [Value] = []
            for _ in 0..<count {
                var fields: [String: Value] = [:]
                for (name, key) in rowFields { fields[name] = constant(key, &g) }
                items.append(.record(LoomRecord(fields)))
            }
            return .list(items)
        }
        let global: (inout Generator) -> Value = { g in
            var fields: [String: Value] = [:]
            for (name, key) in globalFields { fields[name] = constant(key, &g) }
            return .record(LoomRecord(fields))
        }
        var initial = g
        let document = Document(state: [StateSlot(name: "rows", initial: rows(&initial, 12)), StateSlot(name: "global", initial: global(&initial))],
                                exprs: exprs, nodes: nodes, root: Int32(nodes.count - 1))
        return Fixture(document: document, rows: rows, global: global)
    }

    private struct Snapshot: Equatable {
        var styles: [Style] = []
        var frames: [CGRect] = []
        var stamps: [UInt32] = []
        var nodes: [Int32] = []
    }

    private func snapshot(_ runtime: LoomRuntime) -> Snapshot {
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 2000))
        var result = Snapshot()
        runtime.root.forEachDescendant {
            _ = $0.alignCode
            result.styles.append($0.storedStyle)
            result.frames.append($0.frame)
            result.stamps.append($0.styleStamp)
            result.nodes.append($0.node)
        }
        return result
    }

    func testRandomDocumentsMatchUnsharedApplication() {
        var shared = 0
        for seed in UInt64(6202)..<6266 {
            let fixture = StaticStyleTests.fixture(seed: seed)
            let reference = LoomRuntime(document: fixture.document, trust: .app, sharesStaticStyles: false)
            let candidate = LoomRuntime(document: fixture.document, trust: .app, sharesStaticStyles: true)
            XCTAssertEqual(reference.staticStyleCount, 0)
            var g = Generator(state: seed &* 31)
            for step in 0..<8 {
                if step > 0 {
                    let change = g.next(3)
                    let value = change == 0 ? fixture.global(&g) : fixture.rows(&g, change == 1 ? 12 : 4 + g.next(20))
                    for runtime in [reference, candidate] {
                        runtime.set(change == 0 ? "global" : "rows", value)
                        _ = runtime.flush()
                    }
                }
                let a = snapshot(reference), b = snapshot(candidate)
                guard a == b else { return XCTFail("seed \(seed) step \(step)") }
                XCTAssertEqual(reference.realizedTooltipCount, candidate.realizedTooltipCount)
            }
            shared += candidate.staticStyleCount
        }
        XCTAssertGreaterThan(shared, 64)
    }

    func testRepeatedSitesShareOneAppearancePerSite() {
        for unique in [false, true] {
            let document = LoomBenchStyleFixture.document(unique: unique)
            weak var released: LoomRuntime?
            do {
                let reference = LoomBenchStyleFixture.make(document: document, shared: false)
                let candidate = LoomBenchStyleFixture.make(document: document, shared: true)
                released = candidate
                for version in 0..<6 {
                    if version > 0 {
                        for runtime in [reference, candidate] {
                            runtime.set("rows", .list((0..<40).map { .string("#\(String(format: "%06x", version * 1024 + $0))") }))
                            _ = runtime.flush()
                        }
                    }
                    XCTAssertEqual(snapshot(reference), snapshot(candidate))
                }
                let counts = LoomBenchStyleFixture.counts(candidate)
                let baseline = LoomBenchStyleFixture.counts(reference)
                XCTAssertGreaterThanOrEqual(counts.elements, 400)
                XCTAssertEqual(counts.elements, baseline.elements)
                if unique {
                    XCTAssertEqual(counts.staticStyles, 0)
                    XCTAssertEqual(counts.rareBoxes, baseline.rareBoxes)
                } else {
                    XCTAssertEqual(counts.staticStyles, 10)
                    XCTAssertEqual(baseline.rareBoxes, 400)
                    XCTAssertLessThanOrEqual(counts.rareBoxes, 20)
                }
            }
            XCTAssertNil(released)
        }
    }

    func testSharedAppearanceCopiesOnWrite() throws {
        let document = try Document(data: LoomCompiler.compile("""
        state rows = [1, 2, 3]
        state width = 1
        VStack {
            for row in rows {
                Rect().border("#123456", 2).shadow(radius: 3).frame(width: 40, height: 40).opacity(row == 2 ? 0.5 : 1)
            }
        }
        """).encoded())
        let reference = LoomRuntime(document: document, trust: .app, sharesStaticStyles: false)
        let runtime = LoomRuntime(document: document, trust: .app, sharesStaticStyles: true)
        func rows(_ runtime: LoomRuntime) -> [Element] { runtime.root.children[0].children.flatMap(\.children) }
        let rects = rows(runtime)
        XCTAssertEqual(rects.count, 3)
        XCTAssertEqual(runtime.staticStyleCount, 1)
        let shared = try XCTUnwrap(rects[1].storedStyle.rare)
        XCTAssertTrue(rects[2].storedStyle.rare === shared)
        rects[1].updateStyle { $0.borderWidth = 9 }
        XCTAssertFalse(rects[1].storedStyle.rare === shared)
        XCTAssertTrue(rects[2].storedStyle.rare === shared)
        XCTAssertEqual(rects[1].storedStyle.borderWidth, 9)
        XCTAssertEqual(rects[2].storedStyle.borderWidth, 2)
        XCTAssertEqual(rects[0].storedStyle.borderWidth, 2)
        XCTAssertEqual(shared.v.borderWidth, 2)
        for target in [reference, runtime] {
            target.set("rows", .list([1, 2, 3, 4, 5].map { .int($0) }))
            _ = target.flush()
        }
        let grown = rows(runtime)
        XCTAssertTrue(grown[4].storedStyle.rare === shared)
        XCTAssertEqual(grown[4].storedStyle, rows(reference)[4].storedStyle)
        XCTAssertEqual(grown[2].storedStyle.opacity, 1)
        XCTAssertEqual(grown[1].storedStyle.opacity, 0.5)
    }

    func testOpenCloseReleasesSharedStyles() {
        let document = LoomBenchStyleFixture.document(unique: false)
        var boxes: [() -> RareBox?] = []
        for _ in 0..<24 {
            let runtime = LoomBenchStyleFixture.make(document: document, shared: true)
            var last: RareBox?
            runtime.root.forEachDescendant { if let rare = $0.storedStyle.rare { last = rare } }
            if let box = last {
                boxes.append { [weak box] in box }
            }
            XCTAssertEqual(runtime.staticStyleCount, 10)
        }
        XCTAssertEqual(boxes.count, 24)
        XCTAssertTrue(boxes.allSatisfy { $0() == nil })
    }
}
