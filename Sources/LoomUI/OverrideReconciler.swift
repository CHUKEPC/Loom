import Foundation
import LoomCore

public final class LoomOverrideReconciler {
    public enum Outcome: Equatable {
        case current
        case reapplied
        case pending(String)
        case failed(String)
        case skipped(String)
    }

    public static let maxOverrides = 64
    public static let sourceUnavailable = "the new screen's source is not available yet"

    public let resolver: LoomScreenResolver
    public var baseSource: (String) -> String?
    public var bundledDocument: (String) -> Document?
    public var now: () -> Date = Date.init

    public init(resolver: LoomScreenResolver, baseSource: @escaping (String) -> String?, bundledDocument: @escaping (String) -> Document?) {
        self.resolver = resolver
        self.baseSource = baseSource
        self.bundledDocument = bundledDocument
    }

    public func overrideIDs() -> [String] {
        guard let directory = resolver.directory else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let ids = names.filter { $0.hasSuffix(".loom") && !LoomOverrideWatcher.isTemplate($0) && $0 != "components.loom" }
            .map { String($0.dropLast(".loom".count)) }
            .filter { LoomScreenResolver.isValidScreenId($0) }
        return Array(ids.sorted().prefix(LoomOverrideReconciler.maxOverrides))
    }

    public func needsWork(id: String) -> Bool {
        guard resolver.tracksVersions, let current = resolver.currentBase(id: id), !resolver.isLocked(id), let directory = resolver.directory,
              let data = try? resolver.readSource(directory.appendingPathComponent(id + ".loom")) else { return false }
        guard let record = resolver.record(id: id), record.source == LoomOverrideRecord.sha256(data) else { return true }
        if record.state == .failed { return false }
        guard record.state.isActive, let base = record.base else { return true }
        return !base.isSameScreen(as: current)
    }

    public func staleIDs(_ ids: Set<String>? = nil) -> [String] {
        overrideIDs().filter { (ids?.contains($0) ?? true) && needsWork(id: $0) }
    }

    @discardableResult
    public func reconcile(ids: Set<String>? = nil) -> [String: Outcome] {
        var outcomes: [String: Outcome] = [:]
        for id in overrideIDs() where ids?.contains(id) ?? true {
            outcomes[id] = reconcile(id: id)
        }
        return outcomes
    }

    public func reconcile(id: String) -> Outcome {
        guard resolver.tracksVersions, let current = resolver.currentBase(id: id) else { return .skipped("versions are not tracked") }
        guard !resolver.isLocked(id) else { return .skipped("locked screen") }
        guard let directory = resolver.directory else { return .skipped("no override folder") }
        let url = directory.appendingPathComponent(id + ".loom")
        guard let data = try? resolver.readSource(url) else { return .skipped("no readable change") }
        guard resolver.rejection(of: url, data: data) == nil else { return .skipped("the change is not signed") }
        guard let text = String(data: data, encoding: .utf8) else { return .skipped("the change is not UTF-8") }
        let hash = LoomOverrideRecord.sha256(data)
        let stored = resolver.record(id: id)
        let record = stored.flatMap { $0.source == hash ? $0 : nil }
        let sameBase = record?.base.map { $0.isSameScreen(as: current) } ?? false
        if let record, sameBase, record.state.isActive { return .current }
        if let record, record.state == .failed { return .failed(record.reason) }
        guard let newBase = baseSource(id) else {
            return pending(id, record: record, stored: stored, hash: hash, reason: LoomOverrideReconciler.sourceUnavailable)
        }
        guard let bundled = bundledDocument(id) else {
            return pending(id, record: record, stored: stored, hash: hash, reason: "this app has no screen \(id)")
        }
        guard let record, record.base != nil, !record.baseSource.isEmpty,
              let oldBase = LoomTextMerge.reverse(record.diff, appliedTo: text),
              LoomOverrideRecord.sha256(oldBase) == record.baseSource else {
            return pending(id, record: record, stored: stored, hash: hash, reason: "the change's base is unknown, so it can't be merged")
        }
        let candidate: String
        if record.baseSource == LoomOverrideRecord.sha256(newBase) {
            candidate = text
        } else {
            switch LoomTextMerge.merge(base: oldBase, ours: text, theirs: newBase) {
            case let .merged(merged):
                candidate = merged
            case let .conflict(count):
                let parts = count == 1 ? "1 part" : "\(count) parts"
                return pending(id, record: record, stored: stored, hash: hash, reason: "the change conflicts with \(parts) of the new screen")
            case .tooDifferent:
                return pending(id, record: record, stored: stored, hash: hash, reason: "the new screen is too different to merge the change")
            }
        }
        if let problem = resolver.validate(id: id, source: candidate, bundled: bundled) {
            return pending(id, record: record, stored: stored, hash: hash, reason: "the merged screen fails the checks: \(problem)")
        }
        do {
            try resolver.writeOverride(id: id, source: candidate, baseSource: newBase, state: .reapplied)
        } catch {
            return pending(id, record: record, stored: stored, hash: hash, reason: "can't save the merged screen: \(error)")
        }
        return .reapplied
    }

    private func pending(_ id: String, record: LoomOverrideRecord?, stored: LoomOverrideRecord?, hash: String, reason: String) -> Outcome {
        let date = now()
        var next: LoomOverrideRecord
        if let record {
            next = record
        } else {
            next = LoomOverrideRecord(id: id, base: nil, baseSource: "", source: hash, request: stored?.request ?? "", diff: "",
                                      created: stored?.created ?? date, updated: date, state: .pending)
        }
        if let stored, stored == next, stored.state == .pending, stored.reason == reason {
            return .pending(reason)
        }
        next.state = .pending
        next.reason = LoomOverrideRecord.bounded(reason, LoomOverrideRecord.maxReason)
        next.updated = date
        try? resolver.writeRecord(next)
        return .pending(reason)
    }

    public func records() -> [LoomOverrideRecord] {
        overrideIDs().compactMap { resolver.record(id: $0) }
    }

    public func pending() -> [LoomOverrideRecord] {
        records().filter { $0.state == .pending }
    }

    public func previousSource(id: String) -> String? {
        guard let directory = resolver.directory, LoomScreenResolver.isValidScreenId(id),
              let data = try? resolver.readSource(directory.appendingPathComponent(id + ".loom")) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func markRedoRequested(id: String) {
        guard var record = resolver.record(id: id), record.state == .pending else { return }
        let date = now()
        record.redoRequested = date
        record.attempts += 1
        record.updated = date
        try? resolver.writeRecord(record)
    }

    public func markFailed(id: String, reason: String) throws {
        guard var record = resolver.record(id: id) else { throw LoomOverrideError("\(id) has no change waiting to be redone") }
        guard record.state == .pending || record.state == .failed else {
            throw LoomOverrideError("\(id) is \(record.state.rawValue), not waiting to be redone")
        }
        record.state = .failed
        record.reason = LoomOverrideRecord.bounded(reason.isEmpty ? "the redo did not succeed" : reason, LoomOverrideRecord.maxReason)
        record.updated = now()
        try resolver.writeRecord(record)
    }

    public func retry(id: String) throws {
        guard var record = resolver.record(id: id), record.state == .failed else { throw LoomOverrideError("\(id) has no failed change to retry") }
        record.state = .pending
        record.redoRequested = nil
        record.updated = now()
        try resolver.writeRecord(record)
    }
}
