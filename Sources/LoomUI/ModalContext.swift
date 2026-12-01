import AppKit

public enum LoomModalMorphContext {
    public struct Snapshot {
        public let image: CGImage
        public let screenRect: CGRect

        public init(image: CGImage, screenRect: CGRect) {
            self.image = image
            self.screenRect = screenRect
        }
    }

    public static let snapshotMaxAge: CFAbsoluteTime = 0.4
    public static let ownerMaxAge: CFAbsoluteTime = 60

    public static var acceptsOwner: (NSView) -> Bool = { _ in true }

    public private(set) static var current: (() -> NSView?)?

    private static var pending: Snapshot?
    private static var pendingTime: CFAbsoluteTime = 0
    private static var generation = 0
    private static weak var owner: NSView?
    private static var ownerTime: CFAbsoluteTime = 0

    public static func withSource<Result>(_ source: (() -> NSView?)?, perform action: () throws -> Result) rethrows -> Result {
        let previous = current
        current = source
        defer { current = previous }
        return try action()
    }

    public static func register(image: CGImage, screenRect: CGRect) {
        pending = Snapshot(image: image, screenRect: screenRect)
        pendingTime = CFAbsoluteTimeGetCurrent()
        generation += 1
        let registered = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + snapshotMaxAge + 0.05) {
            if generation == registered { pending = nil }
        }
    }

    public static func clear() {
        pending = nil
    }

    public static var hasSnapshot: Bool { pending != nil }

    public static func consumeSnapshot() -> Snapshot? {
        defer { pending = nil }
        guard let pending, CFAbsoluteTimeGetCurrent() - pendingTime < snapshotMaxAge, pending.screenRect.width >= 1, pending.screenRect.height >= 1 else { return nil }
        return pending
    }

    public static func registerOwner(_ view: NSView) {
        guard acceptsOwner(view) else {
            owner = nil
            return
        }
        owner = view
        ownerTime = CFAbsoluteTimeGetCurrent()
    }

    public static func clearOwner(_ view: NSView) {
        if owner === view { owner = nil }
    }

    public static func consumeOwner() -> NSView? {
        defer { owner = nil }
        guard let view = owner, CFAbsoluteTimeGetCurrent() - ownerTime < ownerMaxAge, view.window != nil, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }
        return view
    }
}

public final class LoomModalOverlayPresentation {
    final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private struct Weak {
        weak var presentation: LoomModalOverlayPresentation?
    }

    private static var active: [Weak] = []

    public static var presentationParent: (NSWindow) -> NSWindow? = { _ in nil }

    public let window: NSWindow
    public private(set) weak var sourceWindow: NSWindow?
    public private(set) weak var mainWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private let hostedPresentation: AnyObject?
    private var removeHostedCloseObserver: (() -> Void)?

    public static func resolve(for requested: NSWindow) -> LoomModalOverlayPresentation? {
        active.removeAll { $0.presentation == nil }
        let live = active.compactMap(\.presentation)
        if let existing = live.first(where: { $0.window === requested }) { return existing }
        let source: NSWindow?
        let main: NSWindow
        if let parent = presentationParent(requested) {
            source = requested
            main = parent
        } else {
            main = requested
            let key = NSApp.keyWindow
            source = key.flatMap { presentationParent($0) === requested ? $0 : nil }
        }
        if let existing = live.first(where: { $0.mainWindow === main }), source == nil || existing.sourceWindow === source {
            return existing
        }
        guard let source, source.isVisible else { return nil }
        return LoomModalOverlayPresentation(main: main, source: source)
    }

    public static func adopt(
        window: NSWindow,
        main: NSWindow?,
        source: NSWindow?,
        retaining host: AnyObject,
        observeClosing: (@escaping () -> Void) -> (() -> Void)
    ) -> LoomModalOverlayPresentation {
        active.removeAll { $0.presentation == nil }
        if let existing = active.compactMap(\.presentation).first(where: { $0.hostedPresentation === host && $0.window === window }) {
            return existing
        }
        let presentation = LoomModalOverlayPresentation(window: window, main: main, source: source, host: host)
        presentation.removeHostedCloseObserver = observeClosing { [weak presentation] in
            guard let presentation else { return }
            LoomModalView.dismissAll(in: presentation)
        }
        active.append(Weak(presentation: presentation))
        return presentation
    }

    private init(window: NSWindow, main: NSWindow?, source: NSWindow?, host: AnyObject) {
        self.window = window
        mainWindow = main
        sourceWindow = source
        hostedPresentation = host
    }

    init(main: NSWindow, source: NSWindow) {
        mainWindow = main
        sourceWindow = source
        hostedPresentation = nil
        let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.level = source.level
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.appearance = main.appearance
        window.colorSpace = main.colorSpace
        window.contentView?.wantsLayer = true
        self.window = window
        updateFrame()
        source.addChildWindow(window, ordered: .above)
        LoomModalOverlayPresentation.active.append(Weak(presentation: self))
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: main, queue: .main) { [weak self] _ in
                self?.updateFrame()
            })
        }
        for closing in [main, source] {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: closing, queue: .main) { [weak self] _ in
                guard let self else { return }
                LoomModalView.dismissAll(in: self)
            })
        }
    }

    deinit {
        removeHostedCloseObserver?()
        guard hostedPresentation == nil else { return }
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        if wasKey, let sourceWindow, sourceWindow.isVisible {
            sourceWindow.makeKey()
        }
    }

    public func contains(_ window: NSWindow) -> Bool {
        self.window === window || mainWindow === window || sourceWindow === window
    }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }
}
