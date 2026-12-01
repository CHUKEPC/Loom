import AppKit
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomEditorView {
    public var selectedCode: String { (codeView.string as NSString).substring(with: codeView.selectedRange()) }
    public var completionLabels: [String] { codeView.popup.isVisible ? codeView.popup.items.map { $0.label } : [] }
    public var completionItems: [LoomCompletionItem] { codeView.popup.isVisible ? codeView.popup.items : [] }
    public var completionSelectedDoc: LoomDocEntry? { codeView.popup.isVisible ? codeView.popup.selectedDoc : nil }
    public var signatureHelp: LoomSignatureHelp? { codeView.signaturePopover.isVisible ? codeView.signaturePopover.currentHelp : LoomCompletion.signatureHelp(codeView.string, cursor: codeView.selectedRange().location, data: config.completion) }
    public var isSignaturePopoverVisible: Bool { codeView.signaturePopover.isVisible }
    public var hoveredDoc: LoomDocEntry? { codeView.docPopover.isVisible ? codeView.docPopover.currentDoc : nil }
    public var isLibraryBrowserVisible: Bool { libraryBrowserVisible }
    public var libraryBrowserItems: [String] { libraryBrowser.visibleEntryNames }
    public var libraryBrowserSelectedDoc: LoomDocEntry? { libraryBrowser.selectedEntry }
    public var errorText: String? { lastCompileFailed ? statusLineText : nil }
    public var outlinedNodes: Set<Int32> { caretNodes }
    public var treeRows: [String] { tree.rows }
    public var treeSelection: Element? { tree.selected }
    public var isInspecting: Bool { inspecting }

    public func triggerCompletion() {
        window?.makeFirstResponder(codeView)
        codeView.refreshCompletion(force: true)
    }

    public func moveCompletion(_ delta: Int) {
        codeView.popup.move(delta)
    }

    public func showSignatureHelp() {
        window?.makeFirstResponder(codeView)
        codeView.popup.hide()
        codeView.refreshSignatureHelp(forceShow: true)
    }

    @discardableResult
    public func hoverCode(at offset: Int) -> LoomDocEntry? {
        codeView.popup.hide()
        return codeView.showHoverDoc(at: offset)
    }

    @discardableResult
    public func hoverCode(symbol: String) -> LoomDocEntry? {
        let range = (codeView.string as NSString).range(of: symbol)
        guard range.location != NSNotFound else { return nil }
        return hoverCode(at: range.location + max(0, range.length - 1))
    }

    public func hideCodeHover() {
        codeView.hideHoverDoc()
    }

    @discardableResult
    public func jumpToDefinition(at offset: Int) -> Bool {
        codeView.jumpAt(offset: offset)
    }

    @discardableResult
    public func jumpToDefinition(symbol: String) -> Bool {
        let range = (codeView.string as NSString).range(of: symbol)
        guard range.location != NSNotFound else { return false }
        return jumpToDefinition(at: range.location + max(0, range.length - 1))
    }

    public func searchLibraryBrowser(_ query: String) {
        setLibraryBrowserVisible(true)
        libraryBrowser.setQuery(query)
    }

    public func filterLibraryBrowser(_ filter: LoomBrowserFilter) {
        setLibraryBrowserVisible(true)
        libraryBrowser.setFilter(filter)
    }

    @discardableResult
    public func selectLibraryBrowserItem(_ name: String) -> Bool {
        setLibraryBrowserVisible(true)
        return libraryBrowser.selectEntry(named: name)
    }

    @discardableResult
    public func insertSelectedLibraryBrowserItem() -> Bool {
        guard libraryBrowser.insertSelected() else { return false }
        pendingCompile?.perform()
        return true
    }

    public func showTree() {
        if config.demoTools != nil { showTool(.tree) } else { selectBottomTab("tree") }
        tree.reload()
    }

    public func selectInTree(_ e: Element) {
        tree.reveal(e)
        treeSelected(e)
    }

    public func type(_ text: String) {
        window?.makeFirstResponder(codeView)
        for ch in text {
            if ch == "\n" {
                codeView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            } else {
                codeView.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        if pendingCompile != nil { compile(immediately: true) }
    }

    public func saveForTesting() { save() }

    public func acceptCompletion() {
        codeView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        if pendingCompile != nil { compile(immediately: true) }
    }

    public func select(_ range: NSRange) {
        window?.makeFirstResponder(codeView)
        codeView.setSelectedRange(range)
    }

    public func setInspecting(_ on: Bool) {
        inspecting = on
        overlay.inspecting = on
        if !on { hover(nil) }
        refreshOutlines()
        syncChromeBars()
    }

    public func pick(previewPoint: CGPoint) {
        guard let e = element(atPreviewPoint: previewPoint) else { return }
        pickElement(e)
    }

    public func hover(previewPoint: CGPoint) {
        guard let e = element(atPreviewPoint: previewPoint) else {
            hoverNode = nil
            canvas.showInspectorHUD(nil, targetRectInPreview: nil)
            refreshOutlines()
            return
        }
        hoverNode = e
        refreshOutlines()
        if let preview {
            let frame = preview.renderedFrame(e)
            canvas.showInspectorHUD(String(format: "%@ · %.0f × %.0f", tree.label(e), frame.width, frame.height), targetRectInPreview: frame)
        }
    }

    public func selectTheme(_ index: Int) {
        guard config.themes.indices.contains(index) else { return }
        selectedThemeIndex = index
        context.theme = config.themes[index].theme
        if editedScenario != nil {
            editedScenario?.theme = index == 0 ? "light" : "dark"
            rebuildScenario()
        } else {
            journal.diagnostics.withRecording { preview?.update(context: context) }
        }
        canvas.layer?.backgroundColor = nil
        codeView.needsDisplay = true
        syncChromeBars()
    }

    public func selectWidth(_ index: Int) {
        if index <= 0 {
            selectPreviewPreset(.fit)
        } else if index - 1 < config.widths.count {
            let w = config.widths[index - 1]
            canvas.previewWidth = w
            syncChromeBars()
        }
    }
}
