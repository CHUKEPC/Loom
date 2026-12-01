import AppKit
import LoomCore
import LoomUI

final class EditorTree: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTabViewDelegate {
    let scroll = NSScrollView()
    let outline = NSOutlineView()
    weak var preview: LoomView? {
        didSet { if preview !== oldValue { selected = nil; reload() } }
    }
    var onSelect: ((Element?) -> Void)?
    private(set) var selected: Element?
    private var visible = false
    private var pending = false
    private var revealing = false

    override init() {
        super.init()
        let columns: [(String, String, CGFloat)] = [("element", "Element", 240), ("frame", "Frame", 160), ("layers", "Layers", 58), ("flags", "Flags", 110)]
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            outline.addTableColumn(c)
            if id == "element" { outline.outlineTableColumn = c }
        }
        outline.dataSource = self
        outline.delegate = self
        outline.rowHeight = 22
        outline.usesAlternatingRowBackgroundColors = false
        outline.autoresizesOutlineColumn = false
        outline.indentationPerLevel = 14
        if #available(macOS 11.0, *) { outline.style = .plain }
        outline.setAccessibilityLabel("Element tree")
        outline.setAccessibilityIdentifier("editor.tree")
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
    }

    func setVisible(_ isVisible: Bool) {
        visible = isVisible
        if visible { reload() }
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        visible = (tabViewItem?.identifier as? String) == "tree"
        if visible { reload() }
    }

    func setNeedsReload() {
        guard visible, !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            self.pending = false
            self.reload()
        }
    }

    func reload() {
        guard visible else { return }
        let keep = selected
        outline.reloadData()
        if let root = preview?.runtime.root {
            outline.expandItem(root)
            for c in root.children { outline.expandItem(c) }
        }
        if let keep = keep, keep.parent != nil || keep === preview?.runtime.root {
            reveal(keep)
        } else {
            selected = nil
        }
    }

    func reveal(_ e: Element) {
        var chain: [Element] = []
        var p: Element? = e.parent
        while let x = p { chain.append(x); p = x.parent }
        for x in chain.reversed() { outline.expandItem(x) }
        let row = outline.row(forItem: e)
        selected = e
        guard row >= 0 else { return }
        revealing = true
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        revealing = false
    }

    var rows: [String] {
        (0..<outline.numberOfRows).compactMap { row in (outline.item(atRow: row) as? Element).map { String(repeating: "  ", count: outline.level(forRow: row)) + label($0) } }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let e = item as? Element { return e.children.count }
        return preview == nil ? 0 : 1
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let e = item as? Element else { return preview!.runtime.root! }
        return e.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Element).map { !$0.children.isEmpty } ?? false
    }

    func label(_ e: Element) -> String {
        let id = e.style.id
        return id.isEmpty ? "\(e.kind)" : "\(e.kind) #\(id)"
    }

    static func layerCount(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
    }

    static func layerCount(_ e: Element) -> Int {
        if let layer = e.renderObject as? CALayer { return layerCount(layer) }
        return e.children.reduce(0) { $0 + layerCount($1) }
    }

    func flags(_ e: Element) -> String {
        var out: [String] = []
        if e.style.hidden { out.append("hidden") } else if !e.rendered { out.append("culled") }
        if e.isLazy { out.append("lazy \(e.rowCount)") }
        return out.joined(separator: " ")
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let e = item as? Element else { return nil }
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "frame":
            let f = preview?.renderedFrame(e) ?? e.frame
            text = String(format: "%.0f, %.0f  %.0f×%.0f", f.minX, f.minY, f.width, f.height)
        case "layers":
            text = "\(EditorTree.layerCount(e))"
        case "flags":
            text = flags(e)
        default:
            text = label(e)
        }
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.loomMonospaced(ofSize: 11, weight: tableColumn?.identifier.rawValue == "element" ? .medium : .regular)
        field.lineBreakMode = .byTruncatingTail
        if tableColumn?.identifier.rawValue == "flags" || (e.style.hidden || !e.rendered) { field.textColor = .secondaryLabelColor }
        return field
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !revealing else { return }
        let row = outline.selectedRow
        selected = row >= 0 ? outline.item(atRow: row) as? Element : nil
        onSelect?(selected)
    }
}
