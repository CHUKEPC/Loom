struct ListProjection {
    enum SortDomain {
        case numbers, strings

        init?(_ value: Value) {
            switch value {
            case .int: self = .numbers
            case let .double(number) where number.isFinite: self = .numbers
            case .string: self = .strings
            default: return nil
            }
        }
    }

    let operation: EachOp
    var sourceCount: Int
    private var positions: [UInt32] = []
    private var sortKeys: [Value] = []
    private var costs: [UInt8] = []
    private var totalCost: Int
    private var domain: SortDomain?

    init?(operation: EachOp, source: [Value], overhead: Int, evaluate: (Value) -> (Value, Int)?) {
        self.operation = operation
        self.sourceCount = source.count
        self.totalCost = overhead
        guard source.count <= VM.collectionLimit else { return nil }
        costs.reserveCapacity(source.count)
        if operation == .sortBy {
            positions.reserveCapacity(source.count)
            sortKeys.reserveCapacity(source.count)
        }
        for (position, item) in source.enumerated() {
            guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
            totalCost += cost
            guard totalCost <= VM.stepLimit else { return nil }
            costs.append(storedCost)
            if operation == .sortBy {
                guard accepts(key) else { return nil }
                sortKeys.append(key)
                positions.append(UInt32(position))
            } else if key.isTruthy {
                positions.append(UInt32(position))
            }
        }
        if operation == .sortBy {
            let keys = sortKeys
            positions.sort { Self.precedes(Int($0), Int($1), keys: keys) }
        }
    }

    func items(in source: [Value]) -> [Value] {
        positions.map { source[Int($0)] }
    }

    private mutating func accepts(_ key: Value) -> Bool {
        guard let next = SortDomain(key), domain == nil || domain == next else { return false }
        domain = next
        return true
    }

    private static func precedes(_ a: Int, _ b: Int, keys: [Value]) -> Bool {
        let order = VM.compare(keys[a], keys[b]) ?? 0
        return order == 0 ? a < b : order < 0
    }

    private func insertionIndex(_ position: Int) -> Int {
        var low = 0
        var high = positions.count
        while low < high {
            let middle = (low + high) / 2
            let other = Int(positions[middle])
            if operation == .filter ? other < position : Self.precedes(other, position, keys: sortKeys) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    private mutating func take(_ position: Int, from items: inout [Value]) -> Value? {
        let index = insertionIndex(position)
        guard positions.indices.contains(index), positions[index] == UInt32(position) else { return nil }
        positions.remove(at: index)
        return items.remove(at: index)
    }

    private mutating func insert(_ position: Int, item: Value, into items: inout [Value]) {
        let index = insertionIndex(position)
        positions.insert(UInt32(position), at: index)
        items.insert(item, at: index)
    }

    private mutating func shift(at position: Int, by delta: Int) {
        let threshold = UInt32(position)
        for index in positions.indices where positions[index] >= threshold {
            positions[index] = UInt32(Int(positions[index]) + delta)
        }
    }

    mutating func apply(_ batch: PendingListOpBatch, to previous: [Value], evaluate: (Value) -> (Value, Int)?) -> [Value]? {
        guard batch.oldCount == sourceCount, previous.count == positions.count else { return nil }
        var items = previous
        for op in batch.ops {
            switch op {
            case let .insert(position, item):
                guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
                costs.insert(storedCost, at: position)
                totalCost += cost
                shift(at: position, by: 1)
                if operation == .sortBy {
                    guard accepts(key) else { return nil }
                    sortKeys.insert(key, at: position)
                }
                if operation == .sortBy || key.isTruthy { insert(position, item: item, into: &items) }
                sourceCount += 1
            case let .remove(position):
                _ = take(position, from: &items)
                if operation == .sortBy { sortKeys.remove(at: position) }
                totalCost -= Int(costs.remove(at: position))
                shift(at: position + 1, by: -1)
                sourceCount -= 1
            case let .move(from, to, _):
                let item = take(from, from: &items)
                if operation == .sortBy { sortKeys.insert(sortKeys.remove(at: from), at: to) }
                costs.insert(costs.remove(at: from), at: to)
                shift(at: from + 1, by: -1)
                shift(at: to, by: 1)
                if let item { insert(to, item: item, into: &items) }
            case let .update(position, item, _):
                guard let (key, cost) = evaluate(item), let storedCost = UInt8(exactly: cost) else { return nil }
                totalCost += cost - Int(costs[position])
                costs[position] = storedCost
                let index = insertionIndex(position)
                let visible = positions.indices.contains(index) && positions[index] == UInt32(position)
                if operation == .sortBy {
                    guard accepts(key), visible else { return nil }
                    if sortKeys[position] == key {
                        items[index] = item
                        continue
                    }
                    positions.remove(at: index)
                    items.remove(at: index)
                    sortKeys[position] = key
                    insert(position, item: item, into: &items)
                } else if key.isTruthy && visible {
                    items[index] = item
                } else if key.isTruthy {
                    positions.insert(UInt32(position), at: index)
                    items.insert(item, at: index)
                } else if visible {
                    positions.remove(at: index)
                    items.remove(at: index)
                }
            }
        }
        return totalCost <= VM.stepLimit ? items : nil
    }
}
