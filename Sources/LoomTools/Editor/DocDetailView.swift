import AppKit
import LoomCompiler
import LoomCore

enum DocBadgePalette {
    static func color(for kind: LoomCompletionItem.Kind) -> NSColor {
        switch kind {
        case .view: return .systemTeal
        case .component: return .systemPurple
        case .modifier: return .systemBlue
        case .token: return .systemOrange
        case .state: return .systemGreen
        case .keyword: return .systemPink
        case .function: return .loomIndigo
        case .string: return .systemRed
        case .value: return .systemBrown
        case .pure: return .loomIndigo
        case .action: return .systemOrange
        case .source: return .systemTeal
        case .async: return .systemPurple
        case .library: return NSColor(srgbRed: 0.22, green: 0.50, blue: 0.85, alpha: 1)
        case .timer: return .systemPink
        case .type: return NSColor(srgbRed: 0.14, green: 0.62, blue: 0.72, alpha: 1)
        case .field: return .systemGreen
        case .enumCase: return .systemBrown
        }
    }

    static func color(for kind: LoomDocEntry.Kind) -> NSColor {
        switch kind {
        case .pure: return .loomIndigo
        case .action: return .systemOrange
        case .source: return .systemTeal
        case .async: return .systemPurple
        case .view: return .systemTeal
        case .component: return .systemPurple
        case .modifier: return .systemBlue
        case .stdlib: return .loomIndigo
        case .timer: return .systemPink
        case .library: return NSColor(srgbRed: 0.22, green: 0.50, blue: 0.85, alpha: 1)
        case .state: return .systemGreen
        case .field: return .systemGreen
        case .enumCase: return .systemBrown
        case .type: return NSColor(srgbRed: 0.14, green: 0.62, blue: 0.72, alpha: 1)
        case .keyword: return .systemPink
        case .token: return .systemOrange
        case .string: return .systemRed
        case .value: return .systemBrown
        }
    }

    static func trustColor(access: LoomAccess?, permission: String?) -> NSColor {
        if let permission, !permission.isEmpty {
            return .systemBlue
        }
        switch access {
        case .app: return .systemRed
        case .user: return .systemOrange
        case .public: return .systemGreen
        case nil: return .secondaryLabelColor
        }
    }
}

final class PillBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        label.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byClipping
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, color: NSColor, subtle: Bool = false, onSelection: Bool = false) {
        label.stringValue = text
        if onSelection {
            label.textColor = .white
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        } else if subtle {
            label.textColor = color
            layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = color.withAlphaComponent(0.40).cgColor
        } else {
            label.textColor = .white
            layer?.backgroundColor = color.withAlphaComponent(0.92).cgColor
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
        invalidateIntrinsicContentSize()
    }
}

final class FlippedStackHost: NSView {
    override var isFlipped: Bool { true }
}

enum DocPreviewAttachment {
    case color(NSColor, title: String, detail: String)
    case image(NSImage, title: String)
}

final class DocDetailView: NSView {
    private let scroll = NSScrollView()
    private let documentHost = FlippedStackHost()
    private let stack = NSStackView()
    private let previewCard = NSView()
    private let previewSwatch = NSView()
    private let previewImageView = NSImageView()
    private let previewTitle = NSTextField(labelWithString: "")
    private let previewSubtitle = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let kindBadge = PillBadgeView()
    private let trustBadge = PillBadgeView()
    private let categoryLabel = NSTextField(labelWithString: "")
    private let signatureCard = NSView()
    private let signatureLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let paramsHeader = NSTextField(labelWithString: "Parameters")
    private let paramsLabel = NSTextField(wrappingLabelWithString: "")
    private let returnsHeader = NSTextField(labelWithString: "Returns")
    private let returnsLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleHeader = NSTextField(labelWithString: "Example")
    private let exampleCard = NSView()
    private let exampleLabel = NSTextField(wrappingLabelWithString: "")
    private let snippetHeader = NSTextField(labelWithString: "Definition")
    private let snippetCard = NSView()
    private let snippetLabel = NSTextField(wrappingLabelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "Select an item to inspect its documentation.")
    private(set) var entry: LoomDocEntry?

    var footerHint: String? {
        didSet {
            footerLabel.stringValue = footerHint ?? ""
            footerLabel.isHidden = (footerHint ?? "").isEmpty || entry == nil
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func styleCard(_ view: NSView, label: NSTextField) {
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.6).cgColor
        label.font = NSFont.loomMonospaced(ofSize: 11, weight: .regular)
        label.textColor = .labelColor
        label.isSelectable = true
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])
    }

    private func styleSectionHeader(_ label: NSTextField) {
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
    }

    private func build() {
        titleLabel.font = NSFont.loomMonospaced(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle

        categoryLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        categoryLabel.textColor = .tertiaryLabelColor
        categoryLabel.lineBreakMode = .byTruncatingTail

        titleLabel.usesSingleLineMode = true
        titleLabel.maximumNumberOfLines = 1
        let badgeRow = NSStackView(views: [kindBadge, trustBadge, categoryLabel])
        badgeRow.orientation = .horizontal
        badgeRow.alignment = .centerY
        badgeRow.spacing = 6
        kindBadge.heightAnchor.constraint(equalToConstant: 16).isActive = true
        trustBadge.heightAnchor.constraint(equalToConstant: 16).isActive = true

        styleCard(signatureCard, label: signatureLabel)
        signatureLabel.font = NSFont.loomMonospaced(ofSize: 11, weight: .medium)

        bodyLabel.font = NSFont.systemFont(ofSize: 11.5)
        bodyLabel.textColor = .labelColor
        bodyLabel.isSelectable = true
        bodyLabel.maximumNumberOfLines = 0

        styleSectionHeader(paramsHeader)
        paramsLabel.font = NSFont.systemFont(ofSize: 11)
        paramsLabel.textColor = .labelColor
        paramsLabel.isSelectable = true
        paramsLabel.maximumNumberOfLines = 0

        styleSectionHeader(returnsHeader)
        returnsLabel.font = NSFont.systemFont(ofSize: 11)
        returnsLabel.textColor = .labelColor
        returnsLabel.isSelectable = true
        returnsLabel.maximumNumberOfLines = 0

        styleSectionHeader(exampleHeader)
        styleCard(exampleCard, label: exampleLabel)

        styleSectionHeader(snippetHeader)
        styleCard(snippetCard, label: snippetLabel)
        snippetLabel.font = NSFont.loomMonospaced(ofSize: 10.5, weight: .regular)

        footerLabel.font = NSFont.systemFont(ofSize: 10)
        footerLabel.textColor = .tertiaryLabelColor
        footerLabel.isHidden = true

        previewCard.wantsLayer = true
        previewCard.layer?.cornerRadius = 8
        previewCard.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        previewCard.layer?.borderWidth = 0.5
        previewCard.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.6).cgColor
        previewSwatch.wantsLayer = true
        previewSwatch.layer?.cornerRadius = 6
        previewSwatch.layer?.borderWidth = 0.75
        previewSwatch.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewTitle.font = NSFont.loomMonospaced(ofSize: 11.5, weight: .semibold)
        previewTitle.textColor = .labelColor
        previewSubtitle.font = NSFont.loomMonospaced(ofSize: 10.5, weight: .regular)
        previewSubtitle.textColor = .secondaryLabelColor
        for v in [previewSwatch, previewImageView, previewTitle, previewSubtitle] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            previewCard.addSubview(v)
        }
        NSLayoutConstraint.activate([
            previewSwatch.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 8),
            previewSwatch.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
            previewSwatch.widthAnchor.constraint(equalToConstant: 28),
            previewSwatch.heightAnchor.constraint(equalToConstant: 28),
            previewImageView.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 8),
            previewImageView.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
            previewImageView.widthAnchor.constraint(equalToConstant: 28),
            previewImageView.heightAnchor.constraint(equalToConstant: 28),
            previewTitle.leadingAnchor.constraint(equalTo: previewSwatch.trailingAnchor, constant: 10),
            previewTitle.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -8),
            previewTitle.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 6),
            previewSubtitle.leadingAnchor.constraint(equalTo: previewTitle.leadingAnchor),
            previewSubtitle.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -8),
            previewSubtitle.topAnchor.constraint(equalTo: previewTitle.bottomAnchor, constant: 2),
            previewSubtitle.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -6),
            previewCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 42),
        ])
        previewCard.isHidden = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        for v in [titleLabel, badgeRow, previewCard, signatureCard, bodyLabel, paramsHeader, paramsLabel, returnsHeader, returnsLabel, exampleHeader, exampleCard, snippetHeader, snippetCard, footerLabel] as [NSView] {
            stack.addArrangedSubview(v)
        }
        for fullWidth in [titleLabel, previewCard, signatureCard, bodyLabel, paramsLabel, returnsLabel, exampleCard, snippetCard] as [NSView] {
            let c = fullWidth.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24)
            c.priority = .defaultHigh
            c.isActive = true
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        documentHost.addSubview(stack)
        documentHost.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: documentHost.topAnchor),
            stack.leadingAnchor.constraint(equalTo: documentHost.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentHost.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: documentHost.bottomAnchor),
        ])

        scroll.documentView = documentHost
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        emptyLabel.font = NSFont.systemFont(ofSize: 11.5)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            documentHost.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
        ])

        display(nil)
    }

    func display(_ doc: LoomDocEntry?, preview: DocPreviewAttachment? = nil) {
        entry = doc
        guard let doc else {
            scroll.isHidden = true
            emptyLabel.isHidden = false
            previewCard.isHidden = true
            return
        }
        scroll.isHidden = false
        emptyLabel.isHidden = true

        switch preview {
        case let .color(color, title, detail):
            previewCard.isHidden = false
            previewSwatch.isHidden = false
            previewImageView.isHidden = true
            previewSwatch.layer?.backgroundColor = color.cgColor
            previewTitle.stringValue = title
            previewSubtitle.stringValue = detail
        case let .image(image, title):
            previewCard.isHidden = false
            previewSwatch.isHidden = true
            previewImageView.isHidden = false
            previewImageView.image = image
            previewTitle.stringValue = title
            previewSubtitle.stringValue = String(format: "%.0f × %.0f pt", image.size.width, image.size.height)
        case nil:
            previewCard.isHidden = true
        }

        titleLabel.stringValue = doc.qualifiedName
        kindBadge.configure(text: doc.kind.badgeText, color: DocBadgePalette.color(for: doc.kind))
        if let trust = doc.trustDisplay {
            trustBadge.configure(text: trust, color: DocBadgePalette.trustColor(access: doc.access, permission: doc.permission), subtle: true)
            trustBadge.isHidden = false
        } else {
            trustBadge.isHidden = true
        }
        categoryLabel.stringValue = doc.category
        signatureLabel.stringValue = doc.signature
        bodyLabel.stringValue = doc.detail.isEmpty ? doc.summary : doc.detail
        bodyLabel.isHidden = bodyLabel.stringValue.isEmpty

        if doc.parameters.isEmpty {
            paramsHeader.isHidden = true
            paramsLabel.isHidden = true
        } else {
            paramsHeader.isHidden = false
            paramsLabel.isHidden = false
            let attr = NSMutableAttributedString()
            let mono = NSFont.loomMonospaced(ofSize: 11, weight: .medium)
            let regular = NSFont.systemFont(ofSize: 11)
            for (idx, param) in doc.parameters.enumerated() {
                if idx > 0 { attr.append(NSAttributedString(string: "\n")) }
                attr.append(NSAttributedString(string: "• ", attributes: [.font: regular, .foregroundColor: NSColor.tertiaryLabelColor]))
                attr.append(NSAttributedString(string: param.displayLabel, attributes: [.font: mono, .foregroundColor: NSColor.labelColor]))
                if let ps = param.summary, !ps.isEmpty {
                    attr.append(NSAttributedString(string: " — \(ps)", attributes: [.font: regular, .foregroundColor: NSColor.secondaryLabelColor]))
                }
            }
            paramsLabel.attributedStringValue = attr
        }

        if doc.returnType != nil || doc.returnShape != nil {
            returnsHeader.isHidden = false
            returnsLabel.isHidden = false
            let attr = NSMutableAttributedString()
            let mono = NSFont.loomMonospaced(ofSize: 11, weight: .medium)
            let regular = NSFont.systemFont(ofSize: 11)
            if let ret = doc.returnType, !ret.isEmpty {
                attr.append(NSAttributedString(string: ret, attributes: [.font: mono, .foregroundColor: NSColor.labelColor]))
            }
            if let shape = doc.returnShape, !shape.isEmpty {
                if attr.length > 0 { attr.append(NSAttributedString(string: "\n")) }
                attr.append(NSAttributedString(string: shape, attributes: [.font: regular, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            returnsLabel.attributedStringValue = attr
        } else {
            returnsHeader.isHidden = true
            returnsLabel.isHidden = true
        }

        if let example = doc.example, !example.isEmpty {
            exampleHeader.isHidden = false
            exampleCard.isHidden = false
            exampleLabel.stringValue = example
        } else {
            exampleHeader.isHidden = true
            exampleCard.isHidden = true
        }

        if case let .prelude(_, _, snippet)? = doc.sourceLocation, !snippet.isEmpty {
            snippetHeader.isHidden = false
            snippetCard.isHidden = false
            snippetLabel.stringValue = snippet
        } else {
            snippetHeader.isHidden = true
            snippetCard.isHidden = true
        }

        footerLabel.isHidden = (footerHint ?? "").isEmpty
        scroll.documentView?.scroll(.zero)
        needsLayout = true
    }

    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        frame = NSRect(x: 0, y: 0, width: width, height: 800)
        layoutSubtreeIfNeeded()
        return max(96, stack.fittingSize.height + 4)
    }

    var renderedText: String {
        entry?.formattedDocumentation ?? ""
    }
}

final class DocPopover {
    static let width: CGFloat = 400
    static let maxHeight: CGFloat = 340

    private let panel: NSPanel
    private let detailView = DocDetailView()
    private(set) var currentDoc: LoomDocEntry?
    private(set) var anchorRange = NSRange(location: 0, length: 0)

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: DocPopover.width, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 9
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.loomSeparator.cgColor
        detailView.footerHint = "⌘-click or ⌥-click to jump to declaration / docs"
        detailView.autoresizingMask = [.width, .height]
        effect.addSubview(detailView)
        panel.contentView = effect
    }

    func show(_ doc: LoomDocEntry, range: NSRange, anchor: NSRect, parent: NSWindow, preview: DocPreviewAttachment? = nil) {
        currentDoc = doc
        anchorRange = range
        detailView.display(doc, preview: preview)
        let height = min(DocPopover.maxHeight, detailView.fittingHeight(forWidth: DocPopover.width))
        var origin = NSPoint(x: anchor.minX, y: anchor.maxY + 6)
        let boundsFrame = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -12, dy: -12)
        if origin.y + height > boundsFrame.maxY {
            origin.y = anchor.minY - height - 6
        }
        origin.y = max(boundsFrame.minY, min(origin.y, boundsFrame.maxY - height))
        origin.x = min(max(boundsFrame.minX, origin.x), boundsFrame.maxX - DocPopover.width)
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: DocPopover.width, height: height)), display: true)
        detailView.frame = panel.contentView!.bounds
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && parent.canBecomeKey && !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFront(nil)
        }
    }

    func hide() {
        currentDoc = nil
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func contains(screenPoint: NSPoint) -> Bool {
        panel.isVisible && panel.frame.insetBy(dx: -8, dy: -8).contains(screenPoint)
    }
}

final class SignatureHelpPopover {
    static let maxWidth: CGFloat = 560

    private let panel: NSPanel
    private let signatureField = NSTextField(wrappingLabelWithString: "")
    private let summaryField = NSTextField(wrappingLabelWithString: "")
    private let stack = NSStackView()
    private(set) var currentHelp: LoomSignatureHelp?

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 48), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 7
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.loomSeparator.cgColor

        signatureField.maximumNumberOfLines = 2
        summaryField.font = NSFont.systemFont(ofSize: 10.5)
        summaryField.textColor = .secondaryLabelColor
        summaryField.maximumNumberOfLines = 2

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.addArrangedSubview(signatureField)
        stack.addArrangedSubview(summaryField)
        stack.autoresizingMask = [.width, .height]
        effect.addSubview(stack)
        panel.contentView = effect
    }

    static func attributedSignature(_ help: LoomSignatureHelp, fontSize: CGFloat = 11.5) -> NSAttributedString {
        let regular = NSFont.loomMonospaced(ofSize: fontSize, weight: .regular)
        let bold = NSFont.loomMonospaced(ofSize: fontSize, weight: .bold)
        let out = NSMutableAttributedString()
        guard !help.parameters.isEmpty else {
            out.append(NSAttributedString(string: help.signature, attributes: [.font: regular, .foregroundColor: NSColor.labelColor]))
            return out
        }
        out.append(NSAttributedString(string: help.name + "(", attributes: [.font: regular, .foregroundColor: NSColor.secondaryLabelColor]))
        for (idx, param) in help.parameters.enumerated() {
            if idx > 0 {
                out.append(NSAttributedString(string: ", ", attributes: [.font: regular, .foregroundColor: NSColor.tertiaryLabelColor]))
            }
            let active = idx == help.activeParameter
            var attrs: [NSAttributedString.Key: Any] = [
                .font: active ? bold : regular,
                .foregroundColor: active ? NSColor.loomAccent : NSColor.labelColor,
            ]
            if active {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            out.append(NSAttributedString(string: param.displayLabel, attributes: attrs))
        }
        out.append(NSAttributedString(string: ")", attributes: [.font: regular, .foregroundColor: NSColor.secondaryLabelColor]))
        if let ret = help.doc?.returnType, !ret.isEmpty {
            out.append(NSAttributedString(string: " -> \(ret)", attributes: [.font: regular, .foregroundColor: NSColor.tertiaryLabelColor]))
        }
        return out
    }

    func show(_ help: LoomSignatureHelp, anchor: NSRect, parent: NSWindow) {
        currentHelp = help
        signatureField.attributedStringValue = SignatureHelpPopover.attributedSignature(help, fontSize: 11.5)
        let activeParamDoc: String? = (help.activeParameter >= 0 && help.activeParameter < help.parameters.count) ? help.parameters[help.activeParameter].summary : nil
        let sub = activeParamDoc ?? help.summary
        summaryField.stringValue = sub
        summaryField.isHidden = sub.isEmpty

        let sigWidth = min(SignatureHelpPopover.maxWidth - 20, max(220, signatureField.attributedStringValue.size().width + 16))
        let width = min(SignatureHelpPopover.maxWidth, max(sigWidth + 20, 280))
        signatureField.preferredMaxLayoutWidth = width - 20
        summaryField.preferredMaxLayoutWidth = width - 20
        stack.frame = NSRect(x: 0, y: 0, width: width, height: 120)
        stack.layoutSubtreeIfNeeded()
        let height = max(30, min(92, stack.fittingSize.height))

        var origin = NSPoint(x: anchor.minX, y: anchor.maxY + 4)
        let boundsFrame = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -12, dy: -12)
        if origin.y + height > boundsFrame.maxY {
            origin.y = anchor.minY - height - 4
        }
        origin.y = max(boundsFrame.minY, min(origin.y, boundsFrame.maxY - height))
        origin.x = min(max(boundsFrame.minX, origin.x), boundsFrame.maxX - width)
        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        stack.frame = panel.contentView!.bounds
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        currentHelp = nil
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}
