import AppKit
import LoomCompiler
import LoomCore

public struct LoomCodeDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool

    public init(line: Int, column: Int, message: String, isError: Bool = true) {
        self.line = line
        self.column = column
        self.message = message
        self.isError = isError
    }
}

public final class LoomCodeEditorView: NSView, NSTextViewDelegate {
    public enum Language {
        case loom
        case plain
    }

    public var onChange: ((String) -> Void)?
    public var onSave: (() -> Void)?
    public var completion = LoomCompletionData()
    public private(set) var language: Language = .loom

    private let scroll = NSScrollView()
    private let codeView: LoomCodeTextView
    private let ruler: LineNumberRuler
    private var diagnostics: [LoomCodeDiagnostic] = []
    private var settingText = false

    public override init(frame frameRect: NSRect) {
        if #available(macOS 12.0, *) {
            codeView = LoomCodeTextView(usingTextLayoutManager: false)
        } else {
            codeView = LoomCodeTextView(frame: .zero)
        }
        ruler = LineNumberRuler(textView: codeView, scrollView: scroll)
        super.init(frame: frameRect)
        configureCode()
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = codeView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        ruler.ruleThickness = 40
        ruler.onClickDiagnosticLine = { [weak self] line in self?.reveal(line: line, column: 1) }
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    public var text: String { codeView.string }

    public var isEditable: Bool {
        get { codeView.isEditable }
        set { codeView.isEditable = newValue }
    }

    public func setText(_ text: String, language: Language) {
        guard text != codeView.string || language != self.language else { return }
        self.language = language
        settingText = true
        codeView.hidePopovers()
        codeView.string = text
        codeView.setSelectedRange(NSRange(location: 0, length: 0))
        codeView.undoManager?.removeAllActions()
        settingText = false
        diagnostics = []
        highlight()
        syncDiagnostics()
    }

    public func setDiagnostics(_ diagnostics: [LoomCodeDiagnostic]) {
        guard diagnostics != self.diagnostics else { return }
        self.diagnostics = diagnostics
        syncDiagnostics()
    }

    public func reveal(line: Int, column: Int) {
        let range = LoomSyntax.range(codeView.string, line: line, column: column)
        codeView.setSelectedRange(NSRange(location: range.location, length: 0))
        codeView.scrollRangeToVisible(range)
        window?.makeFirstResponder(codeView)
    }

    public func focus() {
        window?.makeFirstResponder(codeView)
    }

    public func textDidChange(_ notification: Notification) {
        guard !settingText else { return }
        highlight()
        diagnostics = []
        syncDiagnostics()
        codeView.updateBracketMatch()
        onChange?(codeView.string)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        codeView.updateBracketMatch()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        codeView.applyEditorAppearance()
        highlight()
        ruler.needsDisplay = true
    }

    private func configureCode() {
        let font = LoomCodeTextView.codeFont()
        let para = LoomCodeTextView.codeParagraphStyle()
        codeView.configure()
        codeView.font = font
        codeView.defaultParagraphStyle = para
        codeView.typingAttributes = [.font: font, .foregroundColor: EditorDesign.text(dark: codeView.isDarkAppearance), .paragraphStyle: para]
        codeView.isAutomaticQuoteSubstitutionEnabled = false
        codeView.isAutomaticDashSubstitutionEnabled = false
        codeView.isAutomaticTextReplacementEnabled = false
        codeView.isAutomaticSpellingCorrectionEnabled = false
        codeView.isContinuousSpellCheckingEnabled = false
        codeView.isGrammarCheckingEnabled = false
        codeView.isRichText = false
        codeView.allowsUndo = true
        codeView.usesFindBar = true
        codeView.isIncrementalSearchingEnabled = true
        codeView.textContainerInset = NSSize(width: 6, height: 8)
        codeView.isVerticallyResizable = true
        codeView.isHorizontallyResizable = false
        codeView.autoresizingMask = [.width]
        codeView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        codeView.textContainer?.widthTracksTextView = true
        codeView.delegate = self
        codeView.setAccessibilityIdentifier("loomdev.code")
        codeView.completionProvider = { [weak self] text, cursor in
            guard let self, self.language == .loom else { return (NSRange(location: cursor, length: 0), []) }
            let result = LoomCompletion.complete(text, cursor: cursor, data: self.completion)
            return (result.range, result.items)
        }
        codeView.signatureProvider = { [weak self] text, cursor in
            guard let self, self.language == .loom else { return nil }
            return LoomCompletion.signatureHelp(text, cursor: cursor, data: self.completion)
        }
        codeView.docProvider = { [weak self] text, offset in
            guard let self, self.language == .loom else { return nil }
            return LoomCompletion.documentation(text, at: offset, data: self.completion)
        }
        codeView.onSave = { [weak self] in self?.onSave?() }
    }

    private func highlight() {
        codeView.rebuildLineIndex()
        guard let storage = codeView.textStorage, storage.length > 0 else { return }
        let palette = EditorPalette.current(dark: codeView.isDarkAppearance)
        let range = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.addAttributes([.foregroundColor: palette.text, .font: LoomCodeTextView.codeFont(), .paragraphStyle: LoomCodeTextView.codeParagraphStyle()], range: range)
        if language == .loom {
            for token in LoomSyntax.tokens(codeView.string) where token.kind != .identifier && NSMaxRange(token.range) <= range.length {
                storage.addAttribute(.foregroundColor, value: palette.color(token.kind), range: token.range)
            }
        }
        storage.endEditing()
        ruler.needsDisplay = true
    }

    private func syncDiagnostics() {
        let text = codeView.string
        var marks: [CodeDiagnosticMark] = []
        var lines: [Int: Bool] = [:]
        for diagnostic in diagnostics where diagnostic.line > 0 {
            let range = LoomSyntax.range(text, line: diagnostic.line, column: max(1, diagnostic.column))
            marks.append(CodeDiagnosticMark(line: diagnostic.line, column: diagnostic.column, range: range, message: diagnostic.message, isError: diagnostic.isError, hasQuickFix: false))
            lines[diagnostic.line] = (lines[diagnostic.line] ?? false) || diagnostic.isError
        }
        codeView.diagnosticMarks = marks
        ruler.errorLine = marks.first { $0.isError }?.line
        ruler.diagnosticLines = lines
    }
}
