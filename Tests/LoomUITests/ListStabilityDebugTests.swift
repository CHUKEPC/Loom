import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ListStabilityDebugTests: XCTestCase {
    func testDebugStream() throws {
        guard let spec = ProcessInfo.processInfo.environment["LIST_DEBUG"] else { throw XCTSkip("debug only") }
        let parts = spec.split(separator: ":")
        let kind = String(parts[0]), seed = UInt64(parts[1])!
        var rng = FuzzRNG(seed: seed)
        let t = ListStabilityFuzzTests()
        let h: ListStabilityHarness
        switch kind {
        case "open":
            let items = t.initial(&rng, count: rng.int(20...600), sticky: 0)
            let target = rng.pick(items.filter { $0.h > 0 })
            h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: [0, 4][Int(seed / 2 % 2)], seed: seed, initial: items, open: (target.id, CGFloat(rng.int(0...520))))
            h.maxFailures = 1
            h.openStream(&rng, steps: ListStabilityFuzzTests.steps)
        case "top":
            h = try ListStabilityHarness(mode: .top, spacing: [0, 0, 4][Int(seed % 3)], seed: seed, initial: t.initial(&rng, count: rng.int(0...400), sticky: seed % 4 == 0 ? 0.1 : 0))
            h.maxFailures = 1
            h.run(&rng, steps: ListStabilityFuzzTests.steps)
        case "elastic":
            h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: 0, seed: seed, initial: t.initial(&rng, count: rng.int(20...300), sticky: 0))
            h.maxFailures = 1
            h.elasticStream(&rng, steps: ListStabilityFuzzTests.steps)
        case "chat":
            h = try ListStabilityHarness(mode: .chat, spacing: [0, 4][Int(seed % 2)], seed: seed, initial: t.initial(&rng, count: rng.int(0...200), sticky: 0))
            h.maxFailures = 1
            h.run(&rng, steps: ListStabilityFuzzTests.steps)
        default:
            h = try ListStabilityHarness(mode: .chat, spacing: 0, seed: seed, initial: t.initial(&rng, count: rng.int(3...60), sticky: 0))
            h.maxFailures = 1
            h.chatStream(&rng, steps: ListStabilityFuzzTests.steps)
        }
        print("DEBUG failures", h.failures)
        print("DEBUG trace", h.trace.suffix(12))
        print("DEBUG offset", h.scroll.scrollOffset.y, "max", h.maxOffset, "presented", h.presentedOffset)
        if let fe = h.list {
            for row in fe.children {
                guard let id = h.id(of: row), id < 3 || row.locals.last?.asInt ?? 99 < 3, let l = h.topLayer(row) else { continue }
                print("DEBUG row", id, "index", row.locals.last?.asInt ?? -1, "model", h.modelFrame(id) ?? .zero, "layer", l.frame, "pres", h.screenFrame(l), "anims", (l.animationKeys() ?? []).map { k in "\(k) \((l.animation(forKey: k) as? CABasicAnimation)?.keyPath ?? "") from \((l.animation(forKey: k) as? CABasicAnimation)?.fromValue ?? "") begin \(l.animation(forKey: k)!.beginTime)" })
            }
            print("DEBUG list offsets", fe.rowOffsets.prefix(62).suffix(5), "t", h.t)
        }
    }

    func testDebugTrace() throws {
        guard let name = ProcessInfo.processInfo.environment["LIST_DEBUG_TRACE"] else { throw XCTSkip("debug only") }
        let trace = try ListTrace.load(name)
        let (h, keys) = try ListStabilityHarness.traceHarness(trace, spacing: 0)
        h.maxFailures = 1
        setenv("LIST_DEBUG", "1", 1)
        func dump(_ l: CALayer, _ depth: Int) {
            for k in l.animationKeys() ?? [] {
                let a = l.animation(forKey: k)!
                print(String(repeating: " ", count: depth), "anim", k, (a as? CABasicAnimation)?.keyPath ?? "", "begin", a.beginTime, "dur", a.duration, "from", (a as? CABasicAnimation)?.fromValue ?? "")
            }
            for s in l.sublayers ?? [] { dump(s, depth + 1) }
        }
        print("t", h.t, "offset", h.scroll.scrollOffset.y, "max", h.maxOffset, "content pos", (h.scroll.renderObject as! ScrollLayer).content.position)
        dump(h.view.content, 0)
        h.replay(trace: trace, keys: keys)
        print(h.failures)
        print(h.trace.suffix(5))
        dump(h.view.content, 0)
    }
}
