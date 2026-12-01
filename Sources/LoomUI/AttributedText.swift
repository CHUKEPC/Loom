import AppKit
import LoomCore

public final class LoomAttributedText: NSView {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "content", initial: .list([])), StateSlot(name: "smooth", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.smoothFonts, .expr(1)),
            Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let registry: LoomHostText
    private let loom: LoomView
    private let alignment: TextSystem.AttributedTextAlignment
    private let usesNativeFontSmoothing: Bool
    private var source: (text: NSAttributedString, width: CGFloat, lineLimit: Int, alignment: TextSystem.AttributedTextAlignment)?

    public override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, alignment: .natural, usesNativeFontSmoothing: false)
    }

    public init(frame frameRect: NSRect, alignment: TextSystem.AttributedTextAlignment, usesNativeFontSmoothing: Bool) {
        self.alignment = alignment
        self.usesNativeFontSmoothing = usesNativeFontSmoothing
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        self.registry = registry
        loom = LoomView(document: Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        loom.acceptsFocus = false
        loom.backgroundToken = "clear"
        addSubview(loom)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setContentFilter(_ filter: LoomHostTextContentFilter?) {
        guard loom.theme.hostTextContentFilter?.id != filter?.id else { return }
        loom.theme.hostTextContentFilter = filter
    }

    public func update(_ text: NSAttributedString, width: CGFloat, lineLimit: Int) {
        update(text, width: width, lineLimit: lineLimit, alignment: alignment)
    }

    public func update(_ text: NSAttributedString, width: CGFloat, lineLimit: Int, alignment: TextSystem.AttributedTextAlignment) {
        if let source, source.text == text, source.width == width, source.lineLimit == lineLimit, source.alignment == alignment { return }
        source = (text, width, lineLimit, alignment)
        let layout = TextSystem.shapeAttributedText(text, maxWidth: max(width, CGFloat.leastNonzeroMagnitude), alignment: alignment, lineLimit: lineLimit, truncation: .end)
        let content: Value
        if let layout {
            let generation = registry.register("text", layout.withPaletteIdentity(loom.theme.identity))
            content = LoomHostText.spans(id: "text", generation: generation, text: text.string)
        } else {
            registry.unregister("text")
            content = .list([])
        }
        loom.performPresentationUpdate {
            setFrameSize(layout?.size ?? .zero)
            loom.frame = layout == nil ? .zero : bounds.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
            loom.runtime.set("content", content)
            loom.updateNow()
        }
    }

    public func resize(_ width: CGFloat) {
        guard let source else { return }
        update(source.text, width: width, lineLimit: source.lineLimit, alignment: source.alignment)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFontSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshFontSmoothing()
    }

    private func refreshFontSmoothing() {
        guard usesNativeFontSmoothing else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let smoothing = Value.bool(scale == 1)
        guard loom.runtime.value(of: "smooth") != smoothing else { return }
        loom.runtime.set("smooth", smoothing)
        if source != nil { loom.updateNow() }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    public override func isAccessibilityElement() -> Bool {
        false
    }
}
