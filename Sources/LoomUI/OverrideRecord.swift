import CommonCrypto
import Foundation

public struct LoomOverrideBase: Equatable {
    public var flavour: String
    public var build: String
    public var revision: Int64
    public var abi: String
    public var screen: String

    public init(flavour: String, build: String, revision: Int64, abi: String, screen: String) {
        self.flavour = flavour
        self.build = build
        self.revision = revision
        self.abi = abi
        self.screen = screen
    }

    public func isSameScreen(as other: LoomOverrideBase) -> Bool {
        flavour == other.flavour && build == other.build && abi == other.abi && screen == other.screen
    }

    public var json: [String: Any] {
        ["flavour": flavour, "build": build, "revision": NSNumber(value: revision), "abi": abi, "screen": screen]
    }

    public init?(json: Any?) {
        guard let object = json as? [String: Any],
              let flavour = object["flavour"] as? String, let build = object["build"] as? String,
              let abi = object["abi"] as? String, let screen = object["screen"] as? String,
              let revision = (object["revision"] as? NSNumber)?.int64Value else { return nil }
        let fields = [flavour, build, abi, screen]
        guard fields.allSatisfy({ $0.utf8.count <= 128 }) else { return nil }
        self.init(flavour: flavour, build: build, revision: revision, abi: abi, screen: screen)
    }

    public var summary: String {
        var parts = ["\(flavour) \(build)"]
        parts.append(revision > 0 ? "Loom r\(revision)" : "app screens")
        parts.append("ABI \(abi.prefix(12))")
        if !screen.isEmpty { parts.append("screen \(screen.prefix(12))") }
        return parts.joined(separator: ", ")
    }
}

public struct LoomOverrideVersioning {
    public var flavour: String
    public var build: String
    public var abi: String
    public var revision: () -> Int64
    public var screen: (String) -> String

    public init(flavour: String, build: String, abi: String, revision: @escaping () -> Int64 = { 0 }, screen: @escaping (String) -> String = { _ in "" }) {
        self.flavour = flavour
        self.build = build
        self.abi = abi
        self.revision = revision
        self.screen = screen
    }

    public func base(id: String) -> LoomOverrideBase {
        LoomOverrideBase(flavour: flavour, build: build, revision: revision(), abi: abi, screen: screen(id))
    }
}

public struct LoomOverrideRecord: Equatable {
    public enum State: String, CaseIterable {
        case current
        case reapplied
        case pending
        case failed

        public var isActive: Bool { self == .current || self == .reapplied }
    }

    public static let format = "loom-override-record-v1"
    public static let fileExtension = "record"
    public static let maxBytes = 3 << 20
    public static let maxRequest = 4_000
    public static let maxReason = 1_000

    public var id: String
    public var base: LoomOverrideBase?
    public var baseSource: String
    public var source: String
    public var request: String
    public var diff: String
    public var created: Date
    public var updated: Date
    public var state: State
    public var reason: String
    public var redoRequested: Date?
    public var attempts: Int

    public init(id: String, base: LoomOverrideBase?, baseSource: String, source: String, request: String, diff: String, created: Date, updated: Date, state: State, reason: String = "", redoRequested: Date? = nil, attempts: Int = 0) {
        self.id = id
        self.base = base
        self.baseSource = baseSource
        self.source = source
        self.request = LoomOverrideRecord.bounded(request, LoomOverrideRecord.maxRequest)
        self.diff = diff
        self.created = created
        self.updated = updated
        self.state = state
        self.reason = LoomOverrideRecord.bounded(reason, LoomOverrideRecord.maxReason)
        self.redoRequested = redoRequested
        self.attempts = attempts
    }

    static func bounded(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.suffix(limit))
    }

    public static func joinRequests(_ previous: String, _ next: String) -> String {
        let trimmed = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return previous }
        guard !previous.isEmpty else { return bounded(trimmed, maxRequest) }
        if previous.hasSuffix(trimmed) { return previous }
        return bounded(previous + "\n" + trimmed, maxRequest)
    }

    public static func sha256(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA256(bytes.baseAddress, CC_LONG(bytes.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(_ text: String) -> String {
        sha256(Data(text.utf8))
    }

    private static func stamp(_ date: Date) -> NSNumber {
        NSNumber(value: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    private static func date(_ value: Any?) -> Date? {
        (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    }

    public var json: [String: Any] {
        var object: [String: Any] = [
            "format": LoomOverrideRecord.format,
            "id": id,
            "baseSource": baseSource,
            "source": source,
            "request": request,
            "diff": diff,
            "created": LoomOverrideRecord.stamp(created),
            "updated": LoomOverrideRecord.stamp(updated),
            "state": state.rawValue,
            "reason": reason,
            "attempts": attempts,
        ]
        object["base"] = base?.json
        object["redoRequested"] = redoRequested.map(LoomOverrideRecord.stamp)
        return object
    }

    public func encoded() throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        guard data.count <= LoomOverrideRecord.maxBytes else { throw LoomOverrideError("the change record is over \(LoomOverrideRecord.maxBytes) bytes") }
        return data
    }

    public init(data: Data) throws {
        guard data.count <= LoomOverrideRecord.maxBytes,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["format"] as? String == LoomOverrideRecord.format,
              let id = object["id"] as? String, LoomScreenResolver.isValidScreenId(id),
              let baseSource = object["baseSource"] as? String, let source = object["source"] as? String,
              let request = object["request"] as? String, let diff = object["diff"] as? String,
              let created = LoomOverrideRecord.date(object["created"]), let updated = LoomOverrideRecord.date(object["updated"]),
              let state = (object["state"] as? String).flatMap(State.init(rawValue:)) else {
            throw LoomOverrideError("not a Loom change record")
        }
        let base = object["base"].flatMap { LoomOverrideBase(json: $0) }
        self.init(id: id, base: base, baseSource: baseSource, source: source, request: request, diff: diff, created: created, updated: updated,
                  state: state, reason: object["reason"] as? String ?? "", redoRequested: LoomOverrideRecord.date(object["redoRequested"]),
                  attempts: (object["attempts"] as? NSNumber)?.intValue ?? 0)
    }

    private static let reportDateFormatter = ISO8601DateFormatter()
    private static let reportDateLock = NSLock()

    private static func reportDate(_ date: Date) -> String {
        reportDateLock.lock()
        defer { reportDateLock.unlock() }
        return reportDateFormatter.string(from: date)
    }

    public var report: [String: Any] {
        var out: [String: Any] = [
            "id": id,
            "state": state.rawValue,
            "request": request,
            "changed": Self.reportDate(updated),
            "made": Self.reportDate(created),
        ]
        out["base"] = base?.json ?? "unknown"
        if !reason.isEmpty { out["reason"] = reason }
        if attempts > 0 { out["redoAttempts"] = attempts }
        return out
    }
}
