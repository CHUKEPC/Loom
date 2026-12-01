import AppKit
import LoomCore

extension LoomView {
    static let geometryOscillationWindow: CFTimeInterval = 0.25

    static func number(_ v: CGFloat) -> Value {
        guard v.isFinite else { return .int(0) }
        return v == v.rounded() && abs(v) < 1e15 ? .int(Int(v)) : .double(Double(v))
    }

    static func geometryValue(_ e: Element) -> Value {
        var origin = e.frame.origin
        var parent = e.layoutParent
        while let x = parent {
            origin.x += x.frame.minX
            origin.y += x.frame.minY
            parent = x.layoutParent
        }
        var r: [String: Value] = ["width": LoomView.number(e.frame.width), "height": LoomView.number(e.frame.height),
                                  "rootX": LoomView.number(origin.x), "rootY": LoomView.number(origin.y)]
        if e.kind.isScroll {
            r["x"] = LoomView.number(e.scrollOffset.x)
            r["y"] = LoomView.number(e.scrollOffset.y)
            r["contentWidth"] = LoomView.number(e.contentSize.width)
            r["contentHeight"] = LoomView.number(e.contentSize.height)
            r["fromBottom"] = LoomView.number(max(0, e.maxScrollOffset - e.scrollOffset.y))
            r["fromTrailing"] = LoomView.number(max(0, e.contentSize.width - e.frame.width - e.scrollOffset.x))
        }
        return .record(LoomRecord(r))
    }

    static func offsetValue(_ e: Element) -> Value {
        number(e.kind == .hscroll ? e.scrollOffset.x : e.scrollOffset.y)
    }

    @discardableResult
    func publishGeometry(scrolled: Element? = nil, guardsOscillation: Bool = false) -> Bool {
        guard runtime.hasGeometryBindings else { return false }
        var changed = false
        var pruning = false
        var events: [(Element, Int32)] = []
        let now = guardsOscillation ? CACurrentMediaTime() : 0
        for target in runtime.geometryTargets {
            guard let e = target.element else { pruning = true; continue }
            if let scrolled, e !== scrolled { continue }
            guard e.parent != nil || e === runtime.root, !e.style.hidden, !e.isInactiveAlternative else { continue }
            var wrote = false
            if let slot = e.style.scrollBinding, runtime.set(slot: Int(slot), LoomView.offsetValue(e)) { wrote = true }
            if let slot = e.style.geometryBinding, publish(LoomView.geometryValue(e), to: slot, target: target, now: now, guardsOscillation: guardsOscillation) { wrote = true }
            guard wrote else { continue }
            changed = true
            if let action = e.style.onChange { events.append((e, action)) }
        }
        if pruning { runtime.pruneGeometryTargets() }
        for (e, action) in events { runtime.perform(action: action, on: e, arguments: [e.kind.isScroll ? LoomView.offsetValue(e) : LoomView.geometryValue(e)]) }
        return changed
    }

    private func publish(_ value: Value, to slot: Int32, target: LoomGeometryTarget, now: CFTimeInterval, guardsOscillation: Bool) -> Bool {
        guard value != target.published else { return false }
        if guardsOscillation, value == target.previous, now - target.previousAt < LoomView.geometryOscillationWindow { return false }
        target.previous = target.published
        target.previousAt = now
        target.published = value
        return runtime.set(slot: Int(slot), value)
    }
}
