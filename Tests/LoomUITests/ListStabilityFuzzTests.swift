import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ListStabilityFuzzTests: XCTestCase {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var seeds: Int { Int(env["LIST_FUZZ_SEEDS"] ?? "") ?? 6 }
    static var firstSeed: UInt64 { UInt64(env["LIST_FUZZ_SEED"] ?? "") ?? 1 }
    static var steps: Int { Int(env["LIST_FUZZ_STEPS"] ?? "") ?? 120 }

    func initial(_ rng: inout FuzzRNG, count: Int, sticky: Double) -> [FuzzItem] {
        (0..<count).map { i in FuzzItem(id: i + 1, h: rng.pick([22, 30, 44, 44, 60, 90, 0.0, 37.5]), sticky: rng.chance(sticky), tint: i % 2) }
    }

    func run(_ name: String, body: (UInt64, inout FuzzRNG) throws -> ListStabilityHarness) rethrows {
        var failures: [String] = []
        var frames = 0, checks = 0
        let start = CACurrentMediaTime()
        for k in 0..<ListStabilityFuzzTests.seeds {
            let seed = ListStabilityFuzzTests.firstSeed + UInt64(k)
            var rng = FuzzRNG(seed: seed)
            let h = try autoreleasepool { try body(seed, &rng) }
            frames += h.frames
            checks += h.checks
            failures += h.failures.prefix(1)
        }
        let line = "\(name): \(ListStabilityFuzzTests.seeds) seeds, \(frames) frames, \(checks) checks, \(failures.count) failing seeds, \(String(format: "%.1f", CACurrentMediaTime() - start)) s"
        print("LIST-FUZZ " + line)
        for f in failures { print("LIST-FUZZ FAIL " + f) }
        XCTAssertTrue(failures.isEmpty, line + "\n" + failures.prefix(12).joined(separator: "\n"))
    }

    func testRandomStreamsTopAnchored() throws {
        try run("top") { seed, rng in
            let h = try ListStabilityHarness(mode: .top, spacing: [0, 0, 4][Int(seed % 3)], seed: seed, initial: initial(&rng, count: rng.int(0...400), sticky: seed % 4 == 0 ? 0.1 : 0))
            h.run(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testRandomStreamsChat() throws {
        try run("chat") { seed, rng in
            let h = try ListStabilityHarness(mode: .chat, spacing: [0, 4][Int(seed % 2)], seed: seed, initial: initial(&rng, count: rng.int(0...200), sticky: 0))
            h.run(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testOpenAtAnchor() throws {
        try run("open") { seed, rng in
            let items = initial(&rng, count: rng.int(20...600), sticky: 0)
            let target = rng.pick(items.filter { $0.h > 0 })
            let h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: [0, 4][Int(seed / 2 % 2)], seed: seed, initial: items, open: (target.id, CGFloat(rng.int(0...520))))
            h.openStream(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testElasticOverscroll() throws {
        try run("elastic") { seed, rng in
            let h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: 0, seed: seed, initial: initial(&rng, count: rng.int(20...300), sticky: 0))
            h.elasticStream(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testElasticOverscrollWithFollowingHostedViews() throws {
        try run("elastic-responsive") { seed, rng in
            let h = try ListStabilityHarness(mode: seed % 2 == 0 ? .top : .chat, spacing: 0, seed: seed, initial: initial(&rng, count: rng.int(20...300), sticky: seed % 3 == 0 ? 0.1 : 0), follows: true)
            h.elasticStream(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testAIChatStreaming() throws {
        try run("aichat") { seed, rng in
            let h = try ListStabilityHarness(mode: .chat, spacing: 0, seed: seed, initial: initial(&rng, count: rng.int(3...60), sticky: 0))
            h.chatStream(&rng, steps: ListStabilityFuzzTests.steps)
            return h
        }
    }

    func testAIChatTraceFixtures() throws {
        let traces = try ListTrace.all(prefix: "ai-chat-")
        var failures: [String] = []
        var frames = 0, checks = 0
        for trace in traces {
            for spacing in [0] {
                let (h, keys) = try ListStabilityHarness.traceHarness(trace, spacing: spacing)
                h.maxFailures = 3
                h.replay(trace: trace, keys: keys)
                frames += h.frames
                checks += h.checks
                failures += h.failures.prefix(2).map { "\(trace.name): \($0)" }
                if h.spacerShort > 0 { print("LIST-FUZZ note \(trace.name): the reading anchor could not be kept in \(h.spacerShort) frames because the trace's spacer leaves no room below (content end)") }
            }
        }
        print("LIST-FUZZ fixtures: \(traces.count) traces x 1 spacing, \(frames) frames, \(checks) checks, \(failures.count) failures")
        for f in failures { print("LIST-FUZZ FAIL " + f) }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }
}
