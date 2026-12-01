import AppKit

public enum LoomEditorBrowserWindow {
    private static var windows: [NSWindow] = []

    @discardableResult
    public static func present(title: String, items: [LoomEditorBrowserItem], selected: Int = 0, autosaveName: String = "LoomEditorBrowser", warmCapacity: Int = 4, cacheIdentity: (() -> AnyHashable?)? = nil) -> NSWindow {
        let browser = LoomEditorBrowserView(items: items, selected: selected, warmCapacity: warmCapacity, cacheIdentity: cacheIdentity)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 1020, height: 560)
        window.contentView = browser
        window.setFrameAutosaveName(autosaveName)
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        if let editor = browser.editor { window.title = "Loom · \(editor.title)" }
        let observer = WindowCloseObserver(window: window) {
            browser.releaseAllEditors()
            windows.removeAll { !$0.isVisible }
        }
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return window
    }
}
