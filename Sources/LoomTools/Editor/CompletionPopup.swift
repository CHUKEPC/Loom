import AppKit
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI

final class CompletionPopup: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let rowHeight: CGFloat = 40
    static let listWidth: CGFloat = 450
    static let detailWidth: CGFloat = 360
    static let width: CGFloat = listWidth + detailWidth + 1
    static let visibleRows = 7

    private let panel: NSPanel
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let divider = NSView()
    private let detailView = DocDetailView()
    private(set) var items: [LoomCompletionItem] = []
    private(set) var range = NSRange(location: 0, length: 0)
    private var partial = ""
    var onAccept: ((LoomCompletionItem) -> Void)?

    var isVisible: Bool { panel.isVisible }
    var selected: LoomCompletionItem? { table.selectedRow >= 0 && table.selectedRow < items.count ? items[table.selectedRow] : nil }
    var selectedDoc: LoomDocEntry? { selected?.doc }

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CompletionPopup.width, height: 274), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.75
        effect.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.8).cgColor

        let column = NSTableColumn(identifier: .init("item"))
        column.width = CompletionPopup.listWidth - 16
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = CompletionPopup.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        if #available(macOS 11.0, *) { table.style = .plain }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.refusesFirstResponder = true

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.loomSeparator.cgColor

        effect.addSubview(scroll)
        effect.addSubview(divider)
        effect.addSubview(detailView)
        panel.contentView = effect
    }

    func show(items: [LoomCompletionItem], range: NSRange, partial: String, anchor: NSRect, parent: NSWindow) {
        self.items = items
        self.range = range
        self.partial = partial
        table.reloadData()
        let hasDetail = items.contains { $0.doc != nil }
        let totalWidth = hasDetail ? CompletionPopup.width : CompletionPopup.listWidth
        let minHeight: CGFloat = hasDetail ? 210 : 46
        let listHeight = CGFloat(min(items.count, CompletionPopup.visibleRows)) * CompletionPopup.rowHeight + 8
        let height = max(minHeight, listHeight)

        var origin = NSPoint(x: anchor.minX - 24, y: anchor.minY - height - 3)
        let boundsFrame = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -16, dy: -16)
        if origin.y < boundsFrame.minY { origin.y = anchor.maxY + 3 }
        origin.y = max(boundsFrame.minY, min(origin.y, boundsFrame.maxY - height))
        origin.x = min(max(boundsFrame.minX, origin.x), boundsFrame.maxX - totalWidth)
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: totalWidth, height: height)), display: false)
        let bounds = panel.contentView!.bounds
        scroll.frame = NSRect(x: 0, y: 4, width: CompletionPopup.listWidth, height: bounds.height - 8)
        divider.isHidden = !hasDetail
        detailView.isHidden = !hasDetail
        if hasDetail {
            divider.frame = NSRect(x: CompletionPopup.listWidth, y: 0, width: 1, height: bounds.height)
            detailView.frame = NSRect(x: CompletionPopup.listWidth + 1, y: 0, width: bounds.width - CompletionPopup.listWidth - 1, height: bounds.height)
        }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)
        updateDetail()
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = min(max(0, table.selectedRow + delta), items.count - 1)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        updateDetail()
    }

    private func updateDetail() {
        detailView.display(selected?.doc)
    }

    @objc private func doubleClicked() {
        if let item = selected { onAccept?(item) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { EmphasizedRow() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("completion")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? CompletionCell) ?? CompletionCell(identifier: id)
        if row < items.count { cell.configure(items[row], partial: partial) }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateDetail()
    }
}

private final class EmphasizedRow: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}

private final class CompletionCell: NSTableCellView {
    private let badge = PillBadgeView()
    private let label = NSTextField(labelWithString: "")
    private let trustBadge = PillBadgeView()
    private let summary = NSTextField(labelWithString: "")
    private var currentItem: LoomCompletionItem?
    private var currentPartial = ""

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = NSFont.loomMonospaced(ofSize: 11.5, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        summary.font = NSFont.systemFont(ofSize: 10.5)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        summary.usesSingleLineMode = true
        summary.maximumNumberOfLines = 1
        for v in [badge, label, trustBadge, summary] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        textField = label
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            badge.widthAnchor.constraint(equalToConstant: 48),
            badge.heightAnchor.constraint(equalToConstant: 15),
            label.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 7),
            label.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            trustBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trustBadge.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.heightAnchor.constraint(equalToConstant: 15),
            summary.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            summary.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 3),
        ])
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func configure(_ item: LoomCompletionItem, partial: String) {
        currentItem = item
        currentPartial = partial
        badge.configure(text: item.kind.badgeText, color: DocBadgePalette.color(for: item.kind))
        summary.stringValue = item.summary.isEmpty ? item.detail : item.summary
        applyColors()
    }

    private func applyColors() {
        guard let item = currentItem else { return }
        let selected = backgroundStyle == .emphasized
        let displaySig = CompletionCell.compactSignature(for: item)
        let primaryColor: NSColor = selected ? .white : .labelColor
        let secondaryColor: NSColor = selected ? NSColor.white.withAlphaComponent(0.82) : .secondaryLabelColor
        let attr = NSMutableAttributedString(string: displaySig, attributes: [
            .font: NSFont.loomMonospaced(ofSize: 11.5, weight: .regular),
            .foregroundColor: primaryColor,
        ])
        let labelLen = (item.label as NSString).length
        if labelLen < attr.length {
            attr.addAttribute(.foregroundColor, value: secondaryColor, range: NSRange(location: labelLen, length: attr.length - labelLen))
        }
        if !currentPartial.isEmpty, item.label.lowercased().hasPrefix(currentPartial.lowercased()) {
            let matchLen = min((currentPartial as NSString).length, labelLen)
            attr.addAttribute(.font, value: NSFont.loomMonospaced(ofSize: 11.5, weight: .bold), range: NSRange(location: 0, length: matchLen))
        }
        label.attributedStringValue = attr
        summary.textColor = secondaryColor

        if let perm = item.permission, !perm.isEmpty {
            trustBadge.configure(text: perm, color: DocBadgePalette.trustColor(access: item.access, permission: perm), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else if let access = item.access, access != .public {
            trustBadge.configure(text: access.name, color: DocBadgePalette.trustColor(access: access, permission: nil), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else {
            trustBadge.isHidden = true
        }
    }

    private static func compactSignature(for item: LoomCompletionItem) -> String {
        guard let doc = item.doc else { return item.label }
        switch item.kind {
        case .pure, .action, .source, .async, .component, .function, .timer:
            if !doc.parameters.isEmpty {
                let params = doc.parameters.map(\.displayLabel).joined(separator: ", ")
                let ret = doc.returnType.map { " -> \($0)" } ?? ""
                return "\(item.label)(\(params))\(ret)"
            }
            if let ret = doc.returnType, !ret.isEmpty {
                return "\(item.label)() -> \(ret)"
            }
            return "\(item.label)()"
        case .modifier:
            if !doc.parameters.isEmpty {
                let params = doc.parameters.map(\.displayLabel).joined(separator: ", ")
                return "\(item.label)(\(params))"
            }
            return item.label
        case .field:
            if let ret = doc.returnType, !ret.isEmpty {
                return "\(item.label): \(ret)"
            }
            return item.label
        default:
            return item.label
        }
    }
}
