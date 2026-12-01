import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

final class HairlineSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.separator(dark: dark).cgColor
    }
}

final class EmptyHintView: NSView {
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField

    init(icon: String, title: String, subtitle: String) {
        titleLabel = NSTextField(labelWithString: title)
        subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        if let sym = EditorDesign.symbolImage(icon, pointSize: 22, weight: .regular) {
            iconView.image = sym
            if #available(macOS 10.14, *) { iconView.contentTintColor = .tertiaryLabelColor }
        }
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        let stack = NSStackView(views: [iconView, titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.editorBackground(dark: dark).cgColor
    }
}

public enum LoomEditorWindow {
    private static var windows: [NSWindow] = []

    @discardableResult
    public static func present(_ config: LoomEditorConfiguration) -> NSWindow {
        let editor = LoomEditorView(config)
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.title = "Loom · \(config.title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 900, height: 520)
        window.contentView = editor
        window.setFrameAutosaveName("LoomEditor")
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        let observer = WindowCloseObserver(window: window) {
            editor.releasePreviewRuntime()
            windows.removeAll { !$0.isVisible }
        }
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return window
    }
}

final class WindowCloseObserver: NSObject {
    static var key = 0
    private var token: NSObjectProtocol?

    init(window: NSWindow, onClose: @escaping () -> Void) {
        super.init()
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            if let token = self?.token { NotificationCenter.default.removeObserver(token) }
            self?.token = nil
            onClose()
            window?.contentView = nil
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}

extension Value {
    var literal: String {
        switch self {
        case .null: return "nil"
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d): return String(d)
        case let .string(s): return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
        case let .list(l): return "[" + l.map { $0.literal }.joined(separator: ", ") + "]"
        case let .record(r): return r.isEmpty ? "[:]" : "[" + r.sorted(by: { $0.key < $1.key }).map { "\"\($0.key)\": \($0.value.literal)" }.joined(separator: ", ") + "]"
        case let .spans(s): return s.asValueList().literal
        }
    }
}
