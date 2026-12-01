import AppKit
import LoomCore

public enum LoomFile {
    public static func canOpen(fileName: String) -> Bool {
        (fileName as NSString).pathExtension.lowercased() == "loom"
    }

    public static func source(_ bytes: Data, fileName: String) throws -> String {
        guard canOpen(fileName: fileName) else {
            throw LoomCompilation.Failure(message: "only .loom source files are accepted")
        }
        guard bytes.count <= LoomRuntimeLimits.sourceBytes, let source = String(data: bytes, encoding: .utf8) else {
            throw LoomCompilation.Failure(message: "expected UTF-8 Loom source of at most 1 MiB")
        }
        return source
    }

    public static func load(_ bytes: Data, fileName: String, prelude: String? = nil) throws -> Document {
        try LoomCompilation.document(source(bytes, fileName: fileName), prelude: prelude, libraries: nil, trust: .untrusted)
    }
}

public final class LoomPreviewWindow {
    private static var open: [NSWindow] = []

    @discardableResult
    public static func present(_ bytes: Data, fileName: String, dark: Bool, onEmit: ((String, [Value]) -> Void)? = nil) -> NSWindow {
        present(bytes, fileName: fileName, context: LoomUIContext(theme: dark ? .dark : .light, localize: { $0 }), prelude: nil, onEmit: onEmit)
    }

    @discardableResult
    public static func present(_ bytes: Data, fileName: String, context: LoomUIContext, prelude: String?, onEmit: ((String, [Value]) -> Void)? = nil) -> NSWindow {
        let content: NSView
        let title: String
        do {
            let doc = try LoomFile.load(bytes, fileName: fileName, prelude: prelude)
            let view = LoomView(document: doc, theme: context.theme, frame: NSRect(x: 0, y: 0, width: 440, height: 720))
            view.onEmit = { name, args in onEmit?(name, args) }
            view.onUpdate = { [weak view] _ in
                guard let view = view, let limit = view.runtime.exceeded else { return }
                view.onUpdate = nil
                DispatchQueue.main.async { [weak view] in
                    guard let window = view?.window else { return }
                    let label = NSTextField(wrappingLabelWithString: "\(fileName)\n\n\(limit)")
                    label.frame = view?.frame ?? .zero
                    label.autoresizingMask = [.width, .height]
                    window.contentView = label
                }
            }
            content = view
            title = doc.title.isEmpty ? fileName : doc.title
        } catch {
            let label = NSTextField(wrappingLabelWithString: "\(fileName)\n\n\(error)")
            label.frame = NSRect(x: 0, y: 0, width: 440, height: 200)
            content = label
            title = fileName
        }
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        content.autoresizingMask = [.width, .height]
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        if let v = content as? LoomView { window.makeFirstResponder(v) }
        open.removeAll { !$0.isVisible }
        open.append(window)
        return window
    }
}
