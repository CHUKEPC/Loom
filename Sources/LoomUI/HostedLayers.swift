import AppKit
import LoomCore

public protocol LoomHostedLayer: AnyObject {
    var layer: CALayer { get }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme)
    func hosted(in view: NSView?)
    var playsMedia: Bool { get }
    var playbackVisibleAncestorID: String? { get }
    func setPlayable(_ playable: Bool)
}

public extension LoomHostedLayer {
    func hosted(in view: NSView?) {}
    var playsMedia: Bool { false }
    var playbackVisibleAncestorID: String? { nil }
    func setPlayable(_ playable: Bool) {}
}

public typealias LoomHostedLayerFactory = (_ element: Element) -> LoomHostedLayer?
public typealias LoomHostedLayerFilter = (_ element: Element) -> Bool

final class NativePlayback {
    weak var control: LoomNativePlaybackControl?
    var playing = false
    var visibleSince: CFTimeInterval = 0

    init(_ control: LoomNativePlaybackControl) {
        self.control = control
    }
}

extension Renderer {
    func hostMedia(_ e: Element, _ l: LoomLayer) {
        let key = e.style.image
        if l.hostedKey != key {
            stopHosted(l)
            if let old = l.hosted?.layer, old.superlayer === l { old.removeFromSuperlayer() }
            l.hosted = offersHostedLayer(e) ? hostedLayers?(e) : nil
            l.hostedKey = key
            if let h = l.hosted {
                l.insertSublayer(h.layer, at: 0)
                h.hosted(in: hostView)
                if h.playsMedia {
                    if let ancestorID = h.playbackVisibleAncestorID {
                        var ancestor = e.parent
                        while let candidate = ancestor, candidate.style.id != ancestorID {
                            ancestor = candidate.parent
                        }
                        l.hostedPlaybackAncestor = ancestor
                        viewportPlaybackHosts.add(l)
                    } else {
                        playingHosts.add(l)
                    }
                    inlineMediaAdded()
                }
            }
        }
        guard let h = l.hosted else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if h.layer.frame != l.bounds { h.layer.frame = l.bounds }
        h.update(e, size: l.bounds.size, scale: scale, space: space, theme: theme)
        CATransaction.commit()
    }

    func unhost(_ l: LoomLayer) {
        stopHosted(l)
        if let old = l.hosted?.layer, old.superlayer === l { old.removeFromSuperlayer() }
        l.hosted = nil
        l.hostedKey = nil
    }

    private func stopHosted(_ l: LoomLayer) {
        guard let h = l.hosted, h.playsMedia else { return }
        playingHosts.remove(l)
        activeHosts.remove(l)
        viewportPlaybackHosts.remove(l)
        l.hostedPlaybackAncestor = nil
        if l.hostedPlaying {
            l.hostedPlaying = false
            if h.layer.superlayer === l { h.setPlayable(false) }
        }
    }

    func updateHostedPlayback(visible: CGRect?) {
        var scrollOrigins: [ObjectIdentifier: CGPoint?] = [:]
        let dwell = visible == nil ? 0 : hostedStartDwell
        let now = dwell > 0 ? hostedStartClock() : 0
        var budget = dwell > 0 ? hostedStartBudget : Int.max
        var scansIdle = visible != nil
        if dwell > 0 {
            hostedStartScans &+= 1
            scansIdle = budget > 0 && hostedStartScans % Renderer.idleHostScanInterval == 0
            if !scansIdle, activeHosts.count < playingHosts.count { heldHostedStarts = true }
        }
        for l in scansIdle ? playingHosts.allObjects : activeHosts.allObjects {
            guard let h = l.hosted, h.playsMedia else {
                playingHosts.remove(l)
                activeHosts.remove(l)
                continue
            }
            var playable = false
            var leaves = false
            if visible != nil, let target = playbackPresentation(for: l) {
                playable = Self.attachedScrollContent(l, to: target) != nil
            } else if let visible {
                if l.hostedGeneration != LoomLayer.geometryGeneration {
                    l.hostedGeneration = LoomLayer.geometryGeneration
                    l.hostedScrollContent = nil
                    if let content = Renderer.attachedScrollContent(l, to: root) {
                        if content === root {
                            l.hostedRect = l.convert(l.bounds, to: root)
                        } else {
                            l.hostedRect = l.convert(l.bounds, to: content)
                            l.hostedScrollContent = content
                        }
                    } else {
                        l.hostedRect = raisedFrame(l, frame: l.bounds) ?? .null
                    }
                }
                var rect = l.hostedRect
                if let content = l.hostedScrollContent, !rect.isNull {
                    let id = ObjectIdentifier(content)
                    let origin: CGPoint?
                    if let o = scrollOrigins[id] {
                        origin = o
                    } else {
                        let zero = content.convert(CGPoint.zero, to: root)
                        let unit = content.convert(CGPoint(x: 1, y: 1), to: root)
                        origin = abs(unit.x - zero.x - 1) < 0.0001 && abs(unit.y - zero.y - 1) < 0.0001 ? zero : nil
                        scrollOrigins[id] = .some(origin)
                    }
                    if let origin {
                        rect = rect.offsetBy(dx: origin.x, dy: origin.y)
                    } else {
                        rect = content.convert(rect, to: root)
                    }
                }
                let area = l.hostedPlaying && dwell == 0 ? visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5)) : visible
                playable = !rect.isNull && rect.intersects(area)
                if playable, dwell > 0, !l.hostedPlaying { leaves = leavesBeforeFirstFrame(rect, visible: visible) }
            }
            if !playable { l.hostedVisibleSince = 0 }
            guard playable != l.hostedPlaying else { continue }
            if playable && dwell > 0 {
                if l.hostedVisibleSince == 0 { l.hostedVisibleSince = now }
                guard now - l.hostedVisibleSince >= dwell, budget > 0, !leaves else {
                    heldHostedStarts = true
                    continue
                }
                budget -= 1
            }
            l.hostedPlaying = playable
            if playable { activeHosts.add(l) } else { activeHosts.remove(l) }
            h.setPlayable(playable)
        }
    }

    static let idleHostScanInterval = 3

    func updateViewportHostedPlayback(visible: CGRect?) {
        guard let view = hostView as? LoomView else { return }
        for l in viewportPlaybackHosts.allObjects {
            guard let h = l.hosted else {
                viewportPlaybackHosts.remove(l)
                continue
            }
            let playable = visible.map { viewport in
                if let target = playbackPresentation(for: l) {
                    return Self.attachedScrollContent(l, to: target) != nil
                }
                guard let anchor = l.hostedPlaybackAncestor, Self.attachedScrollContent(l, to: root) != nil else { return false }
                return Self.viewportIntersectsElement(anchor, visible: viewport, view: view)
            } ?? false
            if playable || l.hostedPlaying {
                l.hostedPlaying = playable
                h.setPlayable(playable)
            }
        }
    }

    private func playbackPresentation(for layer: LoomLayer) -> CALayer? {
        guard let element = layer.owner, let host = presentationHost(for: element),
              let window = (hostView as? NSView)?.window, host.window === window else { return nil }
        return host.layer
    }

    private static func viewportIntersectsElement(_ target: Element, visible: CGRect, view: LoomView) -> Bool {
        guard !target.style.hidden else { return false }
        var visible = visible
        var ancestor = target.layoutParent
        while let parent = ancestor {
            if parent.style.hidden { return false }
            if parent.kind.isScroll {
                visible = visible.intersection(view.rect(of: parent))
                if visible.isEmpty { return false }
            }
            ancestor = parent.layoutParent
        }
        return !view.rect(of: target).intersection(visible).isEmpty
    }

    private static func attachedScrollContent(_ l: CALayer, to root: CALayer) -> CALayer? {
        var content: CALayer?
        var current: CALayer? = l
        while let layer = current {
            if layer === root { return content ?? root }
            if layer.isHidden { return nil }
            let parent = layer.superlayer
            if content == nil, let scroll = parent as? ScrollLayer, scroll.content === layer { content = layer }
            current = parent
        }
        return nil
    }

}
