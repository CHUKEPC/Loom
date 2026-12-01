import AppKit

final class DemoToolPane: NSView {
    private let headerBar = NSView()
    private let help = NSTextField(wrappingLabelWithString: "")
    private let controls = NSStackView()
    private let separator = NSView()
    private let output = NSTextView()
    private let scroll = NSScrollView()
    private var handlers: [ObjectIdentifier: () -> Void] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        headerBar.wantsLayer = true
        separator.wantsLayer = true

        help.font = .systemFont(ofSize: 11.5)
        help.textColor = .secondaryLabelColor
        controls.spacing = 6
        controls.alignment = .centerY
        output.isEditable = false
        output.isSelectable = true
        output.isVerticallyResizable = true
        output.autoresizingMask = [.width]
        output.textContainer?.widthTracksTextView = true
        output.textContainerInset = NSSize(width: 10, height: 8)
        scroll.documentView = output
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true

        let headerStack = NSStackView(views: [help, controls])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 6
        headerStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerStack)

        for v in [headerBar, separator, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: headerBar.topAnchor),
            headerStack.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = isDark
        headerBar.layer?.backgroundColor = EditorDesign.chromeBackground(dark: dark).cgColor
        separator.layer?.backgroundColor = EditorDesign.separator(dark: dark).cgColor
        let bg = EditorDesign.editorBackground(dark: dark)
        output.backgroundColor = bg
        scroll.backgroundColor = bg
    }

    func prepare(_ tool: LoomDemoTool) {
        for view in controls.arrangedSubviews { view.removeFromSuperview() }
        handlers.removeAll()
        help.stringValue = tool.help
        text = ""
    }

    var text: String {
        get { output.string }
        set {
            guard output.string != newValue else { return }
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2.5
            output.textStorage?.setAttributedString(NSAttributedString(string: newValue, attributes: [
                .font: NSFont.loomMonospaced(ofSize: 11.5, weight: .regular),
                .foregroundColor: EditorDesign.text(dark: isDark),
                .paragraphStyle: para,
            ]))
        }
    }

    func addButton(_ title: String, checked: Bool? = nil, action: @escaping () -> Void) {
        let button = checked.map { _ in NSButton(checkboxWithTitle: title, target: self, action: #selector(act(_:))) }
            ?? NSButton(title: title, target: self, action: #selector(act(_:)))
        if let checked { button.state = checked ? .on : .off }
        else { button.bezelStyle = .rounded }
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11, weight: .medium)
        controls.addArrangedSubview(button)
        handlers[ObjectIdentifier(button)] = action
    }

    @discardableResult
    func addMenu(_ titles: [String], selected: Int = 0, description: String, action: ((Int) -> Void)? = nil) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 11)
        popup.addItems(withTitles: titles)
        popup.selectItem(at: selected)
        popup.setAccessibilityLabel(description)
        popup.toolTip = description
        popup.target = self
        popup.action = #selector(act(_:))
        controls.addArrangedSubview(popup)
        if let action { handlers[ObjectIdentifier(popup)] = { [weak popup] in if let popup { action(popup.indexOfSelectedItem) } } }
        return popup
    }

    func addField(_ hint: String, value: String = "") -> NSTextField {
        let input = NSTextField(string: value)
        input.placeholderString = hint
        input.toolTip = hint
        input.setAccessibilityLabel(hint)
        input.font = .loomMonospaced(ofSize: 11, weight: .regular)
        input.controlSize = .small
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.addArrangedSubview(input)
        return input
    }

    @objc private func act(_ sender: NSControl) { handlers[ObjectIdentifier(sender)]?() }
}
