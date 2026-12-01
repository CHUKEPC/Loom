import AppKit
import LoomCore

struct LoomAccessibilityInfo {
    var role: NSAccessibility.Role
    var label: String
    var value: Any?
    var help: String?
    var enabled: Bool
}

final class LoomAccessibilityElement: NSAccessibilityElement {
    weak var view: LoomView?
    weak var element: Element?
    var prefix = ""
    var link: (text: String, target: String, range: NSRange)?
    var hostLink: HostTextIdentity?
    var groupChildren: [Any]?
    var scrollArea = false
    var tabChildren: [ObjectIdentifier: LoomAccessibilityElement] = [:]
    private var rowProxyPolicyID: String?
    private weak var rowProxyModel: AnyObject?
    var hasRowProxyModel: Bool { rowProxyPolicyID != nil }
    private(set) var isVirtualRowProxy = false

    func bindRowProxyModel(_ model: AnyObject, id: String, virtual: Bool) {
        rowProxyPolicyID = id
        rowProxyModel = model
        isVirtualRowProxy = virtual
    }

    func matchesRowProxyModel(_ model: AnyObject, id: String) -> Bool {
        rowProxyPolicyID == id && rowProxyModel === model
    }

    private var isCurrentRowProxyModel: Bool {
        guard let id = rowProxyPolicyID else { return true }
        guard let view, view.trust == .app, let policy = view.accessibilityRowProxyPolicy?(),
              let model = policy.model else { return false }
        return policy.id == id && matchesRowProxyModel(model, id: id)
    }

    private func isCurrentLink(_ element: Element) -> Bool {
        guard let hostLink else { return true }
        return (element.textLayout as? TextBox)?.key.host == hostLink
    }

    private var info: LoomAccessibilityInfo? {
        guard isCurrentRowProxyModel, let view = view, let element = element, isCurrentLink(element) else { return nil }
        if let link = link { return LoomAccessibilityInfo(role: .link, label: link.text, value: nil, help: nil, enabled: true) }
        return view.accessibilityInfo(for: element, prefix: prefix)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { scrollArea ? .scrollArea : info?.role ?? .unknown }
    override func accessibilityLabel() -> String? {
        let label = info?.label
        if element?.style.accessibilityRole == "staticTextValue", label?.isEmpty == true {
            return nil
        }
        return label
    }
    override func accessibilityValue() -> Any? {
        if scrollArea, let element { return NSNumber(value: element.maxScrollOffset > 0 ? Double(element.scrollOffset.y / element.maxScrollOffset) : 0) }
        return info?.value
    }
    override func accessibilityHelp() -> String? { info?.help }
    override func isAccessibilityEnabled() -> Bool { info?.enabled ?? false }
    override func isAccessibilitySelected() -> Bool {
        isCurrentRowProxyModel && (element?.style.accessibilitySelected ?? super.isAccessibilitySelected())
    }

    private var mountedRowProxy: Bool? {
        guard isCurrentRowProxyModel else { return false }
        guard link == nil, let view = view, let element = element,
              view.wantsAccessibilityRowProxy(element) else { return nil }
        return view.isMountedAccessibilityRowProxy(element)
    }

    private var isDetachedVisibleRowProxy: Bool {
        guard hasRowProxyModel, !isVirtualRowProxy, mountedRowProxy == true, let view, let element else { return false }
        return view.isOffscreenAccessibilityRowProxy(element)
    }

    override func accessibilityFrame() -> NSRect {
        let rowProxy = mountedRowProxy
        guard rowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return .zero }
        let parent = accessibilityParent() as? LoomAccessibilityElement
        if isDetachedVisibleRowProxy || parent?.isDetachedVisibleRowProxy == true {
            return CGRect(origin: .zero, size: view.rect(of: element).size)
        }
        return view.screenFrame(element, clipped: rowProxy != true && !element.style.accessibilityUnclippedFrame,
                                includesOffscreen: rowProxy == true, relativeRect: linkRect(in: view, element: element))
    }

    func hitTestFrame() -> NSRect {
        guard mountedRowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return .zero }
        return view.screenFrame(element, clipped: true, relativeRect: linkRect(in: view, element: element))
    }

    private func linkRect(in view: LoomView, element: Element) -> CGRect? {
        guard view.usesAccessibilityLinkFrames,
              let box = element.textLayout as? TextBox else { return nil }
        let range = link?.range ?? (view.singleLink(element) != nil ? box.links.first?.range : nil)
        guard let range else { return nil }
        let origin = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: element.frame.size),
                                      inset: element.style.padding, align: element.style.textAlign)
        let linkBounds = box.rects(for: [range]).reduce(CGRect.null) { $0.union($1) }
        return linkBounds.offsetBy(dx: origin.x, dy: origin.y)
    }

    override func accessibilityChildren() -> [Any]? {
        if scrollArea { return groupChildren }
        guard !isVirtualRowProxy, mountedRowProxy != false, link == nil, let view = view, let element = element else { return nil }
        if view.accessibilityRole(for: element) == .tabGroup { return view.tabGroupChildren(of: element, parent: self) }
        if LoomView.hasAccessibilityChildren(role: element.style.accessibilityRole) {
            if isDetachedVisibleRowProxy { return groupChildren }
            _ = view.accessibilityChildren()
            return view.accessibilityElements[ObjectIdentifier(element)] === self ? groupChildren : []
        }
        return view.linkChildren(of: element, parent: self)
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        let rowProxy = mountedRowProxy
        guard rowProxy != false else { return }
        super.setAccessibilityFocused(focused)
        guard focused, !isDetachedVisibleRowProxy, let view = view, let element = element else { return }
        if element.kind == .textField || element.kind.isFieldInput, view.materialize(element) != nil {
            view.focus(element)
            return
        }
        if rowProxy == true {
            if view.isOffscreenAccessibilityRowProxy(element) { view.reveal(element, allScrollAncestors: true) }
        } else {
            view.reveal(element)
        }
    }

    private var isActionlessGroupRowProxy: Bool {
        guard hasRowProxyModel, mountedRowProxy == true, let view, let element, element.style.accessibilityRole == "groupWithChildren" else { return false }
        return !view.isInteractive(element) && view.accessibilityPressAction(for: element) == nil
            && view.menuTarget(element) == nil && view.singleLink(element) == nil
    }

    override func accessibilityPerformPress() -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return false }
        if isActionlessGroupRowProxy {
            if isVirtualRowProxy { _ = view.prepareAccessibilityRowAction(element) }
            return false
        }
        if let link = link {
            view.openLink(element, link.target)
            return true
        }
        if view.accessibilityPressAction(for: element) != nil {
            guard !element.style.disabled, view.prepareAccessibilityRowAction(element), !element.style.disabled,
                  let action = view.accessibilityPressAction(for: element) else { return false }
            view.activate(element, action: action)
            return true
        }
        if view.singleLink(element) != nil {
            guard view.prepareAccessibilityRowAction(element), let target = view.singleLink(element) else { return false }
            view.openLink(element, target)
            return true
        }
        if element.kind == .textField || element.kind.isFieldInput, view.materialize(element) != nil {
            view.focus(element)
            return true
        }
        guard view.isInteractive(element), view.prepareAccessibilityRowAction(element),
              view.isInteractive(element) else { return false }
        view.activate(element)
        return true
    }

    override func accessibilityPerformIncrement() -> Bool { view?.step(element, up: true) ?? false }
    override func accessibilityPerformDecrement() -> Bool { view?.step(element, up: false) ?? false }

    override func accessibilityPerformShowMenu() -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element else { return false }
        if isActionlessGroupRowProxy {
            return isVirtualRowProxy ? view.prepareAccessibilityRowAction(element) : !isDetachedVisibleRowProxy
        }
        return view.openMenuForAccessibility(element)
    }

    private static let scrollToVisibleAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
    private static let pageUpAction = NSAccessibility.Action(rawValue: "AXScrollUpByPage")
    private static let pageDownAction = NSAccessibility.Action(rawValue: "AXScrollDownByPage")

    private var exposesRowProxyActions: Bool {
        guard mountedRowProxy != false, link == nil, let view = view, let element = element else { return false }
        return hasRowProxyModel ? isVirtualRowProxy : view.isOffscreenAccessibilityRowProxy(element)
    }

    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(accessibilityActionNames) || selector == #selector(accessibilityPerformAction(_:)) {
            return scrollArea || exposesRowProxyActions
        }
        return super.responds(to: selector)
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        if scrollArea { return [Self.pageUpAction, Self.pageDownAction] }
        guard exposesRowProxyActions else { return [] }
        var actions: [NSAccessibility.Action] = []
        if isAccessibilitySelectorAllowed(#selector(accessibilityPerformPress)) { actions.append(.press) }
        if isAccessibilitySelectorAllowed(#selector(accessibilityPerformShowMenu)) { actions.append(.showMenu) }
        actions.append(Self.scrollToVisibleAction)
        return actions
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if scrollArea, let view, let element {
            let page = max(1, element.frame.height - 24)
            if action == Self.pageUpAction { view.scroll(element, toOffset: element.scrollOffset.y - page, animated: true) }
            if action == Self.pageDownAction { view.scroll(element, toOffset: element.scrollOffset.y + page, animated: true) }
            return
        }
        guard exposesRowProxyActions, let view = view, let element = element else { return }
        switch action {
        case Self.scrollToVisibleAction:
            view.reveal(element, allScrollAncestors: true)
        case .press:
            _ = accessibilityPerformPress()
        case .showMenu:
            _ = accessibilityPerformShowMenu()
        default:
            break
        }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard mountedRowProxy != false, link == nil, let view = view, let element = element else { return nil }
        let actions = view.moveActions(for: element) + view.sliderActions(for: element) + view.segmentActions(for: element) + view.chartActions(for: element) + view.namedActions(for: element)
        return actions.isEmpty ? nil : actions
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element else { return false }
        switch selector {
        case #selector(accessibilityActionNames), #selector(accessibilityPerformAction(_:)):
            return scrollArea || exposesRowProxyActions
        case #selector(accessibilityPerformShowMenu):
            return isActionlessGroupRowProxy || (link == nil && view.menuTarget(element) != nil)
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement):
            return link == nil && element.kind == .slider && (element.style.binding != nil || element.style.onChange != nil)
        case #selector(accessibilityPerformPress):
            guard isCurrentLink(element) else { return false }
            if link != nil || isActionlessGroupRowProxy { return true }
            if view.accessibilityPressAction(for: element) != nil { return !element.style.disabled }
            return view.singleLink(element) != nil || view.isInteractive(element)
        default:
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }
}

extension LoomView {
    func accessibilityPressAction(for element: Element) -> Int32? {
        trust == .app ? element.style.onAccessibilityPress : nil
    }

    static func role(named name: String) -> NSAccessibility.Role? {
        switch name {
        case "button", "buttonWithChildren": return .button
        case "checkBox", "checkbox", "switch": return .checkBox
        case "radioButton", "radio": return .radioButton
        case "staticText", "staticTextValue", "text", "sensitive": return .staticText
        case "link": return .link
        case "image": return .image
        case "slider": return .slider
        case "levelIndicator": return .levelIndicator
        case "progressIndicator": return .progressIndicator
        case "group", "groupWithChildren": return .group
        case "menuItem": return .menuItem
        case "tabGroup": return .tabGroup
        default: return nil
        }
    }

    static func hasAccessibilityChildren(role: String) -> Bool {
        role == "groupWithChildren" || role == "buttonWithChildren"
    }

    private static func isState(_ role: NSAccessibility.Role) -> Bool { role == .checkBox || role == .radioButton }

    private static func trimmingChevron(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, [">", "›", "→", "❯"].contains(last), result.count > 1 {
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    func accessibilityRole(for e: Element) -> NSAccessibility.Role? {
        let explicit = e.style.accessibilityRole
        if explicit == "none" { return nil }
        if let role = LoomView.role(named: explicit) { return role }
        switch e.kind {
        case .text:
            if e.layoutParent?.kind == .button || e.layoutParent?.style.onTap != nil { return nil }
            if accessibilityPressAction(for: e) != nil { return .button }
            if singleLink(e) != nil { return .link }
            return accessibilityTextLinks(e)?.links.isEmpty == false ? .group : .staticText
        case .button: return .button
        case .toggle: return .checkBox
        case .slider: return .slider
        case .progress: return .progressIndicator
        case .image: return !e.style.checkmark.isEmpty ? .checkBox : (e.style.accessibilityLabel.isEmpty ? nil : .image)
        case .textField, .searchField, .tokenField: return .textField
        case .segments: return .radioGroup
        case .chart: return .image
        case .chartPreview: return .slider
        case .chartLegend: return .group
        default: return e.style.onTap != nil || accessibilityPressAction(for: e) != nil ? .button : nil
        }
    }

    func text(of e: Element) -> String {
        let raw: String
        if !e.style.secretText.isEmpty {
            raw = NSWorkspace.shared.isVoiceOverEnabled ? textSystem.secretText(for: e.style.secretText) ?? "" : ""
        } else if let box = e.textLayout as? TextBox, box.key.host != nil {
            raw = box.string as String
        } else {
            raw = TextSystem.hasMarkup(e) ? TextSystem.markup(e).string : e.style.text
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func label(for e: Element) -> String {
        accessibilityInfo(for: e, prefix: "").label
    }

    func accessibilityInfo(for e: Element, prefix: String) -> LoomAccessibilityInfo {
        let enabled = !e.style.disabled
        let explicitLabel = e.style.accessibilityLabel
        let explicitHelp = e.style.accessibilityHelp.isEmpty ? nil : e.style.accessibilityHelp
        let role = accessibilityRole(for: e) ?? .group
        switch e.kind {
        case .text:
            if e.style.accessibilityRole == "staticTextValue" {
                let value = e.style.accessibilityValue.asString ?? text(of: e)
                return LoomAccessibilityInfo(role: role, label: explicitLabel, value: value, help: explicitHelp, enabled: enabled)
            }
            let t = explicitLabel.isEmpty ? text(of: e) : explicitLabel
            return LoomAccessibilityInfo(role: role, label: t, value: role == .staticText ? t : nil, help: explicitHelp, enabled: enabled)
        case .toggle:
            return LoomAccessibilityInfo(role: role, label: explicitLabel, value: NSNumber(value: e.style.value != 0 ? 1 : 0), help: explicitHelp, enabled: enabled)
        case .image where !e.style.checkmark.isEmpty:
            return LoomAccessibilityInfo(role: LoomView.role(named: e.style.accessibilityRole) ?? .checkBox, label: explicitLabel, value: NSNumber(value: e.style.value != 0 ? 1 : 0), help: explicitHelp, enabled: enabled)
        case .slider, .progress:
            let explicitValue = e.style.accessibilityValue
            return LoomAccessibilityInfo(role: role, label: explicitLabel, value: explicitValue != .null ? explicitValue.text : NSNumber(value: e.style.value), help: explicitHelp, enabled: enabled)
        case .textField, .searchField:
            return LoomAccessibilityInfo(role: role, label: explicitLabel.isEmpty ? e.style.placeholder : explicitLabel, value: e.style.secure ? nil : e.style.text, help: explicitHelp, enabled: enabled)
        case .tokenField:
            let titles = LoomTokenFieldControl.tokens(e.style.steps).map(\.title) + (e.style.text.isEmpty ? [] : [e.style.text])
            return LoomAccessibilityInfo(role: role, label: explicitLabel.isEmpty ? e.style.placeholder : explicitLabel, value: titles.joined(separator: ", "), help: explicitHelp, enabled: enabled)
        case .segments:
            let titles = (e.style.steps.asList ?? []).map { $0.text }
            let i = Int(exactly: e.style.value.rounded(.towardZero)).flatMap { titles.indices.contains($0) ? $0 : nil }
            return LoomAccessibilityInfo(role: role, label: explicitLabel, value: i.map { titles[$0] }, help: explicitHelp, enabled: enabled)
        case .chart:
            let opts = ChartOptions.parse(e.style.chartOptions)
            let label = !explicitLabel.isEmpty ? explicitLabel : (!opts.title.isEmpty ? opts.title : "Chart")
            let value: String
            if !opts.error.isEmpty {
                value = opts.error
            } else if opts.loading {
                value = "Loading"
            } else if let l = e.renderObject as? ChartLayer {
                value = "\(l.effectiveType.rawValue), \(l.data.series.count) series"
            } else {
                value = ChartType.parse(e.style.chartType).rawValue
            }
            return LoomAccessibilityInfo(role: role, label: label, value: value, help: explicitHelp, enabled: enabled)
        case .chartPreview:
            let r = (e.renderObject as? ChartPreviewLayer)?.range ?? ChartRange.parse(e.style.chartRange)
            let lo = Int((r.lowerBound * 100).rounded())
            let hi = Int((r.upperBound * 100).rounded())
            return LoomAccessibilityInfo(role: role, label: explicitLabel.isEmpty ? "Chart range" : explicitLabel, value: "\(lo)%–\(hi)%", help: explicitHelp, enabled: enabled)
        case .chartLegend:
            let l = e.renderObject as? ChartLegendLayer
            let active = l.map { layer in
                layer.series.enumerated().compactMap { i, s in (i < layer.visibleMask.count && layer.visibleMask[i]) ? s.name : nil }.joined(separator: ", ")
            } ?? ChartLegendLayout.titles(from: e.style.series).joined(separator: ", ")
            return LoomAccessibilityInfo(role: role, label: explicitLabel.isEmpty ? "Chart series" : explicitLabel, value: active, help: explicitHelp, enabled: enabled)
        default:
            break
        }
        var parts: [String] = []
        var help = ""
        var state: (NSAccessibility.Role, Bool)?
        func walk(_ x: Element) {
            for c in x.children where !c.style.hidden && x.hostsChosenAlternative(c) {
                let r = c.style.accessibilityRole
                if r == "none" { continue }
                if state == nil, let cr = LoomView.role(named: r), LoomView.isState(cr) {
                    state = (cr, c.style.accessibilityValue == .null && !c.style.checkmark.isEmpty ? c.style.value != 0 : c.style.accessibilityValue.isTruthy)
                } else if state == nil, c.kind == .toggle || (c.kind == .image && !c.style.checkmark.isEmpty) {
                    state = (.checkBox, c.style.value != 0)
                }
                if help.isEmpty { help = c.style.accessibilityHelp }
                if !c.style.accessibilityLabel.isEmpty {
                    parts.append(c.style.accessibilityLabel)
                    continue
                }
                if c.kind == .text {
                    let t = text(of: c)
                    if !t.isEmpty { parts.append(t) }
                    continue
                }
                walk(c)
            }
        }
        walk(e)
        let finalRole = LoomView.role(named: e.style.accessibilityRole) ?? state?.0 ?? role
        var label = explicitLabel
        var extras: [String] = []
        if label.isEmpty {
            label = parts.first ?? ""
            extras = Array(parts.dropFirst())
        }
        let explicitValue = e.style.accessibilityValue
        var value: Any?
        if LoomView.isState(finalRole) {
            let on = explicitValue != .null ? explicitValue.isTruthy : (state?.1 ?? false)
            value = NSNumber(value: on ? 1 : 0)
            let spoken = explicitValue.asString ?? extras.joined(separator: ", ")
            if !spoken.isEmpty { label = label.isEmpty ? spoken : "\(label), \(spoken)" }
        } else if explicitValue != .null {
            let t = LoomView.trimmingChevron(explicitValue.text)
            value = t.isEmpty ? nil : t
        } else if !extras.isEmpty {
            value = LoomView.trimmingChevron(extras.joined(separator: ", "))
        }
        label = LoomView.trimmingChevron(label)
        if !prefix.isEmpty { label = "\(prefix), \(label)" }
        return LoomAccessibilityInfo(role: finalRole, label: label, value: value, help: explicitHelp ?? (help.isEmpty ? nil : help), enabled: enabled)
    }

    private func accessibilityTextLinks(_ e: Element) -> (string: NSString, links: [(range: NSRange, target: String)])? {
        guard e.kind == .text else { return nil }
        if let box = e.textLayout as? TextBox, box.key.host != nil { return (box.string, box.links) }
        guard TextSystem.hasMarkup(e) else { return nil }
        let markup = TextSystem.markup(e)
        return (markup.string as NSString, markup.links)
    }

    func singleLink(_ e: Element) -> String? {
        guard e.style.onTap == nil, let text = accessibilityTextLinks(e), text.links.count == 1, let link = text.links.first else { return nil }
        let whole = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = text.string.substring(with: link.range).trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && part == whole ? link.target : nil
    }

    func linkChildren(of e: Element, parent: LoomAccessibilityElement) -> [Any]? {
        guard let text = accessibilityTextLinks(e), !text.links.isEmpty, singleLink(e) == nil else { return nil }
        let host = (e.textLayout as? TextBox)?.key.host
        return text.links.map { link in
            let ax = LoomAccessibilityElement()
            ax.view = self
            ax.element = e
            ax.link = (text.string.substring(with: link.range), link.target, link.range)
            ax.hostLink = host
            ax.setAccessibilityParent(parent)
            return ax
        }
    }

    func wantsAccessibilityRowProxy(_ element: Element) -> Bool {
        trust == .app && usesAccessibilityRowProxy?(element) == true
    }

    func isMountedAccessibilityRowProxy(_ element: Element) -> Bool {
        guard window != nil, !isHiddenOrHasHiddenAncestor, !element.style.hidden,
              element.style.accessibilityRole != "none", !rect(of: element).isEmpty else { return false }
        var node = element
        while let parent = node.parent {
            guard !parent.style.hidden, parent.style.accessibilityRole != "none",
                  parent.children.contains(where: { $0 === node }) else { return false }
            node = parent
        }
        return node === runtime.root
    }

    func isOffscreenAccessibilityRowProxy(_ element: Element) -> Bool {
        wantsAccessibilityRowProxy(element) && isMountedAccessibilityRowProxy(element)
            && screenFrame(element, clipped: true).isEmpty
    }

    func prepareAccessibilityRowAction(_ element: Element) -> Bool {
        guard wantsAccessibilityRowProxy(element) else { return true }
        guard isMountedAccessibilityRowProxy(element) else { return false }
        if isOffscreenAccessibilityRowProxy(element) {
            reveal(element, allScrollAncestors: true)
            return wantsAccessibilityRowProxy(element) && isMountedAccessibilityRowProxy(element)
        }
        return true
    }

    func screenFrame(_ e: Element, clipped: Bool, includesOffscreen: Bool = false, relativeRect: CGRect? = nil) -> NSRect {
        guard let window = window else { return .zero }
        let elementFrame = rect(of: e)
        guard !elementFrame.isEmpty else { return .zero }
        let frame = relativeRect?.offsetBy(dx: elementFrame.minX, dy: elementFrame.minY) ?? elementFrame
        guard !frame.isEmpty else { return .zero }
        var visible = frame.intersection(bounds)
        if relativeRect != nil || wantsAccessibilityRowProxy(e) {
            var parent = e.layoutParent
            while let ancestor = parent {
                if ancestor.kind.isScroll { visible = visible.intersection(rect(of: ancestor)) }
                parent = ancestor.layoutParent
            }
        }
        guard (includesOffscreen && !clipped && trust == .app) || (!visible.isNull && !visible.isEmpty) else { return .zero }
        let local = !clipped && trust == .app ? frame : visible
        return window.convertToScreen(convert(local, to: nil))
    }

    func reveal(_ e: Element, allScrollAncestors: Bool = false) {
        var parent = e.layoutParent
        while let ancestor = parent {
            if allScrollAncestors, !isMountedAccessibilityRowProxy(e) { return }
            if ancestor.kind == .hscroll {
                let frame = absoluteFrame(e)
                let viewport = absoluteFrame(ancestor)
                if frame.minX < viewport.minX {
                    scroll(ancestor, byX: frame.minX - viewport.minX)
                } else if frame.maxX > viewport.maxX {
                    scroll(ancestor, byX: min(frame.maxX - viewport.maxX, frame.minX - viewport.minX))
                }
            } else if ancestor.kind == .scroll {
                let frame = absoluteFrame(e)
                let viewport = absoluteFrame(ancestor)
                if frame.minY < viewport.minY {
                    scroll(ancestor, by: frame.minY - viewport.minY)
                } else if frame.maxY > viewport.maxY {
                    scroll(ancestor, by: min(frame.maxY - viewport.maxY, frame.minY - viewport.minY))
                }
                if !allScrollAncestors { return }
            }
            parent = ancestor.layoutParent
        }
    }

    func step(_ e: Element?, up: Bool) -> Bool {
        guard let e = e, e.kind == .slider, e.style.binding != nil || e.style.onChange != nil, !e.style.disabled else { return false }
        let step = sliderStep(e)
        setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (up ? step : -step))))
        return true
    }

    private func localizedAction(_ key: String, _ fallback: String) -> String {
        let s = runtime.environment?.localized(key) ?? key
        return s == key ? fallback : s
    }

    func sliderActions(for e: Element) -> [NSAccessibilityCustomAction] {
        guard e.kind == .slider, e.style.step != nil, e.style.binding != nil || e.style.onChange != nil, !e.style.disabled else { return [] }
        return [
            NSAccessibilityCustomAction(name: localizedAction("VoiceOver.Common.Up", "Up"), handler: { [weak self, weak e] in self?.step(e, up: true) ?? false }),
            NSAccessibilityCustomAction(name: localizedAction("VoiceOver.Common.Down", "Down"), handler: { [weak self, weak e] in self?.step(e, up: false) ?? false }),
        ]
    }

    func segmentActions(for e: Element) -> [NSAccessibilityCustomAction] {
        guard e.kind == .segments, !e.style.disabled else { return [] }
        return (e.style.steps.asList ?? []).enumerated().map { index, title in
            NSAccessibilityCustomAction(name: title.text, handler: { [weak self, weak e] in
                guard let self = self, let e = e, !e.style.disabled else { return false }
                self.pickSegment(e, index, changed: Double(index) != e.style.value.rounded(.towardZero))
                return true
            })
        }
    }

    func chartActions(for e: Element) -> [NSAccessibilityCustomAction] {
        guard !e.style.disabled else { return [] }
        if e.kind == .chartPreview {
            if (e.renderObject as? ChartPreviewLayer)?.isPieZoomed == true {
                return [(-1, "VoiceOver.Common.Previous", "Previous"), (1, "VoiceOver.Common.Next", "Next")].map { offset, key, fallback in
                    NSAccessibilityCustomAction(name: localizedAction(key, fallback), handler: { [weak self, weak e] in
                        guard let self, let e, let layer = e.renderObject as? ChartPreviewLayer,
                              let next = layer.selectAdjacentPage(offset) else { return false }
                        self.applyChartRange(e, next)
                        return true
                    })
                }
            }
            return [
                NSAccessibilityCustomAction(name: "Shorter Period", handler: { [weak self, weak e] in
                    guard let self, let e, let l = e.renderObject as? ChartPreviewLayer else { return false }
                    let r = l.range
                    let span = max(l.options.minRange, (r.upperBound - r.lowerBound) * 0.7)
                    let mid = (r.lowerBound + r.upperBound) * 0.5
                    let lo = max(0, min(1 - span, mid - span * 0.5))
                    let next = lo...(lo + span)
                    l.setInteractiveRange(next)
                    self.applyChartRange(e, next)
                    return true
                }),
                NSAccessibilityCustomAction(name: "Longer Period", handler: { [weak self, weak e] in
                    guard let self, let e, let l = e.renderObject as? ChartPreviewLayer else { return false }
                    let r = l.range
                    let span = min(1, (r.upperBound - r.lowerBound) / 0.7)
                    let mid = (r.lowerBound + r.upperBound) * 0.5
                    let lo = max(0, min(1 - span, mid - span * 0.5))
                    let next = lo...(lo + span)
                    l.setInteractiveRange(next)
                    self.applyChartRange(e, next)
                    return true
                }),
                NSAccessibilityCustomAction(name: "Reset Range", handler: { [weak self, weak e] in
                    guard let self, let e, let l = e.renderObject as? ChartPreviewLayer else { return false }
                    let next = 0.0...1.0
                    l.setInteractiveRange(next)
                    self.applyChartRange(e, next)
                    return true
                }),
            ]
        }
        if e.kind == .chartLegend, let l = e.renderObject as? ChartLegendLayer {
            return l.series.enumerated().map { idx, s in
                NSAccessibilityCustomAction(name: s.name, handler: { [weak self, weak e] in
                    guard let self, let e, let layer = e.renderObject as? ChartLegendLayer, let ids = layer.toggle(index: idx) else { return false }
                    self.applyChartVisible(e, ids)
                    return true
                })
            }
        }
        return []
    }

    func namedActions(for e: Element) -> [NSAccessibilityCustomAction] {
        guard let action = e.style.onAccessibilityAction, !e.style.accessibilityAction.isEmpty, !e.style.disabled else { return [] }
        let names = e.style.accessibilityActions.isEmpty ? [e.style.accessibilityAction] : e.style.accessibilityActions
        return names.enumerated().compactMap { index, name in
            guard !name.isEmpty else { return nil }
            return NSAccessibilityCustomAction(name: name, handler: { [weak self, weak e] in
                guard let self = self, let e = e else { return false }
                if self.wantsAccessibilityRowProxy(e), !self.isMountedAccessibilityRowProxy(e) { return false }
                self.runtime.perform(action: action, on: e, arguments: [.int(index)])
                return true
            })
        }
    }

    public override func accessibilityChildren() -> [Any]? {
        accessibilityChildren(registeringNative: nil)
    }

    private func accessibilityChildren(registeringNative registerNative: ((NSView, Element) -> Void)?) -> [Any] {
        guard window != nil else { return [] }
        var live: [ObjectIdentifier: LoomAccessibilityElement] = [:]
        let pagers = runtime.hasPagers
        let proxyPolicy = trust == .app ? accessibilityRowProxyPolicy?() : nil
        func collect(_ elements: [Element], parent: LoomAccessibilityElement?) -> [Any] {
            var out: [Any] = []
            var leaves: [(LoomAccessibilityElement, Int)] = []
            func visit(_ e: Element) {
                if e.style.hidden || e.style.accessibilityRole == "none" { return }
                if e.kind == .segments, e.style.overlapping, let layer = e.renderObject as? SegmentsLayer {
                    let owner = (parent as AnyObject?) ?? segmentAccessibilityParent ?? self
                    out.append(contentsOf: layer.accessibilityItems(view: self, element: e, parent: owner))
                    return
                }
                let proxy = proxyPolicy.flatMap { $0.id == e.style.id && wantsAccessibilityRowProxy(e) ? $0 : nil }
                if let proxy, !proxy.includes || proxy.model == nil { return }
                if e.style.accessibilityRole == "sensitive" && !NSWorkspace.shared.isVoiceOverEnabled { return }
                if let native = nativeView(for: e) {
                    registerNative?(native, e)
                    out.append(native)
                    return
                }
                if e.kind == .scroll, e.style.accessibilityRole.isEmpty, e.maxScrollOffset > 0 {
                    let id = ObjectIdentifier(e)
                    let ax: LoomAccessibilityElement
                    if let cached = accessibilityElements[id], cached.element === e, cached.scrollArea { ax = cached } else { ax = LoomAccessibilityElement() }
                    ax.scrollArea = true
                    ax.view = self
                    ax.element = e
                    live[id] = ax
                    let accessibleParent: AnyObject = (parent as AnyObject?) ?? self
                    if (ax.accessibilityParent() as AnyObject?) !== accessibleParent { ax.setAccessibilityParent(accessibleParent) }
                    ax.groupChildren = collect(e.children, parent: ax)
                    out.append(ax)
                    return
                }
                if let role = accessibilityRole(for: e) {
                    let id = ObjectIdentifier(e)
                    let cached = accessibilityElements[id]
                    let ax: LoomAccessibilityElement
                    if let proxy, let model = proxy.model {
                        let virtual = isOffscreenAccessibilityRowProxy(e)
                        let previous = virtual ? heldVirtualAccessibilityRowProxy : heldVisibleAccessibilityRowProxy
                        if let previous, previous.isVirtualRowProxy == virtual, previous.matchesRowProxyModel(model, id: proxy.id) {
                            ax = previous
                        } else {
                            ax = LoomAccessibilityElement()
                            ax.bindRowProxyModel(model, id: proxy.id, virtual: virtual)
                            if virtual {
                                heldVirtualAccessibilityRowProxy = ax
                            } else {
                                heldVisibleAccessibilityRowProxy = ax
                            }
                        }
                    } else if let cached, cached.element === e, !cached.hasRowProxyModel {
                        ax = cached
                    } else {
                        ax = LoomAccessibilityElement()
                    }
                    ax.view = self
                    ax.element = e
                    live[id] = ax
                    let accessibleParent: AnyObject = (parent as AnyObject?) ?? self
                    if (ax.accessibilityParent() as AnyObject?) !== accessibleParent {
                        ax.setAccessibilityParent(accessibleParent)
                    }
                    ax.prefix = ""
                    let exposesChildren = LoomView.hasAccessibilityChildren(role: e.style.accessibilityRole) && !ax.isVirtualRowProxy
                    ax.groupChildren = exposesChildren ? collect(e.children, parent: ax) : nil
                    if role != .staticText && role != .link && role != .group { leaves.append((ax, out.count)) }
                    out.append(ax)
                    return
                }
                if pagers, e.isPager {
                    for page in e.layoutChildren where page.rendered { visit(page) }
                    return
                }
                for c in e.children where e.hostsChosenAlternative(c) { visit(c) }
            }
            elements.forEach(visit)
            guard leaves.count > 1 else { return out }
            var labels: [String] = []
            var counts: [String: Int] = [:]
            for (ax, _) in leaves {
                let l = ax.element.map { label(for: $0) } ?? ""
                labels.append(l)
                if !l.isEmpty { counts[l, default: 0] += 1 }
            }
            for (i, (ax, index)) in leaves.enumerated() where index > 0 && counts[labels[i], default: 0] > 1 {
                guard let header = out[index - 1] as? LoomAccessibilityElement, let he = header.element, he.kind == .text, accessibilityRole(for: he) == .staticText else { continue }
                let title = text(of: he)
                guard !title.isEmpty else { continue }
                ax.prefix = title == title.uppercased() ? title.localizedCapitalized : title
            }
            return out
        }
        let out = collect([runtime.root], parent: nil)
        accessibilityElements = live
        return out
    }

    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return self }
        var nativeElements: [ObjectIdentifier: Element] = [:]
        let children = accessibilityChildren { native, element in
            nativeElements[ObjectIdentifier(native)] = element
        }
        let localPoint = convert(window.convertPoint(fromScreen: point), from: nil)

        func inlineLink(in ax: LoomAccessibilityElement) -> LoomAccessibilityElement {
            guard usesAccessibilityLinkFrames, ax.link == nil, ax.element?.kind == .text else { return ax }
            let links = ax.accessibilityChildren() as? [LoomAccessibilityElement]
            return links?.first { $0.link != nil && $0.hitTestFrame().contains(point) } ?? ax
        }

        func hit(_ children: [Any]) -> Any? {
            for child in children.reversed() {
                if let segment = child as? LoomSegmentAccessibilityItem, let element = segment.element,
                   accessibilityViewportContains(localPoint, element: element) {
                    let frame = rect(of: element)
                    let nearest = (element.renderObject as? SegmentsLayer).flatMap {
                        LoomSegmentsGeometry.nearestSlot(to: localPoint.x - frame.minX, frames: $0.slotFrames)
                    }
                    if nearest == segment.index && segment.accessibilityFrame().contains(point) { return segment }
                } else if let native = child as? NSView {
                    guard native.accessibilityFrame().contains(point),
                          let element = nativeElements[ObjectIdentifier(native)],
                          accessibilityViewportContains(localPoint, element: element) else { continue }
                    return native.accessibilityHitTest(point) ?? native
                } else if let ax = child as? LoomAccessibilityElement, let element = ax.element,
                          ax.hitTestFrame().contains(point), accessibilityViewportContains(localPoint, element: element) {
                    if let group = ax.groupChildren, let child = hit(group) { return child }
                    if ax.groupChildren == nil, accessibilityRole(for: element) == .tabGroup, element.hasSegmentsDescendant,
                       let child = hit(tabGroupChildren(of: element, parent: ax).filter { $0 is LoomSegmentAccessibilityItem }) { return child }
                    if let container = element.layoutParent, ordersHitsByDepth(container) {
                        for sibling in hitChildren(container).reversed() {
                            guard let siblingAX = accessibilityElements[ObjectIdentifier(sibling)],
                                  siblingAX.hitTestFrame().contains(point),
                                  accessibilityViewportContains(localPoint, element: sibling) else { continue }
                            return inlineLink(in: siblingAX)
                        }
                    }
                    return inlineLink(in: ax)
                }
            }
            return nil
        }
        return hit(children) ?? self
    }

    fileprivate var usesAccessibilityLinkFrames: Bool {
        trust == .app && runtime.document.meta["accessibilityLinkFrames"]?.isTruthy == true
    }

    private func accessibilityViewportContains(_ point: NSPoint, element: Element) -> Bool {
        var ancestor = element.layoutParent
        while let parent = ancestor {
            if parent.kind.isScroll && !rect(of: parent).contains(point) { return false }
            ancestor = parent.layoutParent
        }
        return true
    }

    public override var accessibilityFocusedUIElement: Any? {
        guard let f = focused else { return super.accessibilityFocusedUIElement }
        if let native = nativeView(for: f) { return native }
        var p: Element? = f
        while let x = p {
            if let ax = accessibilityElements[ObjectIdentifier(x)], ax.element === x { return ax }
            p = x.parent
        }
        return super.accessibilityFocusedUIElement
    }

    public override func isAccessibilityElement() -> Bool { false }
}
