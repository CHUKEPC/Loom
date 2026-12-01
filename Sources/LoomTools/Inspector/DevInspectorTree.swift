#if DEBUG
import AppKit
@_spi(LoomTools) import LoomUI
import LoomCore

public enum DevInspectorTree {
    public static func windowRect(_ rect: CGRect, in view: NSView) -> CGRect {
        let converted = view.convert(rect, to: nil)
        let height = view.window?.contentView?.bounds.height ?? converted.maxY
        return CGRect(x: converted.minX, y: height - converted.maxY, width: converted.width, height: converted.height)
    }

    public static func frameArray(_ rect: CGRect) -> [Double] {
        func clamp(_ v: CGFloat) -> Double { v.isFinite ? (Double(max(-1_000_000, min(1_000_000, v))) * 10).rounded() / 10 : 0 }
        return [clamp(rect.minX), clamp(rect.minY), clamp(rect.width), clamp(rect.height)]
    }

    public static func loom(_ view: LoomView, screen: String?, depth: Int, limit: Int) -> [String: Any] {
        var flags: [String: Element] = [:]
        for element in view.elements(where: { !$0.style.id.isEmpty }, limit: max(limit, 1) * 4) where flags[element.style.id] == nil {
            flags[element.style.id] = element
        }
        let active = view.activeElement
        var elements: [[String: Any]] = []
        for var item in view.agentTree(limit: limit) {
            if let level = item["depth"] as? Int, level > depth { continue }
            if let frame = item["frame"] as? [Int], frame.count == 4 {
                item["frame"] = frameArray(windowRect(CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]), in: view))
            }
            if let id = item["id"] as? String, let element = flags[id] {
                if element.style.disabled { item["disabled"] = true }
                if element === active { item["focused"] = true }
                if !view.automationVisible(element) { item["offscreen"] = true }
            }
            elements.append(item)
        }
        var out: [String: Any] = [
            "title": view.runtime.document.title,
            "frame": frameArray(windowRect(view.bounds, in: view)),
            "elements": elements,
        ]
        if let screen { out["screen"] = screen }
        return out
    }

    public static func element(_ id: String, in view: LoomView) -> CGRect? {
        guard let element = view.elements(where: { $0.style.id == id }, limit: 1).first else { return nil }
        return view.absoluteFrame(element)
    }

    public static func loomViews(in root: NSView) -> [LoomView] {
        var out: [LoomView] = []
        func visit(_ view: NSView) {
            if view.isHidden { return }
            if let loom = view as? LoomView {
                out.append(loom)
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return out
    }

    public static func legacy(_ root: NSView, depth: Int, limit: Int) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func visit(_ view: NSView, _ level: Int) {
            guard out.count < limit, level <= depth, !view.isHidden, view.alphaValue > 0 else { return }
            var item: [String: Any] = ["class": NSStringFromClass(type(of: view)), "depth": level, "frame": frameArray(windowRect(view.bounds, in: view))]
            let identifier = view.accessibilityIdentifier()
            if !identifier.isEmpty { item["axid"] = identifier }
            if let field = view as? NSTextField, !(view is NSSecureTextField), !field.stringValue.isEmpty { item["text"] = String(field.stringValue.prefix(200)) }
            if view is LoomView {
                item["loom"] = true
                out.append(item)
                return
            }
            out.append(item)
            for child in view.subviews { visit(child, level + 1) }
        }
        visit(root, 0)
        return out
    }

    public static func view(axid: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == axid { return root }
        for child in root.subviews where !child.isHidden {
            if let found = view(axid: axid, in: child) { return found }
        }
        return nil
    }
}
#endif
