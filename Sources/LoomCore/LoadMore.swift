import CoreGraphics

public struct LoomLoadMore: Equatable {
    public var id: String
    public var threshold: CGFloat
    public var hasMore: Bool
    public var loading: Bool
    public var token: Value

    public static let defaultThreshold: CGFloat = 1500

    public init(id: String, threshold: CGFloat = LoomLoadMore.defaultThreshold, hasMore: Bool = true, loading: Bool = false, token: Value = .null) {
        self.id = id
        self.threshold = threshold
        self.hasMore = hasMore
        self.loading = loading
        self.token = token
    }

    public init?(_ value: Value, fallbackId: String) {
        guard case let .record(r) = value else { return nil }
        if let enabled = r["enabled"], !enabled.isTruthy { return nil }
        id = r["id"]?.asString ?? fallbackId
        threshold = r["threshold"]?.asDouble.map { CGFloat($0) } ?? LoomLoadMore.defaultThreshold
        hasMore = r["hasMore"]?.isTruthy ?? true
        loading = r["loading"]?.isTruthy ?? false
        token = r["token"] ?? .null
    }
}

public struct LoomLoadMoreGate {
    private var inFlight: Value?
    private var sawLoading = false

    public init() {}

    public var isInFlight: Bool { inFlight != nil }

    public mutating func fire(_ pager: LoomLoadMore, remaining: CGFloat) -> Bool {
        if pager.loading {
            sawLoading = true
            return false
        }
        if sawLoading {
            sawLoading = false
            inFlight = nil
        }
        if let token = inFlight {
            guard token != pager.token else { return false }
            inFlight = nil
        }
        guard pager.hasMore, remaining <= pager.threshold else { return false }
        inFlight = pager.token
        return true
    }
}
