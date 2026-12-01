public final class LoomLazyRowLifetime: Hashable {
    public let key: Value

    init(key: Value) {
        self.key = key
    }

    public static func == (lhs: LoomLazyRowLifetime, rhs: LoomLazyRowLifetime) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

final class LazyRowResources {
    struct Binding {
        let prepare: (LoomLazyRowLifetime, Value) -> Void
        let retire: (LoomLazyRowLifetime) -> Void
    }

    struct Lease {
        let lifetime: LoomLazyRowLifetime
        let retire: (LoomLazyRowLifetime) -> Void

        func end() { retire(lifetime) }
    }

    struct Removal {
        let root: Element
        let leases: [Lease]
    }

    var bindings: [ObjectIdentifier: Binding] = [:]
    var live: [ObjectIdentifier: Lease] = [:]
    var removals: [ObjectIdentifier: Removal] = [:]
    var ending: [Lease] = []
    var preparing = false
    var retiringBatches = 0

    var isActive: Bool {
        !bindings.isEmpty || !live.isEmpty || !removals.isEmpty || retiringBatches > 0
    }

    func unregister(_ element: Element) {
        let id = ObjectIdentifier(element)
        if let lease = live.removeValue(forKey: id) { ending.append(lease) }
        if element.isLazy { bindings[id] = nil }
    }

    func removed(_ root: Element) {
        if ending.isEmpty {
            guard !live.isEmpty else { return }
            var ancestor = root.parent
            while let element = ancestor, live[ObjectIdentifier(element)] == nil {
                ancestor = element.parent
            }
            guard ancestor != nil else { return }
        }
        removals[ObjectIdentifier(root)] = Removal(root: root, leases: ending)
        ending = []
    }
}
