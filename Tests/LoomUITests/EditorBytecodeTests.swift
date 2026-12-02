import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class EditorBytecodeTests: XCTestCase {
    func testBytecodeRefreshesAfterCompilationAndResetsSelectionOnReopen() throws {
        LoomCompilation.useInProcessCompiler()
        let suite = "EditorBytecodeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Bytecode", source: #"Text("First")"#,
                                             context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        let editor = LoomEditorView(config)
        editor.selectBottomTab("bytecode")
        let tabs = try XCTUnwrap(firstView(of: NSTabView.self, in: editor))
        let pane = try XCTUnwrap(tabs.selectedTabViewItem?.view)
        let textView = try XCTUnwrap(firstView(of: NSTextView.self, in: pane))
        let before = textView.string
        XCTAssertTrue(before.hasPrefix("LOOM v"))
        textView.setSelectedRange(NSRange(location: 0, length: 4))
        editor.selectBottomTab("state")
        editor.selectBottomTab("bytecode")
        XCTAssertEqual(textView.string, before)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: before.utf16.count, length: 0))

        editor.codeView.string = #"VStack { Text("First"); Text("Second") }"#
        editor.compile(immediately: true)
        XCTAssertNil(editor.errorText)
        XCTAssertNotEqual(textView.string, before)
        XCTAssertTrue(textView.string.hasPrefix("LOOM v"))
        editor.releasePreviewRuntime()
        editor.selectBottomTab("bytecode")
        XCTAssertEqual(textView.string, "Compile a Loom document to inspect its bytecode.")
    }

    private func firstView<T: NSView>(of type: T.Type, in root: NSView) -> T? {
        if let match = root as? T { return match }
        return root.subviews.lazy.compactMap { self.firstView(of: type, in: $0) }.first
    }
}
