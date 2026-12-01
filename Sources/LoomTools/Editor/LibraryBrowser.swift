import AppKit
import LoomCompiler
import LoomCore

final class LibraryBrowserView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private enum Row {
        case header(title: String, count: Int, imported: Bool, libraryName: String?)
        case entry(LoomDocEntry, libraryName: String?, imported: Bool)
    }

    var onInsert: ((LoomDocEntry, String?) -> Void)?
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Library Browser")
    private let countLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton(title: "×", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let filterControl = NSSegmentedControl()
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let detailView = DocDetailView()
    private let insertButton = NSButton(title: "Insert", target: nil, action: nil)
    private let detailPane = NSView()
    private let split = NSSplitView()

    private var source = ""
    private var data = LoomCompletionData()
    private var query = ""
    private var filter: LoomBrowserFilter = .all
    private var rows: [Row] = []
    private var didPlaceSplit = false

    private static let filterTabs: [(String, LoomBrowserFilter)] = [
        ("All", .all),
        ("Libs", .libraries),
        ("Prelude", .prelude),
        ("Stdlib", .stdlib),
        ("Views", .views),
        ("Mods", .modifiers),
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = EditorDesign.sidebarBackground(dark: isDark).cgColor
    }

    private func build() {
        wantsLayer = true
        applyAppearance()

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        closeButton.target = self
        closeButton.action = #selector(closePressed)
        closeButton.toolTip = "Hide Library Browser"

        let headerBar = NSStackView(views: [titleLabel, countLabel, NSView(), closeButton])
        headerBar.orientation = .horizontal
        headerBar.alignment = .centerY
        headerBar.spacing = 6
        headerBar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 4, right: 8)

        searchField.placeholderString = "Search functions, prelude, stdlib, views, modifiers…"
        searchField.controlSize = .small
        searchField.delegate = self

        filterControl.segmentCount = LibraryBrowserView.filterTabs.count
        for (i, tab) in LibraryBrowserView.filterTabs.enumerated() {
            filterControl.setLabel(tab.0, forSegment: i)
        }
        filterControl.selectedSegment = 0
        filterControl.controlSize = .small
        filterControl.segmentDistribution = .fillProportionally
        filterControl.target = self
        filterControl.action = #selector(filterChanged)

        let col = NSTableColumn(identifier: .init("entry"))
        col.width = 330
        table.addTableColumn(col)
        table.headerView = nil
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        if #available(macOS 11.0, *) { table.style = .plain }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(insertPressed)

        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder

        insertButton.bezelStyle = .rounded
        insertButton.controlSize = .small
        insertButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        insertButton.target = self
        insertButton.action = #selector(insertPressed)
        insertButton.isEnabled = false

        let detailFooter = NSStackView(views: [NSView(), insertButton])
        detailFooter.orientation = .horizontal
        detailFooter.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let detailSep = NSBox()
        detailSep.boxType = .separator

        for v in [detailView, detailSep, detailFooter] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            detailPane.addSubview(v)
        }
        NSLayoutConstraint.activate([
            detailView.topAnchor.constraint(equalTo: detailPane.topAnchor),
            detailView.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailView.bottomAnchor.constraint(equalTo: detailSep.topAnchor),
            detailSep.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailSep.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailSep.bottomAnchor.constraint(equalTo: detailFooter.topAnchor),
            detailFooter.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailFooter.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailFooter.bottomAnchor.constraint(equalTo: detailPane.bottomAnchor),
            detailFooter.heightAnchor.constraint(equalToConstant: 34),
        ])

        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(tableScroll)
        split.addArrangedSubview(detailPane)

        let topSep = NSBox()
        topSep.boxType = .separator

        for v in [headerBar, searchField, filterControl, topSep, split] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 30),
            searchField.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 2),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            searchField.heightAnchor.constraint(equalToConstant: 22),
            filterControl.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            filterControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            filterControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            filterControl.heightAnchor.constraint(equalToConstant: 22),
            topSep.topAnchor.constraint(equalTo: filterControl.bottomAnchor, constant: 6),
            topSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: leadingAnchor),
            split.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.bottomAnchor.constraint(equalTo: bottomAnchor),
            tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            detailPane.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
    }

    override func layout() {
        super.layout()
        if !didPlaceSplit && split.bounds.height > 320 {
            didPlaceSplit = true
            split.setPosition((split.bounds.height * 0.50).rounded(), ofDividerAt: 0)
        }
    }

    func update(source: String, data: LoomCompletionData) {
        self.source = source
        self.data = data
        reload()
    }

    func setQuery(_ value: String) {
        query = value
        searchField.stringValue = value
        reload()
    }

    func setFilter(_ value: LoomBrowserFilter) {
        filter = value
        if let idx = LibraryBrowserView.filterTabs.firstIndex(where: { $0.1 == value }) {
            filterControl.selectedSegment = idx
        }
        reload()
    }

    @discardableResult
    func selectEntry(named name: String, kind: LoomDocEntry.Kind? = nil) -> Bool {
        if let row = findRow(named: name, kind: kind) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
            refreshSelection()
            return true
        }
        if !query.isEmpty || filter != .all {
            query = ""
            searchField.stringValue = ""
            filter = .all
            filterControl.selectedSegment = 0
            reload()
            if let row = findRow(named: name, kind: kind) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                table.scrollRowToVisible(row)
                refreshSelection()
                return true
            }
        }
        return false
    }

    private func findRow(named name: String, kind: LoomDocEntry.Kind? = nil) -> Int? {
        rows.firstIndex { row in
            guard case let .entry(entry, _, _) = row, kind == nil || entry.kind == kind else { return false }
            return entry.qualifiedName == name || entry.name == name || ".\(entry.name)" == name
        }
    }

    var visibleEntryNames: [String] {
        rows.compactMap { row in
            if case let .entry(entry, _, _) = row { return entry.qualifiedName }
            return nil
        }
    }

    var selectedEntry: LoomDocEntry? {
        let r = table.selectedRow
        guard r >= 0 && r < rows.count, case let .entry(entry, _, _) = rows[r] else { return nil }
        return entry
    }

    @discardableResult
    func insertSelected() -> Bool {
        let r = table.selectedRow
        guard r >= 0 && r < rows.count, case let .entry(entry, libName, imported) = rows[r] else { return false }
        let missingImport = imported ? nil : libName
        onInsert?(entry, missingImport)
        return true
    }

    private func reload() {
        let previousEntry = selectedEntry
        let sections = LoomCompletion.browserSections(source: source, data: data, query: query, filter: filter)
        var built: [Row] = []
        var total = 0
        for sec in sections {
            built.append(.header(title: sec.title, count: sec.items.count, imported: sec.imported, libraryName: sec.libraryName))
            for item in sec.items {
                built.append(.entry(item, libraryName: sec.libraryName, imported: sec.imported))
                total += 1
            }
        }
        rows = built
        countLabel.stringValue = "\(total) items"
        table.reloadData()
        if let previousEntry, let idx = findRow(named: previousEntry.qualifiedName, kind: previousEntry.kind) {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else if let first = rows.firstIndex(where: { if case .entry = $0 { return true }; return false }) {
            table.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
        }
        refreshSelection()
    }

    private func refreshSelection() {
        let r = table.selectedRow
        guard r >= 0 && r < rows.count, case let .entry(entry, libName, imported) = rows[r] else {
            detailView.display(nil)
            insertButton.isEnabled = false
            insertButton.title = "Insert"
            return
        }
        detailView.display(entry)
        insertButton.isEnabled = true
        if let libName, !imported {
            insertButton.title = "Insert + import \(libName)"
        } else {
            insertButton.title = "Insert"
        }
    }

    @objc private func filterChanged() {
        let idx = filterControl.selectedSegment
        guard idx >= 0 && idx < LibraryBrowserView.filterTabs.count else { return }
        filter = LibraryBrowserView.filterTabs[idx].1
        reload()
    }

    @objc private func insertPressed() {
        _ = insertSelected()
    }

    @objc private func closePressed() {
        onClose?()
    }

    func controlTextDidChange(_ obj: Notification) {
        query = searchField.stringValue
        reload()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 24 }
        return 36
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case let .header(title, count, imported, libName):
            let id = NSUserInterfaceItemIdentifier("browser.header")
            let view = (tableView.makeView(withIdentifier: id, owner: nil) as? BrowserHeaderCell) ?? BrowserHeaderCell(identifier: id)
            view.configure(title: title, count: count, imported: imported, isLibrary: libName != nil)
            return view
        case let .entry(entry, _, _):
            let id = NSUserInterfaceItemIdentifier("browser.entry")
            let view = (tableView.makeView(withIdentifier: id, owner: nil) as? BrowserEntryCell) ?? BrowserEntryCell(identifier: id)
            view.configure(entry)
            return view
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshSelection()
    }
}

private final class BrowserHeaderCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let badge = PillBadgeView()
    private let count = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        title.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        title.textColor = .secondaryLabelColor
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.textColor = .tertiaryLabelColor
        for v in [title, badge, count] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.heightAnchor.constraint(equalToConstant: 14),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title text: String, count n: Int, imported: Bool, isLibrary: Bool) {
        title.stringValue = text.uppercased()
        count.stringValue = "\(n)"
        if isLibrary && imported {
            badge.configure(text: "imported", color: .systemGreen, subtle: true)
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }
    }
}

private final class BrowserEntryCell: NSTableCellView {
    private let badge = PillBadgeView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let trustBadge = PillBadgeView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private var currentEntry: LoomDocEntry?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        nameLabel.font = NSFont.loomMonospaced(ofSize: 11.5, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.maximumNumberOfLines = 1
        summaryLabel.font = NSFont.systemFont(ofSize: 10)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.usesSingleLineMode = true
        summaryLabel.maximumNumberOfLines = 1
        for v in [badge, nameLabel, trustBadge, summaryLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            badge.widthAnchor.constraint(equalToConstant: 48),
            badge.heightAnchor.constraint(equalToConstant: 15),
            nameLabel.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 4),
            trustBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trustBadge.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trustBadge.heightAnchor.constraint(equalToConstant: 15),
            summaryLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            summaryLabel.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 2),
        ])
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func configure(_ entry: LoomDocEntry) {
        currentEntry = entry
        badge.configure(text: entry.kind.badgeText, color: DocBadgePalette.color(for: entry.kind))
        nameLabel.stringValue = entry.name
        summaryLabel.stringValue = entry.summary
        applyColors()
    }

    private func applyColors() {
        guard let entry = currentEntry else { return }
        let selected = backgroundStyle == .emphasized
        nameLabel.textColor = selected ? .white : .labelColor
        summaryLabel.textColor = selected ? NSColor.white.withAlphaComponent(0.82) : .secondaryLabelColor
        if let perm = entry.permission, !perm.isEmpty {
            trustBadge.configure(text: perm, color: DocBadgePalette.trustColor(access: entry.access, permission: perm), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else if let access = entry.access, access != .public {
            trustBadge.configure(text: access.name, color: DocBadgePalette.trustColor(access: access, permission: nil), subtle: true, onSelection: selected)
            trustBadge.isHidden = false
        } else {
            trustBadge.isHidden = true
        }
    }
}
