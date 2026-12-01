import LoomAssetWire
import LoomCore

extension LoomAssetValue {
    public init?(_ value: Value, limits: LoomAssetValuePayload.Limits) {
        var remaining = limits.nodes
        guard let result = Self.convert(value, depth: limits.depth, remaining: &remaining) else { return nil }
        self = result
    }

    private static func convert(_ value: Value, depth: Int, remaining: inout Int) -> Self? {
        guard depth >= 0, remaining > 0 else { return nil }
        remaining -= 1
        switch value {
        case .null: return LoomAssetValue.null
        case let .bool(value): return .bool(value)
        case let .int(value): return .int(value)
        case let .double(value): return .double(value)
        case let .string(value): return .string(value)
        case let .spans(value): return .string(value.string)
        case let .list(values):
            guard values.count <= remaining else { return nil }
            var result: [Self] = []
            result.reserveCapacity(values.count)
            for item in values {
                guard let child = convert(item, depth: depth - 1, remaining: &remaining) else { return nil }
                result.append(child)
            }
            return .list(result)
        case let .record(fields):
            guard fields.count <= remaining else { return nil }
            var result: [String: Self] = [:]
            result.reserveCapacity(fields.count)
            for (key, item) in fields {
                guard let child = convert(item, depth: depth - 1, remaining: &remaining),
                      result.updateValue(child, forKey: key) == nil else { return nil }
            }
            return .record(result)
        }
    }

    public var loomValue: Value {
        switch self {
        case .null: return .null
        case let .bool(value): return .bool(value)
        case let .int(value): return .int(value)
        case let .double(value): return .double(value)
        case let .string(value): return .string(value)
        case let .list(values): return .list(values.map(\.loomValue))
        case let .record(fields): return .record(fields.mapValues(\.loomValue))
        }
    }
}
