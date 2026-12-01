import Foundation

public enum LoomListOps {
    public static var enabled: Bool = ProcessInfo.processInfo.environment["TG_LOOM_LIST_OPS"] != "0"
    public static var offMain: Bool = ProcessInfo.processInfo.environment["TG_LOOM_OFFMAIN_LIST_OPS"] == "1"
}

public enum LoomListOp: Equatable {
    case insert(at: Int, record: Value)
    case update(key: Value, record: Value, at: Int? = nil)
    case patch(key: Value, fields: [String: Value], at: Int? = nil)
    case remove(key: Value, at: Int? = nil)
    case move(key: Value, to: Int, from: Int? = nil)

    public var changesStructure: Bool {
        switch self {
        case .insert, .remove, .move: return true
        case .update, .patch: return false
        }
    }
}

public struct LoomKeyedListSlot: Hashable {
    public let slot: Int
    public let slotName: String
    public let field: String?
    public let keyPath: [String]?
    public let isLazy: Bool
    let extractor: ListKeyExtractor
}

struct ListTarget: Hashable {
    let slot: Int
    let field: String?

    @inline(__always)
    static func from(expr: Expr, slotLimit: Int? = nil) -> ListTarget? {
        let target: ListTarget
        switch expr.fast {
        case let .operand(.slot(s)):
            target = ListTarget(slot: s, field: nil)
        case let .operand(.slotField(s, f)):
            target = ListTarget(slot: s, field: f.name)
        default:
            return nil
        }
        if let slotLimit, target.slot < 0 || target.slot >= slotLimit { return nil }
        return target
    }

    @inline(__always)
    func matches(slot: Int, fields: [String]?) -> Bool {
        guard self.slot == slot else { return false }
        guard let fields, let field else { return true }
        return fields.contains(field)
    }
}

enum ResolvedListOp {
    case insert(at: Int, item: Value)
    case remove(at: Int)
    case move(from: Int, to: Int, key: Value)
    case update(at: Int, item: Value, changedFields: [String]?)
}

struct PendingListOpBatch {
    let oldCount: Int
    var ops: [ResolvedListOp]
    var structural: Bool
    var rekeyedLists: Set<ObjectIdentifier>
}

enum ListKeyExtractor: Hashable {
    case identity
    case field(LoomFieldSite)
    case fieldPath([LoomFieldSite])
    case expr(Int32, Int)
    case constant(Value)

    @inline(__always)
    private static func readField(_ item: Value, site: LoomFieldSite) -> Value {
        if case let .record(rec) = item { return site.read(rec) }
        return VM.field(item, site.name)
    }

    @inline(__always)
    private static func readFieldPath(_ item: Value, sites: [LoomFieldSite]) -> Value {
        var current = item
        for site in sites {
            current = readField(current, site: site)
        }
        return current
    }

    func key(of item: Value, index: Int, eval: (Int32, [Value]) -> Value) -> Value {
        switch self {
        case .identity:
            return item
        case let .field(site):
            return Self.readField(item, site: site)
        case let .fieldPath(sites):
            return Self.readFieldPath(item, sites: sites)
        case let .expr(x, base):
            var locals = [Value](repeating: .null, count: base + 2)
            locals[base] = item
            locals[base + 1] = .int(index)
            return eval(x, locals)
        case let .constant(v):
            return v
        }
    }

    func pureKey(of item: Value, exprs: [Expr], locals: inout [Value]) -> Value {
        switch self {
        case .identity:
            return item
        case let .field(site):
            return Self.readField(item, site: site)
        case let .fieldPath(sites):
            return Self.readFieldPath(item, sites: sites)
        case let .expr(x, base):
            if locals.count <= base { locals = [Value](repeating: .null, count: base + 1) }
            locals[base] = item
            var work = 0
            return VM.eval(exprs[Int(x)], slots: [], locals: locals, env: nil, program: exprs, work: &work)
        case let .constant(v):
            return v
        }
    }

    var keyPath: [String]? {
        switch self {
        case .identity:
            return []
        case let .field(site):
            return [site.name]
        case let .fieldPath(sites):
            return sites.map(\.name)
        case .expr, .constant:
            return nil
        }
    }

    private static func fieldPathSites(in expr: Expr, base: Int) -> [LoomFieldSite]? {
        guard expr.code.count >= 3, case let .local(l) = expr.code[0], Int(l) == base else { return nil }
        var sites: [LoomFieldSite] = []
        sites.reserveCapacity(expr.code.count - 1)
        for idx in 1..<expr.code.count {
            guard case let .field(site) = expr.code[idx] else { return nil }
            sites.append(site)
        }
        return sites
    }

    static func from(node: Node, exprs: [Expr]) -> ListKeyExtractor {
        let base = Int(node.locals)
        guard let keyProp = node.prop(.key) else { return .identity }
        switch keyProp {
        case let .constant(v):
            return .constant(v)
        case let .expr(x):
            let ex = exprs[Int(x)]
            switch ex.fast {
            case let .operand(.local(l)) where l == base:
                return .identity
            case let .operand(.localField(l, site)) where l == base:
                return .field(site)
            default:
                if let sites = fieldPathSites(in: ex, base: base) {
                    return .fieldPath(sites)
                }
                return .expr(x, base)
            }
        default:
            return .identity
        }
    }

    static func pure(node: Node, exprs: [Expr]) -> ListKeyExtractor? {
        guard case let .expr(x)? = node.prop(.key), x >= 0, Int(x) < exprs.count else { return nil }
        let base = Int(node.locals)
        let ex = exprs[Int(x)]
        switch ex.fast {
        case let .operand(.local(l)) where l == base:
            return .identity
        case let .operand(.localField(l, site)) where l == base:
            return .field(site)
        default:
            break
        }
        guard ex.deps.isEmpty, !ex.calls, !ex.code.isEmpty else { return nil }
        if let sites = fieldPathSites(in: ex, base: base) {
            return .fieldPath(sites)
        }
        var usesItem = false
        for instr in ex.code {
            switch instr {
            case let .local(l):
                if Int(l) != base { return nil }
                usesItem = true
            case .slot, .host, .apply, .each:
                return nil
            case let .call(fn, _):
                if fn == .l10n || fn == .plural || fn == .random { return nil }
            default:
                break
            }
        }
        guard usesItem else { return nil }
        return .expr(x, base)
    }
}

final class ChunkedKeyIndex {
    static let blockSize = 128

    private struct Block {
        let id: Int
        var keys: [Value]
    }

    private var blocks: [Block] = []
    private var keyToBlock: [Value: Int] = [:]
    private var nextBlockId = 1
    private(set) var hasDuplicates = false

    init(_ keys: [Value]) {
        keyToBlock.reserveCapacity(keys.count)
        let n = keys.count
        if n == 0 { return }
        blocks.reserveCapacity((n + Self.blockSize - 1) / Self.blockSize)
        var i = 0
        while i < n {
            let end = Swift.min(n, i + Self.blockSize)
            let id = nextBlockId
            nextBlockId += 1
            var slice: [Value] = []
            slice.reserveCapacity(end - i)
            var j = i
            while j < end {
                let k = keys[j]
                slice.append(k)
                if keyToBlock.updateValue(id, forKey: k) != nil { hasDuplicates = true }
                j += 1
            }
            blocks.append(Block(id: id, keys: slice))
            i = end
        }
    }

    func index(of key: Value) -> Int? {
        guard !hasDuplicates, let bid = keyToBlock[key] else { return nil }
        var offset = 0
        var i = 0
        while i < blocks.count {
            let block = blocks[i]
            if block.id == bid {
                var j = 0
                while j < block.keys.count {
                    if block.keys[j] == key { return offset + j }
                    j += 1
                }
                return nil
            }
            offset += block.keys.count
            i += 1
        }
        return nil
    }

    func insert(_ key: Value, at index: Int) {
        if keyToBlock[key] != nil { hasDuplicates = true }
        if blocks.isEmpty {
            let id = nextBlockId
            nextBlockId += 1
            blocks.append(Block(id: id, keys: [key]))
            keyToBlock[key] = id
            return
        }
        var remaining = index
        var bi = 0
        while bi + 1 < blocks.count && remaining > blocks[bi].keys.count {
            remaining -= blocks[bi].keys.count
            bi += 1
        }
        let pos = Swift.max(0, Swift.min(blocks[bi].keys.count, remaining))
        let bid = blocks[bi].id
        blocks[bi].keys.insert(key, at: pos)
        keyToBlock[key] = bid
        if blocks[bi].keys.count >= Self.blockSize * 2 {
            split(blockAt: bi)
        }
    }

    @inline(__always)
    private func locate(_ index: Int) -> (block: Int, offset: Int)? {
        guard index >= 0 else { return nil }
        var remaining = index
        var bi = 0
        while bi < blocks.count && remaining >= blocks[bi].keys.count {
            remaining -= blocks[bi].keys.count
            bi += 1
        }
        guard bi < blocks.count else { return nil }
        return (bi, remaining)
    }

    @inline(__always)
    private func removeKey(at index: Int) -> Value? {
        guard let location = locate(index) else { return nil }
        let removed = blocks[location.block].keys.remove(at: location.offset)
        if !hasDuplicates { keyToBlock.removeValue(forKey: removed) }
        if blocks[location.block].keys.isEmpty && blocks.count > 1 {
            blocks.remove(at: location.block)
        }
        return removed
    }

    func remove(at index: Int) {
        _ = removeKey(at: index)
    }

    func move(from: Int, to: Int) {
        guard let key = removeKey(at: from) else { return }
        insert(key, at: to)
    }

    func replace(at index: Int, with newKey: Value) {
        guard let location = locate(index) else { return }
        let oldKey = blocks[location.block].keys[location.offset]
        if oldKey == newKey { return }
        blocks[location.block].keys[location.offset] = newKey
        if !hasDuplicates { keyToBlock.removeValue(forKey: oldKey) }
        if keyToBlock.updateValue(blocks[location.block].id, forKey: newKey) != nil { hasDuplicates = true }
    }

    private func split(blockAt bi: Int) {
        let mid = blocks[bi].keys.count / 2
        let tail = Array(blocks[bi].keys[mid...])
        blocks[bi].keys.removeSubrange(mid...)
        let newId = nextBlockId
        nextBlockId += 1
        blocks.insert(Block(id: newId, keys: tail), at: bi + 1)
        for k in tail { keyToBlock[k] = newId }
    }
}

private struct MovePlanner {
    private let oldIndices: [Int]
    private var pending: [Int]
    private var shifts: [Int]

    init(removed: [Int], moved: Set<Int>) {
        var indices: [Int] = []
        indices.reserveCapacity(moved.count)
        for index in removed where moved.contains(index) { indices.append(index) }
        oldIndices = indices
        pending = (0...indices.count).map { $0 & -$0 }
        shifts = [Int](repeating: 0, count: pending.count)
    }

    private static func prefix(_ tree: [Int], _ end: Int) -> Int {
        var index = end
        var total = 0
        while index > 0 {
            total += tree[index]
            index -= index & -index
        }
        return total
    }

    private static func add(_ delta: Int, to tree: inout [Int], at position: Int) {
        var index = position + 1
        while index < tree.count {
            tree[index] += delta
            index += index & -index
        }
    }

    mutating func place(oldIndex: Int?, newIndex: Int, alreadyPlaced: Int, removed: [Int]) -> (from: Int?, to: Int) {
        var from: Int?
        if let oldIndex {
            let mover = oldIndices.indices.partitionPoint { oldIndices[$0] < oldIndex }
            if mover < oldIndices.count, oldIndices[mover] == oldIndex {
                let excluded = removed.indices.partitionPoint { removed[$0] < oldIndex }
                from = oldIndex - excluded + mover + Self.prefix(shifts, mover + 1)
                Self.add(-1, to: &pending, at: mover)
                Self.add(-1, to: &shifts, at: mover + 1)
            }
        }

        let keptRank = newIndex - alreadyPlaced - 1
        let deletedBefore = removed.indices.partitionPoint { index in removed[index] - index <= keptRank }
        let predecessor = keptRank + deletedBefore
        let cutoff = oldIndices.indices.partitionPoint { oldIndices[$0] <= predecessor }
        let target = newIndex + Self.prefix(pending, cutoff)
        Self.add(1, to: &shifts, at: cutoff)
        return (from, target)
    }
}

private extension Range where Bound == Int {
    func partitionPoint(where belongsBefore: (Int) -> Bool) -> Int {
        var lower = lowerBound
        var upper = upperBound
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if belongsBefore(middle) { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
}

public enum LoomListMerge {
    public struct Result<T> {
        public let removed: [Int]
        public let inserted: [(newIndex: Int, item: T, oldIndex: Int?)]
        public let updated: [(newIndex: Int, item: T, oldIndex: Int)]

        @inlinable
        public init(removed: [Int], inserted: [(newIndex: Int, item: T, oldIndex: Int?)], updated: [(newIndex: Int, item: T, oldIndex: Int)]) {
            self.removed = removed
            self.inserted = inserted
            self.updated = updated
        }
    }

    @inlinable
    public static func mergeSorted<T, ID: Hashable>(
        left: [T],
        right: [T],
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        comesBefore: (T, T) -> Bool,
        allUpdated: Bool = false,
        assumeLeftSorted: Bool = false
    ) -> Result<T>? {
        mergeSorted(left: left[...], right: right[...], id: id, isEqual: isEqual, comesBefore: comesBefore, allUpdated: allUpdated, assumeLeftSorted: assumeLeftSorted)
    }

    @inlinable
    public static func mergeSorted<T, ID: Hashable>(
        left: [T],
        right: ArraySlice<T>,
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        comesBefore: (T, T) -> Bool,
        allUpdated: Bool = false,
        assumeLeftSorted: Bool = false
    ) -> Result<T>? {
        mergeSorted(left: left[...], right: right, id: id, isEqual: isEqual, comesBefore: comesBefore, allUpdated: allUpdated, assumeLeftSorted: assumeLeftSorted)
    }

    @inlinable
    public static func mergeSorted<T, ID: Hashable>(
        left: ArraySlice<T>,
        right: ArraySlice<T>,
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        comesBefore: (T, T) -> Bool,
        allUpdated: Bool = false,
        assumeLeftSorted: Bool = false
    ) -> Result<T>? {
        left.withBuffer { lp in
            right.withBuffer { rp in
                let nl = lp.count
                let nr = rp.count
                var removed: [Int] = []
                var inserted: [(Int, T, Int?)] = []
                var updated: [(Int, T, Int)] = []
                var previousIndices: [ID: Int] = [:]
                var hasPrevious = false
                func previousIndex(for stableId: ID) -> Int? {
                    if !hasPrevious {
                        previousIndices.reserveCapacity(nl)
                        var idx = 0
                        while idx < nl {
                            previousIndices[id(lp[idx])] = idx
                            idx += 1
                        }
                        hasPrevious = true
                    }
                    return previousIndices[stableId]
                }
                var i = 0
                var j = 0
                var checkedL = 0
                var checkedR = 0
                while i < nl || j < nr {
                    if !assumeLeftSorted && i > checkedL && i < nl {
                        if comesBefore(lp[i], lp[i - 1]) { return nil }
                        checkedL = i
                    }
                    if j > checkedR && j < nr {
                        if comesBefore(rp[j], rp[j - 1]) { return nil }
                        checkedR = j
                    }
                    if i < nl && j < nr {
                        let lid = id(lp[i])
                        let rid = id(rp[j])
                        if lid == rid {
                            if allUpdated || !isEqual(lp[i], rp[j]) {
                                updated.append((j, rp[j], i))
                            }
                            i += 1
                            j += 1
                        } else if comesBefore(lp[i], rp[j]) || !comesBefore(rp[j], lp[i]) {
                            removed.append(i)
                            i += 1
                        } else {
                            inserted.append((j, rp[j], previousIndex(for: rid)))
                            j += 1
                        }
                    } else if i < nl {
                        removed.append(i)
                        i += 1
                    } else {
                        inserted.append((j, rp[j], previousIndex(for: id(rp[j]))))
                        j += 1
                    }
                }
                return Result(removed: removed, inserted: inserted, updated: updated)
            }
        }
    }

    @inlinable
    public static func mergeKeyed<T, ID: Hashable>(
        left: [T],
        right: [T],
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        allUpdated: Bool = false
    ) -> Result<T> {
        mergeKeyed(left: left[...], right: right[...], id: id, isEqual: isEqual, allUpdated: allUpdated)
    }

    @inlinable
    public static func mergeKeyed<T, ID: Hashable>(
        left: [T],
        right: ArraySlice<T>,
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        allUpdated: Bool = false
    ) -> Result<T> {
        mergeKeyed(left: left[...], right: right, id: id, isEqual: isEqual, allUpdated: allUpdated)
    }

    @inlinable
    public static func mergeKeyed<T, ID: Hashable>(
        left: ArraySlice<T>,
        right: ArraySlice<T>,
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        allUpdated: Bool = false
    ) -> Result<T> {
        left.withBuffer { lp in
            right.withBuffer { rp in
                let nl = lp.count
                let nr = rp.count
                var oldIndexById: [ID: Int] = [:]
                oldIndexById.reserveCapacity(nl)
                var i = 0
                while i < nl {
                    oldIndexById[id(lp[i])] = i
                    i += 1
                }

                var matchedOld = [Int](repeating: -1, count: nr)
                var keptOldIndices: [Int] = []
                keptOldIndices.reserveCapacity(Swift.min(nl, nr))
                var j = 0
                while j < nr {
                    if let oldIdx = oldIndexById[id(rp[j])] {
                        matchedOld[j] = oldIdx
                        keptOldIndices.append(oldIdx)
                    }
                    j += 1
                }

                let lis = longestIncreasingSubsequence(keptOldIndices)
                var stayOld = Set<Int>(minimumCapacity: lis.count)
                for oldIdx in lis { stayOld.insert(oldIdx) }

                var removed: [Int] = []
                i = 0
                while i < nl {
                    if !stayOld.contains(i) { removed.append(i) }
                    i += 1
                }
                var inserted: [(Int, T, Int?)] = []
                var updated: [(Int, T, Int)] = []
                j = 0
                while j < nr {
                    let oldIdx = matchedOld[j]
                    if oldIdx >= 0 && stayOld.contains(oldIdx) {
                        if allUpdated || !isEqual(lp[oldIdx], rp[j]) {
                            updated.append((j, rp[j], oldIdx))
                        }
                    } else {
                        inserted.append((j, rp[j], oldIdx >= 0 ? oldIdx : nil))
                    }
                    j += 1
                }
                return Result(removed: removed, inserted: inserted, updated: updated)
            }
        }
    }

    @usableFromInline
    static func longestIncreasingSubsequence(_ values: [Int]) -> [Int] {
        let n = values.count
        guard n > 0 else { return [] }
        var tails: [Int] = []
        var tailIndices: [Int] = []
        var prev = [Int](repeating: -1, count: n)
        tails.reserveCapacity(n)
        tailIndices.reserveCapacity(n)
        for i in 0..<n {
            let v = values[i]
            var lo = 0
            var hi = tails.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if tails[mid] < v { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 { prev[i] = tailIndices[lo - 1] }
            if lo == tails.count {
                tails.append(v)
                tailIndices.append(i)
            } else {
                tails[lo] = v
                tailIndices[lo] = i
            }
        }
        var out = [Int](repeating: 0, count: tails.count)
        guard var k = tailIndices.last else { return [] }
        var pos = tails.count - 1
        while pos >= 0 {
            out[pos] = values[k]
            k = prev[k]
            pos -= 1
        }
        return out
    }

    public static func ops<T>(
        from result: Result<T>,
        left: [T],
        key: (T) -> Value,
        record: (T) -> Value,
        patch: ((_ old: T, _ new: T, _ key: Value, _ at: Int) -> LoomListOp?)? = nil
    ) -> [LoomListOp] {
        ops(from: result, left: left[...], indexOffset: 0, key: key, record: record, patch: patch)
    }

    public static func ops<T>(
        from result: Result<T>,
        left: ArraySlice<T>,
        indexOffset: Int = 0,
        key: (T) -> Value,
        record: (T) -> Value,
        patch: ((_ old: T, _ new: T, _ key: Value, _ at: Int) -> LoomListOp?)? = nil
    ) -> [LoomListOp] {
        if result.removed.isEmpty && result.inserted.isEmpty && result.updated.isEmpty { return [] }
        return left.withBuffer { lp in
            var removedSet = Set<Int>(minimumCapacity: result.removed.count)
            for r in result.removed { removedSet.insert(r) }

            var movedOld = Set<Int>()
            for (_, _, oldIdx) in result.inserted {
                if let oldIdx, removedSet.contains(oldIdx) { movedOld.insert(oldIdx) }
            }

            var pureDeletes: [Int] = []
            pureDeletes.reserveCapacity(result.removed.count - movedOld.count)
            for r in result.removed where !movedOld.contains(r) {
                pureDeletes.append(r)
            }

            var ops: [LoomListOp] = []
            ops.reserveCapacity(pureDeletes.count + result.inserted.count + result.updated.count)

            for r in pureDeletes.reversed() {
                ops.append(.remove(key: key(lp[r]), at: r + indexOffset))
            }

            var planner = movedOld.isEmpty ? nil : MovePlanner(removed: result.removed, moved: movedOld)
            var movedUpdates: [(newIndex: Int, item: T, oldIdx: Int)] = []

            for (placed, insertion) in result.inserted.enumerated() {
                let (newIdx, item, previousIndex) = insertion
                let oldIdx = previousIndex.flatMap { movedOld.remove($0) }
                let (from, target) = planner?.place(
                    oldIndex: oldIdx, newIndex: newIdx, alreadyPlaced: placed, removed: result.removed
                ) ?? (nil, newIdx)
                if let oldIdx, let from {
                    if from != target {
                        ops.append(.move(key: key(lp[oldIdx]), to: target + indexOffset, from: from + indexOffset))
                    }
                    movedUpdates.append((newIndex: newIdx, item: item, oldIdx: oldIdx))
                } else {
                    ops.append(.insert(at: target + indexOffset, record: record(item)))
                }
            }

            @inline(__always)
            func appendUpdate(newIdx: Int, item: T, oldIdx: Int) {
                let k = key(item)
                if let patch, let op = patch(lp[oldIdx], item, k, newIdx + indexOffset) {
                    ops.append(op)
                } else {
                    let oldRec = record(lp[oldIdx])
                    let newRec = record(item)
                    if let op = LoomListMerge.diffUpdateOp(key: k, old: oldRec, new: newRec, at: newIdx + indexOffset) {
                        ops.append(op)
                    }
                }
            }

            for (newIdx, item, oldIdx) in movedUpdates {
                appendUpdate(newIdx: newIdx, item: item, oldIdx: oldIdx)
            }

            for (newIdx, item, oldIdx) in result.updated {
                appendUpdate(newIdx: newIdx, item: item, oldIdx: oldIdx)
            }

            return ops
        }
    }

    public static func diffUpdateOp(key: Value, old: Value, new: Value, at index: Int) -> LoomListOp? {
        if LazyEdit.same(old, new) { return nil }
        if case let .record(oldRec) = old, case let .record(newRec) = new {
            if oldRec.sameStorage(as: newRec) { return nil }
            let changed = LoomRuntime.changedKeys(oldRec, newRec)
            if changed.isEmpty { return nil }
            if changed.count <= 12 && changed.count * 2 < newRec.count {
                var fields: [String: Value] = [:]
                fields.reserveCapacity(changed.count)
                var allPresent = true
                for f in changed {
                    if let v = newRec[f] {
                        fields[f] = v
                    } else {
                        allPresent = false
                        break
                    }
                }
                if allPresent { return .patch(key: key, fields: fields, at: index) }
            }
        }
        return .update(key: key, record: new, at: index)
    }

    public static func diff<T, ID: Hashable>(
        left: [T],
        right: [T],
        id: (T) -> ID,
        isEqual: (T, T) -> Bool,
        comesBefore: ((T, T) -> Bool)? = nil,
        key: (T) -> Value,
        record: (T) -> Value,
        patch: ((_ old: T, _ new: T, _ key: Value, _ at: Int) -> LoomListOp?)? = nil
    ) -> [LoomListOp] {
        let merged: Result<T>
        if let comesBefore, let sorted = mergeSorted(left: left, right: right, id: id, isEqual: isEqual, comesBefore: comesBefore) {
            merged = sorted
        } else {
            merged = mergeKeyed(left: left, right: right, id: id, isEqual: isEqual)
        }
        return ops(from: merged, left: left, key: key, record: record, patch: patch)
    }

    enum DiffValuesOutcome {
        case unchanged
        case ops([LoomListOp])
        case fallbackFull
    }

    private static func sameElementShape(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case let (.record(ra), .record(rb)):
            return ra.shape === rb.shape
        case (.record, _), (_, .record):
            return false
        default:
            return true
        }
    }

    static func diffValues(
        old: [Value],
        new: [Value],
        extractor: ListKeyExtractor,
        exprs: [Expr]
    ) -> DiffValuesOutcome {
        if LazyEdit.sameListStorage(old, new) { return .unchanged }
        let m = old.count
        let n = new.count
        if m == 0 && n == 0 { return .unchanged }
        if m == 0 || n == 0 { return .fallbackFull }

        let limit = Swift.min(m, n)
        var start = 0
        while start < limit && LazyEdit.same(old[start], new[start]) {
            start += 1
        }
        if start == m && start == n { return .unchanged }

        var oldEnd = m
        var newEnd = n
        while oldEnd > start && newEnd > start && LazyEdit.same(old[oldEnd - 1], new[newEnd - 1]) {
            oldEnd -= 1
            newEnd -= 1
        }

        let midOld = oldEnd - start
        let midNew = newEnd - start

        if midOld == 0 {
            return diffPureInsert(new: new, start: start, newEnd: newEnd, totalNew: n)
        }

        var evalLocals: [Value] = []

        if midNew == 0 {
            return diffPureRemove(old: old, start: start, oldEnd: oldEnd, totalOld: m, extractor: extractor, exprs: exprs, evalLocals: &evalLocals)
        }

        if midOld == midNew, let outcome = diffInPlace(old: old, new: new, start: start, end: oldEnd, totalOld: m, extractor: extractor, exprs: exprs, evalLocals: &evalLocals) {
            return outcome
        }

        return diffKeyedMiddle(old: old, new: new, start: start, oldEnd: oldEnd, newEnd: newEnd, extractor: extractor, exprs: exprs, evalLocals: &evalLocals)
    }

    @inline(__always)
    private static func diffPureInsert(new: [Value], start: Int, newEnd: Int, totalNew: Int) -> DiffValuesOutcome {
        let midNew = newEnd - start
        if midNew * 2 > totalNew { return .fallbackFull }
        var out: [LoomListOp] = []
        out.reserveCapacity(midNew)
        var j = start
        while j < newEnd {
            out.append(.insert(at: j, record: new[j]))
            j += 1
        }
        return .ops(out)
    }

    @inline(__always)
    private static func diffPureRemove(
        old: [Value],
        start: Int,
        oldEnd: Int,
        totalOld: Int,
        extractor: ListKeyExtractor,
        exprs: [Expr],
        evalLocals: inout [Value]
    ) -> DiffValuesOutcome {
        let midOld = oldEnd - start
        if midOld * 2 > totalOld { return .fallbackFull }
        var out: [LoomListOp] = []
        out.reserveCapacity(midOld)
        var i = oldEnd - 1
        while i >= start {
            let k = extractor.pureKey(of: old[i], exprs: exprs, locals: &evalLocals)
            out.append(.remove(key: k, at: i))
            i -= 1
        }
        return .ops(out)
    }

    @inline(__always)
    private static func diffInPlace(
        old: [Value],
        new: [Value],
        start: Int,
        end: Int,
        totalOld: Int,
        extractor: ListKeyExtractor,
        exprs: [Expr],
        evalLocals: inout [Value]
    ) -> DiffValuesOutcome? {
        var out: [LoomListOp] = []
        var changedCount = 0
        var i = start
        while i < end {
            let a = old[i]
            let b = new[i]
            if !LazyEdit.same(a, b) {
                let ka = extractor.pureKey(of: a, exprs: exprs, locals: &evalLocals)
                let kb = extractor.pureKey(of: b, exprs: exprs, locals: &evalLocals)
                if ka != kb { return nil }
                if !sameElementShape(a, b) { return .fallbackFull }
                changedCount += 1
                if changedCount * 2 > totalOld { return .fallbackFull }
                if let op = diffUpdateOp(key: ka, old: a, new: b, at: i) {
                    out.append(op)
                }
            }
            i += 1
        }
        return out.isEmpty ? .unchanged : .ops(out)
    }

    private static func diffKeyedMiddle(
        old: [Value],
        new: [Value],
        start: Int,
        oldEnd: Int,
        newEnd: Int,
        extractor: ListKeyExtractor,
        exprs: [Expr],
        evalLocals: inout [Value]
    ) -> DiffValuesOutcome {
        let m = old.count
        let n = new.count
        let midOld = oldEnd - start
        let midNew = newEnd - start

        var oldIndexByKey: [Value: Int] = [:]
        oldIndexByKey.reserveCapacity(midOld)
        var i = 0
        while i < midOld {
            let k = extractor.pureKey(of: old[start + i], exprs: exprs, locals: &evalLocals)
            if oldIndexByKey.updateValue(i, forKey: k) != nil { return .fallbackFull }
            i += 1
        }

        var newSeen = Set<Value>(minimumCapacity: midNew)
        var matchedOld = [Int](repeating: -1, count: midNew)
        var keptOldIndices: [Int] = []
        keptOldIndices.reserveCapacity(Swift.min(midOld, midNew))
        var j = 0
        while j < midNew {
            let k = extractor.pureKey(of: new[start + j], exprs: exprs, locals: &evalLocals)
            if !newSeen.insert(k).inserted { return .fallbackFull }
            if let oldIdx = oldIndexByKey[k] {
                matchedOld[j] = oldIdx
                keptOldIndices.append(oldIdx)
            }
            j += 1
        }

        let lis = longestIncreasingSubsequence(keptOldIndices)
        var stayOld = Set<Int>(minimumCapacity: lis.count)
        for oldIdx in lis { stayOld.insert(oldIdx) }

        var removed: [Int] = []
        i = 0
        while i < midOld {
            if !stayOld.contains(i) { removed.append(i) }
            i += 1
        }

        var inserted: [(newIndex: Int, item: Value, oldIndex: Int?)] = []
        var updated: [(newIndex: Int, item: Value, oldIndex: Int)] = []
        j = 0
        while j < midNew {
            let oldIdx = matchedOld[j]
            let newItem = new[start + j]
            if oldIdx >= 0 && stayOld.contains(oldIdx) {
                let oldItem = old[start + oldIdx]
                if !LazyEdit.same(oldItem, newItem) {
                    if !sameElementShape(oldItem, newItem) { return .fallbackFull }
                    updated.append((j, newItem, oldIdx))
                }
            } else {
                if oldIdx >= 0 && !sameElementShape(old[start + oldIdx], newItem) {
                    return .fallbackFull
                }
                inserted.append((j, newItem, oldIdx >= 0 ? oldIdx : nil))
            }
            j += 1
        }

        let editedOld = removed.count + updated.count
        let editedNew = inserted.count + updated.count
        if editedOld * 2 > m || editedNew * 2 > n { return .fallbackFull }

        let result = Result(removed: removed, inserted: inserted, updated: updated)
        let built = ops(
            from: result,
            left: old[start..<oldEnd],
            indexOffset: start,
            key: { extractor.pureKey(of: $0, exprs: exprs, locals: &evalLocals) },
            record: { $0 }
        )
        return built.isEmpty ? .unchanged : .ops(built)
    }
}

extension Array {
    @inlinable @inline(__always)
    func withBuffer<R>(_ body: ([Element]) throws -> R) rethrows -> R {
        try body(self)
    }
}

extension ArraySlice {
    @inlinable @inline(__always)
    func withBuffer<R>(_ body: (SafeBuffer<Element>) throws -> R) rethrows -> R {
        try body(SafeBuffer(self))
    }
}

final class LoomUnfairLock {
    private let mutex = NSLock()

    @inline(__always)
    func lock() {
        mutex.lock()
    }

    @inline(__always)
    func unlock() {
        mutex.unlock()
    }
}

struct LoomSlotDelta {
    var fieldPatches: [(field: String, value: Value)]
    var listOps: [(field: String?, ops: [LoomListOp])]
}

enum LoomSlotDelivery {
    case unchanged
    case full(Value)
    case delta(LoomSlotDelta)
}

enum LoomOffMainListDiffer {
    static func diffSlot(
        old: Value,
        new: Value,
        targets: [LoomKeyedListSlot],
        exprs: [Expr]
    ) -> LoomSlotDelivery {
        if targets.count == 1 && targets[0].field == nil {
            guard case let .list(oldList) = old, case let .list(newList) = new else {
                return LazyEdit.same(old, new) ? .unchanged : .full(new)
            }
            switch LoomListMerge.diffValues(old: oldList, new: newList, extractor: targets[0].extractor, exprs: exprs) {
            case .unchanged:
                return .unchanged
            case .fallbackFull:
                return .full(new)
            case let .ops(ops):
                return .delta(LoomSlotDelta(fieldPatches: [], listOps: [(nil, ops)]))
            }
        }

        guard case let .record(oldRec) = old, case let .record(newRec) = new else {
            return LazyEdit.same(old, new) ? .unchanged : .full(new)
        }
        if oldRec.sameStorage(as: newRec) { return .unchanged }
        guard oldRec.shape === newRec.shape else { return .full(new) }

        var fieldPatches: [(field: String, value: Value)] = []
        var listOps: [(field: String?, ops: [LoomListOp])] = []
        var hadKeyedOps = false
        var hadKeyedFallback = false

        let keys = oldRec.shape.keys
        let oldVals = oldRec.values
        let newVals = newRec.values
        var i = 0
        while i < oldVals.count {
            let a = oldVals[i]
            let b = newVals[i]
            if !LazyEdit.same(a, b) {
                let name = keys[i]
                if let target = targets.first(where: { $0.field == name }) {
                    guard case let .list(oldList) = a, case let .list(newList) = b else {
                        return .full(new)
                    }
                    switch LoomListMerge.diffValues(old: oldList, new: newList, extractor: target.extractor, exprs: exprs) {
                    case .unchanged:
                        break
                    case let .ops(ops):
                        listOps.append((name, ops))
                        hadKeyedOps = true
                    case .fallbackFull:
                        fieldPatches.append((name, b))
                        hadKeyedFallback = true
                    }
                } else {
                    fieldPatches.append((name, b))
                }
            }
            i += 1
        }

        if fieldPatches.isEmpty && listOps.isEmpty { return .unchanged }
        if hadKeyedFallback && !hadKeyedOps { return .full(new) }
        return .delta(LoomSlotDelta(fieldPatches: fieldPatches, listOps: listOps))
    }
}
