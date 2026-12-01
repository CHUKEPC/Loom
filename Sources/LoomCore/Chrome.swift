public struct LoomBarButtonSpec: Equatable {
    public enum Kind: Equatable {
        case image(String)
        case text(String)

        public var isText: Bool {
            if case .text = self { return true }
            return false
        }
    }

    public let id: String
    public let kind: Kind
    public let label: String?
    public let hidden: Bool
    public let enabled: Bool
    public let menu: Bool

    public init(id: String, kind: Kind, label: String? = nil, hidden: Bool = false, enabled: Bool = true, menu: Bool = false) {
        self.id = id
        self.kind = kind
        self.label = label
        self.hidden = hidden
        self.enabled = enabled
        self.menu = menu
    }

    public static func parse(_ value: Value?) -> [LoomBarButtonSpec] {
        guard case let .list(items)? = value else { return [] }
        var specs: [LoomBarButtonSpec] = []
        var seen = Set<String>()
        for (index, item) in items.enumerated() {
            guard case let .record(record) = item else { continue }
            let kind: Kind
            if let title = record["title"]?.asString {
                kind = .text(title)
            } else if let image = record["image"]?.asString {
                kind = .image(image)
            } else {
                continue
            }
            let id = record["id"]?.asString ?? "\(index)"
            guard seen.insert(id).inserted else { continue }
            specs.append(LoomBarButtonSpec(
                id: id,
                kind: kind,
                label: record["label"]?.asString,
                hidden: record["hidden"]?.isTruthy ?? false,
                enabled: record["enabled"]?.isTruthy ?? true,
                menu: record["menu"]?.isTruthy ?? false
            ))
        }
        return specs
    }

    public static func sameButtons(_ a: [LoomBarButtonSpec], _ b: [LoomBarButtonSpec]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.kind.isText == $1.kind.isText && $0.menu == $1.menu }
    }
}

public struct LoomSectionsSpec: Equatable {
    public let titles: [String]
    public let selected: Int
    public let label: String?
    public let ids: [String]?

    public init(titles: [String], selected: Int = 0, label: String? = nil, ids: [String]? = nil) {
        self.titles = titles
        self.selected = titles.isEmpty ? 0 : max(0, min(selected, titles.count - 1))
        self.label = label
        self.ids = ids.flatMap { $0.count == titles.count ? $0 : nil }
    }

    public static func parse(_ value: Value?) -> LoomSectionsSpec? {
        guard case let .record(record)? = value, case let .list(items)? = record["titles"] else { return nil }
        let titles = items.compactMap { $0.asString }
        guard !titles.isEmpty else { return nil }
        return LoomSectionsSpec(
            titles: titles,
            selected: record["selected"]?.asInt ?? 0,
            label: record["label"]?.asString,
            ids: record["ids"]?.asList.map { $0.map { $0.text } }
        )
    }

    public static func reselect(previous: [String], selected: Int, in ids: [String]) -> Int {
        guard !ids.isEmpty else { return 0 }
        guard previous.indices.contains(selected) else { return min(max(0, selected), ids.count - 1) }
        for index in stride(from: selected, through: 0, by: -1) {
            if let found = ids.firstIndex(of: previous[index]) {
                return found
            }
        }
        return ids.count - 1
    }

    public static func selecting(_ index: Int, in value: Value?) -> Value {
        guard case var .record(record)? = value else { return .record(["selected": .int(index)]) }
        record["selected"] = .int(index)
        return .record(record)
    }
}
