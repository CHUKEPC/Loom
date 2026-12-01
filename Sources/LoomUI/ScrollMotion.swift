import AppKit
import LoomCore

extension LoomView {
    public static let scrollTimingFunction = CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)

    public func scroll(_ e: Element, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timingFunction explicitTiming: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        let timingFunction = explicitTiming ?? LoomView.scrollTimingFunction
        let maxY = max(0, e.contentSize.height - e.frame.height)
        let target = min(max(0, y), maxY)
        if !animated, e.overscrollY != 0, abs(target - min(max(0, e.scrollOffset.y), maxY)) <= 0.5 {
            completion?(true)
            return
        }
        releaseHeldPositionForNavigation(e)
        layerScroll?.reset(e)
        let old = e.scrollOffset.y
        guard animated, duration > 0, let layer = e.renderObject as? ScrollLayer, target != old else {
            moveScroll(e, by: target - old)
            completion?(true)
            return
        }
        if let completion {
            scheduleScrollCompletion(duration) { [weak e] in
                completion(e.map { abs($0.scrollOffset.y - target) <= 0.5 } ?? false)
            }
        }
        let viewport = e.frame.height
        let presented = old + layer.residualOffsetY()
        let distance = abs(presented - target)
        var far = distance > viewport
        let settleMayNear = far && target >= maxY - 0.5 && distance <= 2 * viewport
        if far && !settleMayNear {
            layer.cancelReveal()
            layer.dropResiduals()
        }
        let farFrom = min(max(0, presented < target ? target - viewport : target + viewport), maxY)
        layer.extendTrail(far && !settleMayNear ? farFrom : old, target, until: layer.localTime + duration + 0.05)
        let nearP0 = layer.content.position.y
        navigateScroll(e, by: target - old)
        if settleMayNear {
            far = abs(presented - e.scrollOffset.y) > viewport
            if far {
                layer.cancelReveal()
                layer.dropResiduals()
                layer.extendTrail(farFrom, target, until: layer.localTime + duration + 0.05)
            }
        }
        let from = far ? farFrom : old
        let p0 = far ? (-from * max(1, layer.contentsScale)).rounded() / max(1, layer.contentsScale) : nearP0
        let scale = max(1, layer.contentsScale)
        let p1 = (-target * scale).rounded() / scale
        guard p0 != p1 else { return }
        let a = explicitTiming == nil ? LoomLayerScrolling.scrollAnimation(duration: duration) : CABasicAnimation(keyPath: "position")
        a.fromValue = NSValue(point: CGPoint(x: 0, y: p0 - p1))
        a.toValue = NSValue(point: .zero)
        a.isAdditive = true
        a.duration = duration
        if !(a is CASpringAnimation) { a.timingFunction = timingFunction }
        if #available(macOS 12.0, *), let range = LoomFrameClock.fastRange(screenRate: Float(window?.screen?.maximumFramesPerSecond ?? 60), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) { a.preferredFrameRateRange = range }
        layer.addResidual(a, from: from, to: target)
        layer.navigate(bottom: target >= maxY - 0.5, target: e.scrollOffset.y, duration: duration, timing: timingFunction)
    }

    public func visualScrollOffset(of e: Element) -> CGPoint {
        guard let layer = e.renderObject as? ScrollLayer else { return e.scrollOffset }
        let position = layer.content.presentation()?.position ?? layer.content.position
        return CGPoint(x: -position.x, y: -position.y)
    }

    public func scrollContentLayers(of e: Element) -> [CALayer] {
        guard let s = e.renderObject as? ScrollLayer else { return [] }
        return [s.content] + (s.mirror.map { [$0] } ?? [])
    }

    @discardableResult
    public func addScrollObserver(strips: Bool = false, _ observer: @escaping (Element) -> Void) -> Int {
        nextScrollObserver += 1
        var list: [(id: Int, strips: Bool, observer: (Element) -> Void)] = []
        swap(&list, &scrollObservers)
        list.append((nextScrollObserver, strips, observer))
        swap(&list, &scrollObservers)
        return nextScrollObserver
    }

    public func removeScrollObserver(_ id: Int) {
        var list: [(id: Int, strips: Bool, observer: (Element) -> Void)] = []
        swap(&list, &scrollObservers)
        list.removeAll { $0.id == id }
        swap(&list, &scrollObservers)
    }
}
