import AppKit

final class SidebarHeaderDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        if let window {
            window.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}

final class SidebarTableView: NSTableView {
    var onHoverRow: ((Int?) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let r = row(at: local)
        onHoverRow?(r >= 0 ? r : nil)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverRow?(nil)
    }
}

final class SidebarRowView: NSTableRowView {
    var isDark = false
    var isRowSelected = false
    var isHovered = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        selectionHighlightStyle = .none
    }

    required init?(coder: NSCoder) { fatalError() }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isRowSelected || isHovered else { return }
        let pill = bounds.insetBy(dx: 8, dy: 1.5)
        guard pill.width > 4, pill.height > 4 else { return }
        let path = NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10)
        if isRowSelected {
            EditorDesign.listSelection(dark: isDark).setFill()
        } else {
            EditorDesign.listHover(dark: isDark).setFill()
        }
        path.fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {}
}

final class SidebarItemCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let inlineDetailLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let topRow = NSStackView()

    private var rawSubtitle = ""
    private var isItemSelected = false

    var isShowingSecondaryText: Bool {
        !subtitleLabel.isHidden || !inlineDetailLabel.isHidden
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        inlineDetailLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        inlineDetailLabel.lineBreakMode = .byTruncatingTail
        inlineDetailLabel.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        inlineDetailLabel.isHidden = true

        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6
        topRow.addArrangedSubview(titleLabel)
        topRow.addArrangedSubview(inlineDetailLabel)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.addArrangedSubview(topRow)
        textStack.addArrangedSubview(subtitleLabel)

        for v in [iconView, textStack] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),
            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, subtitle: String, icon: String, selected: Bool, hovered: Bool, dark: Bool) {
        rawSubtitle = subtitle
        titleLabel.stringValue = title
        inlineDetailLabel.stringValue = subtitle
        subtitleLabel.stringValue = subtitle
        iconView.image = EditorDesign.symbolImage(icon, pointSize: 13.5, weight: .medium)
        toolTip = subtitle.isEmpty ? nil : subtitle
        setState(selected: selected, hovered: hovered, dark: dark)
    }

    func setState(selected: Bool, hovered: Bool, dark: Bool) {
        isItemSelected = selected
        let hasSubtitle = !rawSubtitle.isEmpty
        subtitleLabel.isHidden = !(selected && hasSubtitle)
        inlineDetailLabel.isHidden = !(!selected && hovered && hasSubtitle)
        applyAppearance(dark: dark)
    }

    func applyAppearance(dark: Bool) {
        if isItemSelected {
            let fg = EditorDesign.listSelectionText(dark: dark)
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = fg
            subtitleLabel.textColor = fg.withAlphaComponent(0.84)
            inlineDetailLabel.textColor = fg.withAlphaComponent(0.84)
            if #available(macOS 10.14, *) { iconView.contentTintColor = fg }
        } else {
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            titleLabel.textColor = EditorDesign.text(dark: dark)
            subtitleLabel.textColor = EditorDesign.secondary(dark: dark)
            inlineDetailLabel.textColor = EditorDesign.muted(dark: dark)
            if #available(macOS 10.14, *) { iconView.contentTintColor = EditorDesign.accent(dark: dark) }
        }
    }
}

final class SidebarSectionHeaderCell: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var topOffset: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        titleLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        for v in [titleLabel, countLabel, chevron] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let titleY = titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2)
        topOffset = titleY
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleY,
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: countLabel.trailingAnchor, constant: 4),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 8),
            chevron.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int, collapsed: Bool, isFirst: Bool, dark: Bool) {
        topOffset?.constant = isFirst ? 1 : 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: EditorDesign.sectionHeader(dark: dark),
            .kern: 0.4,
        ]
        titleLabel.attributedStringValue = NSAttributedString(string: title.uppercased(), attributes: attributes)
        countLabel.stringValue = "\(count)"
        chevron.image = EditorDesign.symbolImage(collapsed ? "chevron.right" : "chevron.down", pointSize: 8, weight: .semibold)
        applyAppearance(dark: dark)
    }

    func applyAppearance(dark: Bool) {
        let color = EditorDesign.sectionHeader(dark: dark)
        let current = titleLabel.stringValue
        if !current.isEmpty {
            titleLabel.attributedStringValue = NSAttributedString(string: current, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: color,
                .kern: 0.4,
            ])
        }
        countLabel.textColor = EditorDesign.muted(dark: dark)
        if #available(macOS 10.14, *) { chevron.contentTintColor = EditorDesign.muted(dark: dark) }
    }
}
