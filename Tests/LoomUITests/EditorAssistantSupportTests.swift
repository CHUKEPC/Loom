import AppKit
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools

final class EditorAssistantSupportTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    VStack(spacing: 4) {
        Text("Title").id("title")
    }
    """

    func makeEditor(_ configure: (inout LoomEditorConfiguration) -> Void = { _ in }) -> (LoomEditorView, NSWindow) {
        var config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }), themes: [("Day", .light), ("Night", .dark)])
        configure(&config)
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1300, height: 720))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (editor, window)
    }

    func testProgrammaticEditsAreUndoableObservedAndRecompiled() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        var changes: [LoomEditorChange] = []
        let observation = editor.observe { _, change in changes.append(change) }
        let at = (editor.source as NSString).range(of: ".id(\"title\")")
        editor.replaceSource(in: NSRange(location: at.location, length: 0), with: ".color(.accent)")
        XCTAssertTrue(editor.source.contains("Text(\"Title\").color(.accent).id(\"title\")"))
        XCTAssertEqual(changes.first, .source)
        editor.compileNow()
        XCTAssertTrue(editor.compiledCurrentSource)
        XCTAssertTrue(changes.contains(.compiled))
        editor.undoManager(for: NSTextView())?.undo()
        XCTAssertEqual(editor.source, source)
        observation.invalidate()
        let count = changes.count
        editor.setSource(source + "\nText(\"more\")")
        XCTAssertEqual(changes.count, count, "an invalidated observation stops reporting")
    }

    func testDiagnosticsAreStructured() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.setSource("VStack {\n    Txt(\"x\")\n}")
        editor.compileNow()
        let errors = editor.compileDiagnostics.filter(\.isError)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.line, 2)
        XCTAssertFalse(editor.compiledCurrentSource)
    }

    func testAssistantMarksShowTheInsertedTextAndCaret() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.markAssistantEdit(inserted: NSRange(location: 0, length: 6), removed: nil, caret: 6)
        XCTAssertEqual(editor.assistantMarks.inserted, NSRange(location: 0, length: 6))
        XCTAssertTrue(editor.assistantMarks.caretVisible)
        editor.markAssistantEdit(inserted: nil, removed: NSRange(location: 0, length: 6), caret: 0)
        XCTAssertEqual(editor.assistantMarks.removed, NSRange(location: 0, length: 6))
        XCTAssertNil(editor.assistantMarks.inserted)
        editor.clearAssistantMarks()
        XCTAssertFalse(editor.assistantMarks.caretVisible)
        XCTAssertNil(editor.assistantMarks.removed)
    }

    func testPluginPanelAndReconfigureForPlainFiles() {
        var attached = 0
        let (editor, window) = makeEditor { $0.attach = { _ in attached += 1 } }
        defer { window.close() }
        XCTAssertEqual(attached, 1)
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 220))
        editor.setPluginPanel(panel)
        XCTAssertTrue(editor.pluginPanel === panel)
        editor.openPluginPanel()
        XCTAssertEqual(editor.selectedBottomTab, "plugin")
        XCTAssertTrue(panel.superview === editor.pluginBottomContainer)
        editor.compileNow()
        let preview = editor.preview
        var plain = LoomEditorConfiguration(title: "plugin.json", source: "{}", context: LoomUIContext(theme: .light, localize: { $0 }))
        plain.compilesSource = false
        plain.highlightsSyntax = false
        plain.plainStatus = { $0.hasPrefix("{") ? nil : "not JSON" }
        editor.reconfigure(plain, source: "{\"a\": 1}")
        XCTAssertEqual(editor.source, "{\"a\": 1}")
        XCTAssertTrue(editor.statusText.hasPrefix("✓"), editor.statusText)
        XCTAssertTrue(editor.preview === preview, "the last preview stays while a plain file is open")
        editor.replaceSource(in: NSRange(location: 0, length: 1), with: "x")
        XCTAssertTrue(editor.statusText.contains("not JSON"), editor.statusText)
        XCTAssertEqual(attached, 1, "reconfiguring keeps the attached plugin panel")
        XCTAssertTrue(editor.pluginPanel === panel)
        editor.setPluginPanel(nil)
        XCTAssertNil(panel.superview)
    }

    func testStrictValidationPreventsRenderingAndPlainModeClearsPreview() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        XCTAssertNotNil(editor.preview)
        var config = LoomEditorConfiguration(title: "Draft", source: "", context: LoomUIContext(theme: .light, localize: { $0 }))
        config.validatesBeforePreview = true
        config.validate = { _ in "Preview denied" }
        editor.reconfigure(config, source: #"Text("Rejected")"#)
        XCTAssertNil(editor.preview)
        XCTAssertEqual(editor.compileDiagnostics.first?.message, "Preview denied")

        config.validate = nil
        editor.reconfigure(config, source: #"Text("Allowed")"#)
        XCTAssertNotNil(editor.preview)
        config.compilesSource = false
        editor.reconfigure(config, source: "{}")
        XCTAssertNil(editor.preview)
    }

    func testReadOnlyWhileTheAssistantWrites() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.isCodeEditable = false
        editor.replaceSource(in: NSRange(location: 0, length: 0), with: "// ")
        XCTAssertTrue(editor.source.hasPrefix("// "), "programmatic edits still apply")
        XCTAssertFalse(editor.isCodeEditable)
    }

    func testBrowserSidebarRowsAndSelectionWorkAcrossSections() {
        let items = [
            LoomEditorBrowserItem(title: "Alpha", subtitle: "alpha.loom", section: "First") { [source] in
                LoomEditorConfiguration(title: "Alpha", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
            },
            LoomEditorBrowserItem(title: "Beta", subtitle: "beta.loom", section: "Second") { [source] in
                LoomEditorConfiguration(title: "Beta", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
            },
        ]
        let browser = LoomEditorBrowserView(items: items, selected: 0, warmCapacity: 2)
        defer { browser.releaseAllEditors() }
        XCTAssertEqual(browser.editor?.title, "Alpha")
        XCTAssertEqual(browser.openTabs, [0])

        let headerCell = SidebarSectionHeaderCell(identifier: NSUserInterfaceItemIdentifier("section"))
        headerCell.configure(title: "First", count: 1, collapsed: false, isFirst: true, dark: false)
        headerCell.applyAppearance(dark: true)

        let itemCell = SidebarItemCellView(identifier: NSUserInterfaceItemIdentifier("item"))
        itemCell.configure(title: "Alpha", subtitle: "alpha.loom", icon: "doc", selected: true, hovered: false, dark: false)
        XCTAssertTrue(itemCell.isShowingSecondaryText)
        itemCell.setState(selected: false, hovered: false, dark: true)
        XCTAssertFalse(itemCell.isShowingSecondaryText)
    }
}
