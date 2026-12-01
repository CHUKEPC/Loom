import AppKit
import LoomCore

extension Renderer {
    func stateBackground(_ e: Element, pressed on: Bool, hovered: Bool) -> CGColor? {
        if on, let press = e.style.pressColor { return theme.color(press, default: "highlight") }
        if hovered, !e.style.disabled, let hover = e.style.hoverColor, let c = theme.colorOrNil(hover) { return c }
        if e.kind == .slider || e.kind == .progress || e.kind == .stepSlider { return nil }
        return theme.colorOrNil(e.style.background) ?? (e.renderObject as? LoomLayer)?.groupBackground
    }

    static func stateTarget(_ e: Element) -> Element? {
        var p: Element? = e
        while let x = p {
            if x.kind == .button || x.style.onTap != nil { return x }
            p = x.parent
        }
        return nil
    }

    func stateContent(_ e: Element) -> (image: String?, tint: CGColor?) {
        let s = e.style
        guard s.hasStateContent, let t = Renderer.stateTarget(e) else { return (nil, nil) }
        statefulTargets.add(t)
        guard !t.style.disabled else { return (nil, nil) }
        if pressTarget === t {
            if !s.pressImage.isEmpty { return (s.pressImage, nil) }
            return (nil, s.pressTint.flatMap { theme.colorOrNil($0) })
        }
        if hoverTarget === t {
            if !s.hoverImage.isEmpty { return (s.hoverImage, nil) }
            return (nil, s.hoverTint.flatMap { theme.colorOrNil($0) })
        }
        return (nil, nil)
    }

    func prepareState(_ l: LoomLayer, _ e: Element) {
        guard e.style.hasStateContent || l.hasState else { return }
        let state = stateContent(e)
        if let i = l as? ImageLayer {
            i.stateImage = state.image
            i.stateTint = state.tint
        } else if let t = l as? TextLayer {
            t.stateColor = state.tint
        }
    }

    func applyStateContent(_ t: Element?) {
        guard let t = t else { return }
        func visit(_ e: Element) {
            if e.style.hasStateContent, Renderer.stateTarget(e) === t, let l = e.renderObject as? LoomLayer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                prepareState(l, e)
                l.configure(e, theme: theme)
                CATransaction.commit()
            }
            e.children.forEach(visit)
        }
        visit(t)
    }
}

extension LoomView {
    static func cursor(named name: String) -> NSCursor? {
        switch name {
        case "arrow": return .arrow
        case "pointingHand", "pointer": return .pointingHand
        case "iBeam", "text": return .iBeam
        case "iBeamVertical": return .iBeamCursorForVerticalLayout
        case "crosshair": return .crosshair
        case "openHand": return .openHand
        case "closedHand": return .closedHand
        case "resizeLeftRight": return .resizeLeftRight
        case "resizeUpDown": return .resizeUpDown
        case "resizeLeft": return .resizeLeft
        case "resizeRight": return .resizeRight
        case "resizeUp": return .resizeUp
        case "resizeDown": return .resizeDown
        case "operationNotAllowed": return .operationNotAllowed
        case "dragCopy": return .dragCopy
        case "dragLink": return .dragLink
        case "contextualMenu": return .contextualMenu
        case "disappearingItem": return .disappearingItem
        case "resizeNorthWestSouthEast": return systemCursor("_windowResizeNorthWestSouthEastCursor")
        case "resizeNorthEastSouthWest": return systemCursor("_windowResizeNorthEastSouthWestCursor")
        default: return nil
        }
    }

    private static func systemCursor(_ selector: String) -> NSCursor? {
        let sel = NSSelectorFromString(selector)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }

    func elementCursor(at p: CGPoint) -> NSCursor? {
        guard let (e, _) = hit(runtime.root, p, { !$0.style.cursor.isEmpty }) else { return nil }
        return LoomView.cursor(named: e.style.cursor)
    }
}
