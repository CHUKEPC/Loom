import AppKit
import LoomCompiler
@_spi(LoomTools) import LoomUI
@_spi(LoomTools) import LoomCore

public enum LoomEditorChange {
    case source
    case compiled
}

public struct LoomEditorDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool

    public init(line: Int, column: Int, message: String, isError: Bool) {
        self.line = line
        self.column = column
        self.message = message
        self.isError = isError
    }
}

public final class LoomEditorObservation {
    private var cancel: (() -> Void)?

    init(_ cancel: @escaping () -> Void) {
        self.cancel = cancel
    }

    public func invalidate() {
        cancel?()
        cancel = nil
    }

    deinit { invalidate() }
}

final class EditorAssistantOverlay {
    let caret = NSView()
    let tag = NSTextField(labelWithString: "")
    var inserted: NSRange?
    var removed: NSRange?
    var pluginPanel: NSView?

    init() {
        caret.wantsLayer = true
        caret.layer?.backgroundColor = NSColor.systemPurple.cgColor
        caret.layer?.cornerRadius = 1
        caret.isHidden = true
        tag.font = .systemFont(ofSize: 9, weight: .semibold)
        tag.textColor = .white
        tag.drawsBackground = true
        tag.backgroundColor = .systemPurple
        tag.isBezeled = false
        tag.isHidden = true
        tag.setAccessibilityIdentifier("assistant.caret")
    }
}

extension LoomEditorView {
    public func observe(_ handler: @escaping (LoomEditorView, LoomEditorChange) -> Void) -> LoomEditorObservation {
        let key = UUID()
        editorObservers[key] = handler
        return LoomEditorObservation { [weak self] in self?.editorObservers[key] = nil }
    }

    func notifyEditorObservers(_ change: LoomEditorChange) {
        for handler in Array(editorObservers.values) { handler(self, change) }
    }

    public var compileDiagnostics: [LoomEditorDiagnostic] {
        let failed = compilation.map { $0.source != source } ?? true
        let isError = lastCompileFailed
        return diagnostics.map { LoomEditorDiagnostic(line: $0.line, column: $0.column, message: $0.message, isError: isError && failed) }
    }

    public var compiledCurrentSource: Bool {
        compilation?.source == source
    }

    public var statusText: String {
        statusLineText
    }

    public func compileNow() {
        compile(immediately: true)
    }

    public var isCodeEditable: Bool {
        get { codeView.isEditable }
        set { codeView.isEditable = newValue }
    }

    public func replaceSource(in range: NSRange, with text: String, reveal: Bool = true) {
        let length = (codeView.string as NSString).length
        let clamped = NSRange(location: min(max(0, range.location), length), length: max(0, min(range.length, length - min(max(0, range.location), length))))
        let editable = codeView.isEditable
        codeView.isEditable = true
        codeView.hidePopovers()
        codeView.insertText(text, replacementRange: clamped)
        codeView.isEditable = editable
        if reveal {
            let end = clamped.location + (text as NSString).length
            codeView.setSelectedRange(NSRange(location: end, length: 0))
            codeView.scrollRangeToVisible(NSRange(location: end, length: 0))
        }
    }

    public func setSource(_ text: String) {
        guard text != source else { return }
        replaceSource(in: NSRange(location: 0, length: (source as NSString).length), with: text, reveal: false)
    }

    public func markAssistantEdit(inserted: NSRange?, removed: NSRange? = nil, caret: Int?) {
        clearAssistantMarks(keepCaret: true)
        guard let lm = codeView.layoutManager else { return }
        let length = (codeView.string as NSString).length
        if let inserted, inserted.length > 0, NSMaxRange(inserted) <= length {
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.systemGreen.withAlphaComponent(0.18), forCharacterRange: inserted)
            assistantOverlay.inserted = inserted
        }
        if let removed, removed.length > 0, NSMaxRange(removed) <= length {
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.22), forCharacterRange: removed)
            lm.addTemporaryAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: removed)
            assistantOverlay.removed = removed
        }
        let overlay = assistantOverlay
        guard let caret else {
            overlay.caret.isHidden = true
            overlay.tag.isHidden = true
            return
        }
        if overlay.caret.superview !== codeView {
            codeView.addSubview(overlay.caret)
            codeView.addSubview(overlay.tag)
        }
        let rect = caretRect(caret)
        overlay.caret.frame = NSRect(x: rect.minX, y: rect.minY, width: 2, height: max(12, rect.height))
        overlay.tag.stringValue = " AI "
        overlay.tag.sizeToFit()
        overlay.tag.frame.origin = NSPoint(x: rect.minX, y: max(0, rect.minY - overlay.tag.frame.height))
        overlay.caret.isHidden = false
        overlay.tag.isHidden = false
        codeView.scrollRangeToVisible(NSRange(location: min(caret, length), length: 0))
    }

    public func clearAssistantMarks() {
        clearAssistantMarks(keepCaret: false)
    }

    public var assistantMarks: (inserted: NSRange?, removed: NSRange?, caretVisible: Bool) {
        (assistantOverlay.inserted, assistantOverlay.removed, !assistantOverlay.caret.isHidden)
    }

    private func clearAssistantMarks(keepCaret: Bool) {
        let overlay = assistantOverlay
        if let lm = codeView.layoutManager {
            let all = NSRange(location: 0, length: (codeView.string as NSString).length)
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
            lm.removeTemporaryAttribute(.strikethroughStyle, forCharacterRange: all)
        }
        overlay.inserted = nil
        overlay.removed = nil
        if !keepCaret {
            overlay.caret.isHidden = true
            overlay.tag.isHidden = true
        }
    }

    private func caretRect(_ location: Int) -> NSRect {
        guard let lm = codeView.layoutManager, let container = codeView.textContainer else { return .zero }
        let text = codeView.string as NSString
        let length = text.length
        let index = min(max(0, location), length)
        lm.ensureLayout(for: container)
        var rect: NSRect
        if index < length {
            let glyph = lm.glyphIndexForCharacter(at: index)
            rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        } else if length == 0 || text.character(at: length - 1) == 10 {
            rect = lm.extraLineFragmentRect
            if rect.isEmpty, length > 0 {
                let glyph = lm.glyphIndexForCharacter(at: length - 1)
                let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                rect = NSRect(x: 0, y: line.maxY, width: 2, height: line.height)
            }
        } else {
            let glyph = lm.glyphIndexForCharacter(at: length - 1)
            let last = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect = NSRect(x: last.maxX, y: last.minY, width: 2, height: last.height)
        }
        rect.origin.x += codeView.textContainerOrigin.x
        rect.origin.y += codeView.textContainerOrigin.y
        return rect
    }

    public var pluginPanel: NSView? { assistantOverlay.pluginPanel }

    public func setPluginPanel(_ view: NSView?) {
        if let old = assistantOverlay.pluginPanel {
            old.removeFromSuperview()
        }
        assistantOverlay.pluginPanel = view
        if let view {
            view.translatesAutoresizingMaskIntoConstraints = false
            pluginBottomContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: pluginBottomContainer.topAnchor),
                view.leadingAnchor.constraint(equalTo: pluginBottomContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: pluginBottomContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: pluginBottomContainer.bottomAnchor),
            ])
        } else if selectedBottomTab == "plugin" {
            selectBottomTab("state", revealPanel: false)
        }
        syncChromeBars()
    }

    public func togglePluginPanel() {
        guard assistantOverlay.pluginPanel != nil else { return }
        if isBottomPanelVisible && selectedBottomTab == "plugin" {
            setBottomPanelVisible(false, animated: true)
        } else {
            setBottomPanelVisible(true, animated: false)
            selectBottomTab("plugin", revealPanel: true)
        }
    }

    public func openPluginPanel() {
        guard assistantOverlay.pluginPanel != nil else { return }
        setBottomPanelVisible(true, animated: false)
        selectBottomTab("plugin", revealPanel: true)
    }

    public func reconfigure(_ next: LoomEditorConfiguration, source text: String) {
        if config.validatesBeforePreview || next.validatesBeforePreview { clearPreview() }
        var merged = next
        var libraries: [String: LoomLibrary] = [:]
        for library in next.completion.libraries { libraries[library.name] = library }
        for library in next.context.libraries.libraries.values { libraries[library.name] = library }
        merged.completion.libraries = libraries.values.sorted { $0.name < $1.name }
        merged.completion.trust = next.trust
        if merged.completion.prelude == nil { merged.completion.prelude = next.prelude }
        if merged.completion.colorTokens.isEmpty { merged.completion.colorTokens = next.context.theme.colors.keys.sorted() }
        if merged.completion.fontStyles.isEmpty { merged.completion.fontStyles = next.context.theme.fontSizes.keys.sorted() }
        merged.completion.moduleResolver = next.moduleResolver
        merged.completion.sourceID = next.sourceID
        merged.demoTools = config.demoTools
        merged.themes = config.themes
        merged.widths = config.widths
        merged.attach = config.attach
        merged.layoutStore = config.layoutStore
        config = merged
        var nextContext = next.context
        if config.themes.indices.contains(selectedThemeIndex) { nextContext.theme = config.themes[selectedThemeIndex].theme }
        context = nextContext
        codeView.hidePopovers()
        clearAssistantMarks()
        if text != source {
            codeView.string = text
            codeView.rebuildLineIndex()
            codeUndoManager.removeAllActions()
            codeView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        lastError = nil
        highlight()
        if config.compilesSource { compilation = nil }
        syncChromeBars()
        compile(immediately: true)
    }

    func applyPlainStatus(_ text: String) {
        pendingCompile = nil
        let problem = config.plainStatus?(text)
        lastCompileFailed = problem != nil
        statusLineText = problem.map { "✗ \($0)" } ?? "✓ \((text as NSString).length) characters"
        diagnostics = problem.map { [LoomCompilation.Failure(message: $0)] } ?? []
        _ = syncDiagnosticMarks(in: text, isError: problem != nil)
        syncChromeBars()
        onCompilation?(self)
        notifyEditorObservers(.compiled)
    }
}
