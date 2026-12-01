import AppKit
import LoomBenchSupport
import LoomCore
@_spi(LoomTools) import LoomUI

public struct LoomProfileReport: Encodable {
    public struct Phase: Encodable {
        public let name: String
        public let instructions: UInt64?
        public let milliseconds: Double
        public let memoryDeltaBytes: Int
        public let layers: Int
        public let flatLayers: Int
        public let evaluations: Int
        public let renderPasses: Int
        public let elementEvaluations: [String: Int]
        public let dirtyCauses: [String: Int]
        public let renderCauses: [String: Int]
        public let scrollDistance: Double
    }

    public let scenario: String
    public let instrumentationAvailable: Bool
    public let updateSlots: [String]
    public let phases: [Phase]

    public var summary: String {
        phases.map { phase in
            let instructions = phase.instructions.map(String.init) ?? "?"
            return String(format: "%@  %@ instructions  %.2f ms  %d layers (%d flat)  %d evaluations  %+.0f KiB",
                          phase.name, instructions, phase.milliseconds, phase.layers, phase.flatLayers,
                          phase.evaluations, Double(phase.memoryDeltaBytes) / 1024)
        }.joined(separator: "\n")
    }
}

private final class ProfileTrace {
    let diagnostics = LoomDiagnostics()
    var elements: [String: Int] = [:]
    var dirty: [String: Int] = [:]
    var renders: [String: Int] = [:]

    init() {
        diagnostics.onEvaluation = { [weak self] id, count in self?.elements[id, default: 0] += count }
        diagnostics.onDirty = { [weak self] _, flags in
            let names: [(Dirty, String)] = [(.paint, "paint"), (.layout, "layout"), (.children, "children"), (.created, "created"),
                                           (.inserted, "inserted"), (.opacity, "opacity"), (.transform, "transform"), (.moved, "moved")]
            for (flag, name) in names where flags.contains(flag) { self?.dirty[name, default: 0] += 1 }
        }
        diagnostics.onRender = { [weak self] reason in self?.renders[reason, default: 0] += 1 }
    }

    func reset() {
        elements.removeAll()
        dirty.removeAll()
        renders.removeAll()
    }
}

extension LoomDeveloperTools {
    public func profile(_ screen: URL, scenario name: String? = nil) throws -> LoomProfileReport {
        let scenario = try LoomScenarioFile.load(beside: screen).resolve(name)
        let document = try compile(screen)
        return try Self.profile(document, context: context(for: scenario), scenario: scenario, name: name ?? "default", libraries: registry, trust: trust)
    }

    static func profile(_ document: Document, context: LoomUIContext, scenario: LoomScenario, name: String, libraries: LoomLibraries, trust: LoomTrust = .app) throws -> LoomProfileReport {
        let trace = ProfileTrace()

        func make(_ diagnostics: LoomDiagnostics?) throws -> LoomDeveloperSession {
            try LoomDeveloperSession(document, context: context, registry: libraries, scenario: scenario,
                                     diagnostics: diagnostics, recordCalls: false, trust: trust)
        }

        var update = scenario.update
        if update.isEmpty {
            for slot in document.state where !document.secretSlots.contains(document.slot(named: slot.name) ?? -1) {
                let value = scenario.state[slot.name] ?? slot.initial
                switch value {
                case let .bool(value): update[slot.name] = .bool(!value)
                case let .string(value): update[slot.name] = .string(value + " …")
                case let .int(value) where value < Int.max: update[slot.name] = .int(value + 1)
                default: continue
                }
                break
            }
        }

        func scroll(_ session: LoomDeveloperSession) -> Double {
            let view = session.view
            func range(_ element: Element) -> CGFloat {
                switch element.kind {
                case .scroll: return element.maxScrollOffset
                case .hscroll: return max(0, element.contentSize.width - element.frame.width)
                default: return 0
                }
            }
            guard let target = view.elements(where: { range($0) > 0 && view.automationVisible($0) }, limit: 1).first else { return 0 }
            let axis: KeyPath<CGPoint, CGFloat> = target.kind == .hscroll ? \.x : \.y
            let before = target.scrollOffset[keyPath: axis]
            let step: CGFloat = before >= range(target) ? -37 : 37
            for _ in 0..<8 {
                if target.kind == .hscroll { view.scroll(target, byX: step) } else { view.scroll(target, by: step) }
            }
            return abs(Double(target.scrollOffset[keyPath: axis] - before))
        }

        let diagnosticSession = try autoreleasepool { try make(trace.diagnostics) }
        let openTrace = (trace.elements, trace.dirty, trace.renders)
        try diagnosticSession.playScenario()
        trace.reset()
        try diagnosticSession.set(update)
        let updateTrace = (trace.elements, trace.dirty, trace.renders)
        trace.reset()
        _ = scroll(diagnosticSession)
        let scrollTrace = (trace.elements, trace.dirty, trace.renders)

        func sample<T>(_ work: () throws -> T) rethrows -> (T, UInt64?, Double, Int) {
            let memory = LoomBenchCounters.footprintKB()
            let start = CACurrentMediaTime()
            let count = LoomBenchCounters.counters()
            let result = try autoreleasepool(invoking: work)
            CATransaction.flush()
            let end = LoomBenchCounters.counters()
            let elapsed = (CACurrentMediaTime() - start) * 1000
            let instructions = count.flatMap { start in end.map { $0.instructions &- start.instructions } }
            return (result, instructions, elapsed, Int((LoomBenchCounters.footprintKB() - memory) * 1024))
        }

        func phase<T>(_ name: String, _ session: LoomDeveloperSession, _ sample: (T, UInt64?, Double, Int),
                      _ trace: ([String: Int], [String: Int], [String: Int]), before: Int, renderedBefore: Int = 0,
                      distance: Double = 0) -> LoomProfileReport.Phase {
            let layers = session.view.automationLayerCounts()
            return .init(name: name, instructions: sample.1, milliseconds: sample.2, memoryDeltaBytes: sample.3,
                         layers: layers.layers, flatLayers: layers.flat, evaluations: session.view.runtime.stats.evaluations - before,
                         renderPasses: session.view.renderPasses - renderedBefore, elementEvaluations: trace.0, dirtyCauses: trace.1, renderCauses: trace.2, scrollDistance: distance)
        }

        let opened = try sample { try make(nil) }
        let session = opened.0
        let openPhase = phase("open", session, opened, openTrace, before: 0)
        try session.playScenario()
        let beforeUpdate = session.view.runtime.stats.evaluations
        let renderedBeforeUpdate = session.view.renderPasses
        let updated = try sample { try session.set(update) }
        let updatePhase = phase("update", session, updated, updateTrace, before: beforeUpdate, renderedBefore: renderedBeforeUpdate)
        let beforeScroll = session.view.runtime.stats.evaluations
        let renderedBeforeScroll = session.view.renderPasses
        let scrolled = sample { scroll(session) }
        let scrollPhase = phase("scroll", session, scrolled, scrollTrace, before: beforeScroll,
                                renderedBefore: renderedBeforeScroll, distance: scrolled.0)
        return .init(scenario: name, instrumentationAvailable: LoomDiagnostics.isAvailable, updateSlots: update.keys.sorted(),
                     phases: [openPhase, updatePhase, scrollPhase])
    }
}
