import AppKit

public protocol LoomMorphLiveLandingSource: AnyObject {
    var morphLandingLayer: CALayer? { get }
}

public protocol LoomMorphHoldObserving: AnyObject {
    func morphHoldDidChange(_ isHeld: Bool)
}

public protocol LoomMorphCornerProviding: AnyObject {
    var morphCornerRadius: CGFloat { get }
    var morphCorners: CACornerMask { get }
}

public protocol LoomFloatingAboveModals: AnyObject {}

public final class LoomModalView: NSView {
    public struct Options: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let overlay = Options(rawValue: 1)
        public static let contentBelowBackground = Options(rawValue: 2)
        public static let redirectMouseAfterClosing = Options(rawValue: 4)
        fileprivate static let controllerSurface = Options(rawValue: 8)
    }

    public struct Style {
        public var dim: CGColor?
        public var background: CGColor?
        public var border: CGColor?
        public var cornerRadius: CGFloat
        public var inset: CGFloat
        public var fullScreen: Bool
        public var visualEffect: Bool
        public var closable: Bool
        public var shadow: Bool

        public init(dim: CGColor? = CGColor(gray: 0, alpha: 0.6), background: CGColor? = nil, border: CGColor? = nil, cornerRadius: CGFloat = 20, inset: CGFloat = 0, fullScreen: Bool = false, visualEffect: Bool = false, closable: Bool = true, shadow: Bool = true) {
            self.dim = dim
            self.background = background
            self.border = border
            self.cornerRadius = cornerRadius
            self.inset = inset
            self.fullScreen = fullScreen
            self.visualEffect = visualEffect
            self.closable = closable
            self.shadow = shadow
        }
    }

    public struct WindowTarget {
        public let window: NSWindow
        public let parent: NSView?
        public let inset: CGFloat
        public let overlay: LoomModalOverlayPresentation?

        public init(window: NSWindow, parent: NSView?, inset: CGFloat, overlay: LoomModalOverlayPresentation?) {
            self.window = window
            self.parent = parent
            self.inset = inset
            self.overlay = overlay
        }
    }

    public enum Appear: Equatable {
        case bottomToCenter
        case scaleCenter
        case scaleFrom(NSRect)
        case alpha
        case none
        case animateBackground
    }

    public enum Disappear: Equatable {
        case common
        case noneDelayed(CFTimeInterval)
        case noMorph
        case scaleToRect(NSRect, NSView)
    }

    final class Container: NSView {
        let clip: FlippedView
        let border: CALayer?
        let borderBackingView: NSView?

        init(frame: NSRect, style: Style, scale: CGFloat, controllerSurface: Bool) {
            clip = FlippedView(frame: .zero)
            let backingView: NSView?
            if controllerSurface, style.border != nil {
                let view = NSView(frame: .zero)
                view.wantsLayer = true
                view.layerContentsRedrawPolicy = .onSetNeedsDisplay
                view.autoresizesSubviews = false
                view.layer?.isOpaque = true
                view.layer?.masksToBounds = true
                view.layer?.backgroundColor = NSColor.clear.cgColor
                backingView = view
            } else {
                backingView = nil
            }
            borderBackingView = backingView
            border = style.border.map { color in
                let layer = backingView?.layer ?? CALayer()
                if backingView == nil { layer.anchorPoint = .zero }
                layer.borderWidth = 1 / scale
                layer.borderColor = color
                layer.cornerRadius = style.cornerRadius
                if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
                return layer
            }
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            guard let layer else { return }
            layer.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
            layer.backgroundColor = style.background
            layer.masksToBounds = false
            layer.isOpaque = false
            layer.shouldRasterize = true
            layer.rasterizationScale = scale
            if style.shadow {
                let shadow = NSShadow()
                shadow.shadowBlurRadius = 20
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
                shadow.shadowOffset = .zero
                self.shadow = shadow
            }
            if let borderBackingView {
                borderBackingView.frame = bounds
                addSubview(borderBackingView)
            } else if let border {
                border.frame = bounds
                layer.addSublayer(border)
            }
            clip.wantsLayer = true
            clip.layerContentsRedrawPolicy = .never
            clip.layer?.masksToBounds = true
            clip.layer?.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { clip.layer?.cornerCurve = .continuous }
            clip.frame = contentFrame(for: frame.size)
            addSubview(clip)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        func contentFrame(for size: NSSize) -> NSRect {
            border == nil ? NSRect(origin: .zero, size: size) : NSRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        }

        override func resizeSubviews(withOldSize oldSize: NSSize) {}
    }

    final class FlippedView: NSView {
        weak var accessibilityHeader: NSView?

        override var isFlipped: Bool { true }

        override func accessibilityChildren() -> [Any]? {
            guard let header = accessibilityHeader, header.superview === self else {
                return super.accessibilityChildren()
            }
            return NSAccessibility.unignoredChildren(from: [header] + subviews.filter { $0 !== header })
        }
    }

    private struct Weak {
        weak var modal: LoomModalView?
    }

    private static var presented: [Weak] = []

    public static var reduceMotion: () -> Bool = { false }
    public static var windowRedirect: ((NSWindow) -> NSWindow)?
    public static var parentViewRedirect: ((NSWindow) -> NSView?)?
    public static var installWindowEscapeHandler: ((NSWindow, @escaping () -> Void) -> (() -> Void)?)?
    public static var resolveWindowTarget: ((NSWindow) -> WindowTarget?)?
    public static var isExternalOverlayRoot: ((NSView) -> Bool)?
    public static var floatsAboveModals: (NSView) -> Bool = { $0 is LoomFloatingAboveModals }

    public let content: NSView
    public let style: Style
    public let options: Options
    public private(set) var key: String?
    public private(set) var overlayPresentation: LoomModalOverlayPresentation?
    public var onBackgroundClick: (() -> Void)?
    public var onEscape: (() -> Bool)?
    public var onAppear: (() -> Void)?
    public var onDisappear: (() -> Void)?
    public var onParentResize: ((NSSize) -> Void)?

    let container: Container
    private let effect: NSVisualEffectView?
    private var contentSize: NSSize
    private var pressedOutside = false
    private var controllerPressWindowOrigin: NSPoint?
    private var monitor: Any?
    private var removeWindowEscapeHandler: (() -> Void)?
    private var windowCloseObserver: NSObjectProtocol?
    private var morphSource: (() -> NSView?)?
    private var morph: LoomModalMorph?
    private weak var heldSource: NSView?
    private var heldHidden = false
    private var heldOpacity: Float = 1
    private var heldViaOpacity = false
    private var sourceImage: CGImage?
    private weak var preparedSource: NSView?
    private var preparedImage: CGImage?
    private var closeMorphRect: NSRect?
    private var closeMorphCorner: CGFloat = 0
    private var closeMorphCorners: CACornerMask = LoomModalMorph.allCorners
    private var presentedAnimated = false
    private var morphSnapshot: (image: CGImage, screenRect: CGRect)?
    private(set) public var isClosing = false

    public var isPresented: Bool { superview != nil && !isClosing }
    public var containerFrame: NSRect { container.frame }
    public var containerView: NSView { container }
    public var clippedContainerView: NSView { container.clip }

    public func mountControllerChrome(header: NSView?, footer: NSView) {
        if let header {
            container.clip.addSubview(header)
        }
        container.clip.addSubview(footer)
        container.clip.accessibilityHeader = header
    }

    private var root: NSView { effect ?? self }

    private static func scale(_ view: NSView) -> CGFloat {
        view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private var contentBelow: Bool { options.contains(.contentBelowBackground) }
    private var isControllerSurface: Bool { options.contains(.controllerSurface) }

    private init(content: NSView, size: NSSize, parent: NSView, style: Style, options: Options) {
        self.content = content
        self.style = style
        self.options = options
        contentSize = NSSize(width: max(size.width, 2), height: max(size.height, 2))
        let scale = LoomModalView.scale(parent)
        var style = style
        if style.fullScreen || options.contains(.contentBelowBackground) { style.border = nil }
        let bounds = parent.bounds.insetBy(dx: style.inset, dy: style.inset)
        let containerSize = style.fullScreen ? bounds.size : LoomModalView.containerSize(contentSize, border: style.border != nil)
        container = Container(frame: NSRect(origin: .zero, size: containerSize), style: style, scale: scale, controllerSurface: options.contains(.controllerSurface))
        effect = style.visualEffect ? NSVisualEffectView(frame: bounds) : nil
        super.init(frame: bounds)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.backgroundColor = style.fullScreen ? style.background : style.dim
        layer?.cornerRadius = style.inset
        autoresizingMask = [.width, .height]
        if let effect {
            effect.material = NSVisualEffectView.Material(rawValue: LoomMaterialTemplates.ultraDarkRaw) ?? .titlebar
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.autoresizingMask = [.width, .height]
            frame = effect.bounds
            effect.addSubview(self)
        }
        if options.contains(.contentBelowBackground) {
            content.frame = NSRect(origin: .zero, size: contentSize)
            content.wantsLayer = true
        } else {
            if !isControllerSurface {
                content.frame = NSRect(origin: .zero, size: style.fullScreen ? container.clip.bounds.size : contentSize)
            }
            container.clip.addSubview(content)
        }
        addSubview(container)
        center()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        removeEventHandlers()
        releaseSource()
    }

    static func containerSize(_ size: NSSize, border: Bool) -> NSSize {
        border ? NSSize(width: size.width + 2, height: size.height + 2) : size
    }

    public override var isFlipped: Bool { true }

    public override func isAccessibilityElement() -> Bool { false }

    private func centerContentBelow() {
        guard contentBelow, let parent = content.superview else { return }
        let size = content.frame.size
        content.setFrameOrigin(NSPoint(x: round((parent.bounds.width - size.width) / 2), y: round((parent.bounds.height - size.height) / 2)))
    }

    private func center() {
        centerContentBelow()
        if style.fullScreen {
            container.frame = bounds
            container.clip.frame = container.contentFrame(for: bounds.size)
            content.frame = container.clip.bounds
            return
        }
        container.setFrameOrigin(NSPoint(x: round((bounds.width - container.frame.width) / 2), y: round((bounds.height - container.frame.height) / 2)))
    }

    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        center()
        if bounds.size != oldSize { onParentResize?(bounds.size) }
    }

    var dimColor: CGColor? {
        guard !style.fullScreen, effect == nil, superview != nil, let dim = style.dim, dim.alpha > 0, dim.alpha < 1 else { return nil }
        return dim
    }

    public static func makeControllerSurface(_ content: NSView, size: NSSize, in parent: NSView, style: Style) -> LoomModalView {
        LoomModalView(content: content, size: size, parent: parent, style: style, options: .controllerSurface)
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView {
        present(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: nil)
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, for window: NSWindow, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView? {
        let target = resolveWindowTarget?(window) ?? defaultWindowTarget(for: window, inset: style.inset)
        guard let parent = target.parent ?? target.window.contentView else { return nil }
        var style = style
        style.inset = target.inset
        target.window.makeKeyAndOrderFront(nil)
        return present(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: target.overlay)
    }

    private static func defaultWindowTarget(for window: NSWindow, inset: CGFloat) -> WindowTarget {
        let redirected = windowRedirect?(window) ?? window
        let overlay = LoomModalOverlayPresentation.resolve(for: redirected)
        let target = overlay?.window ?? redirected
        return WindowTarget(window: target, parent: parentViewRedirect?(target), inset: inset, overlay: overlay)
    }

    private static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style, appear: Appear, animated: Bool, key: String?, morphFrom source: (() -> NSView?)?, morphSnapshot: (image: CGImage, screenRect: CGRect)?, options: Options, overlay: LoomModalOverlayPresentation?) -> LoomModalView {
        LoomView.releaseActivePointerLock()
        if let key, overlay == nil {
            for modal in presented.compactMap(\.modal) where modal.key == key && modal.window === parent.window && modal.overlayPresentation == nil {
                modal.close()
            }
        }
        var source = source ?? (morphSnapshot == nil ? LoomModalMorphContext.current : nil)
        if source == nil, morphSnapshot == nil, let owner = LoomModalMorphContext.consumeOwner() {
            source = { [weak owner] in owner }
        }
        var snapshot = source == nil ? morphSnapshot : nil
        if source == nil, snapshot == nil, animated, appear == .bottomToCenter, !style.fullScreen, !options.contains(.contentBelowBackground), !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), let pending = LoomModalMorphContext.consumeSnapshot() {
            snapshot = (pending.image, pending.screenRect)
        }
        let prepared = options.contains(.contentBelowBackground) ? nil : source.flatMap { LoomModalView.prepareMorphImage($0, parent: parent, animated: animated, style: style) }
        let modal = LoomModalView(content: content, size: size, parent: parent, style: style, options: options)
        modal.key = key
        modal.overlayPresentation = overlay
        modal.morphSource = source
        modal.preparedSource = prepared?.view
        modal.preparedImage = prepared?.image
        modal.morphSnapshot = snapshot
        modal.show(in: parent, appear: appear, animated: animated)
        return modal
    }

    public func isPresented(in window: NSWindow) -> Bool {
        self.window === window || overlayPresentation?.contains(window) == true
    }

    public static func hasModals(in window: NSWindow) -> Bool {
        presented.contains { $0.modal?.isClosing == false && $0.modal?.isPresented(in: window) == true }
    }

    public static func closeAll(in window: NSWindow? = nil) {
        for modal in presented.compactMap(\.modal) where modal.style.closable && (window.map { modal.isPresented(in: $0) } ?? true) {
            modal.close()
        }
    }

    static func dismissAll(in presentation: LoomModalOverlayPresentation) {
        for modal in presented.compactMap(\.modal) where modal.overlayPresentation === presentation {
            modal.close(.noneDelayed(0))
        }
    }

    public static func isOverlayRoot(_ view: NSView) -> Bool {
        presented.contains { $0.modal?.options.contains(.overlay) == true && $0.modal?.root === view }
    }

    private static func belowView(in parent: NSView) -> NSView? {
        parent.subviews.first { isOverlayRoot($0) || isExternalOverlayRoot?($0) == true }
            ?? parent.subviews.first(where: floatsAboveModals)
    }

    private func show(in parent: NSView, appear: Appear, animated: Bool) {
        let window = parent.window
        let dimmedBelow = LoomModalView.lastDim(in: window, except: self)
        LoomModalView.presented.removeAll { $0.modal == nil }
        LoomModalView.presented.append(Weak(modal: self))
        let root = self.root
        presentedAnimated = animated
        root.layer?.opacity = 0
        let below = options.contains(.overlay) ? nil : LoomModalView.belowView(in: parent)
        if contentBelow {
            content.layer?.opacity = 0
            if options.contains(.overlay) {
                parent.addSubview(root)
                parent.addSubview(content)
            } else {
                if let below { parent.addSubview(content, positioned: .below, relativeTo: below) } else { parent.addSubview(content) }
                parent.addSubview(root, positioned: .above, relativeTo: content)
            }
            centerContentBelow()
        } else if let below {
            parent.addSubview(root, positioned: .below, relativeTo: below)
        } else {
            parent.addSubview(root)
        }
        CATransaction.flush()
        let source = morphCandidate()
        if let source {
            startOpenMorph(from: source)
        } else if let snapshot = morphSnapshot, animated, appear == .bottomToCenter, !style.fullScreen, !contentBelow, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), let window {
            startSnapshotMorph(snapshot, in: window)
        } else if animated, !LoomModalView.reduceMotion() {
            switch appear {
            case .alpha, .animateBackground: break
            default: LoomModalView.add(container.layer, "opacity", from: 0.1, to: 1, duration: 0.25, spring: true)
            }
            if !style.fullScreen, let layer = container.layer {
                let origin = container.frame.origin
                switch appear {
                case .bottomToCenter:
                    LoomModalView.add(layer, "position", from: NSValue(point: NSPoint(x: origin.x, y: origin.y + 100)), to: NSValue(point: origin), duration: 0.2, spring: true)
                case .scaleCenter:
                    LoomModalView.scaleSpring(layer, from: 0.5, size: container.frame.size, scale: LoomModalView.scale(self), duration: 0.35)
                case let .scaleFrom(rect):
                    let to = container.frame
                    LoomModalView.add(layer, "opacity", from: 0.1, to: 1, duration: 0.15, spring: true)
                    LoomModalView.add(layer, "position", from: NSValue(point: rect.origin), to: NSValue(point: to.origin), duration: 0.3, spring: true)
                    LoomModalView.add(layer, "transform.scale.x", from: rect.width / max(1, to.width), to: 1, duration: 0.3, spring: true)
                    LoomModalView.add(layer, "transform.scale.y", from: rect.height / max(1, to.height), to: 1, duration: 0.3, spring: true)
                case .animateBackground:
                    if let effect = effect?.layer { LoomModalView.add(effect, "opacity", from: 0, to: 1, duration: 0.2) }
                case .alpha, .none:
                    break
                }
            } else if style.fullScreen, appear == .animateBackground, let effect = effect?.layer {
                LoomModalView.add(effect, "opacity", from: 0, to: 1, duration: 0.2)
            }
        }
        if dimColor != nil {
            dimmedBelow?.setDim(visible: false, against: self, duration: animated ? 0.15 : 0)
        }
        if animated, let layer {
            LoomModalView.add(layer, "opacity", from: 0, to: 1, duration: 0.15, completion: { [weak self] _ in self?.onAppear?() })
        } else {
            onAppear?()
        }
        if contentBelow {
            if animated, !LoomModalView.reduceMotion() {
                LoomModalView.add(content.layer, "opacity", from: 0.1, to: 1, duration: 0.4, spring: true)
            }
            content.layer?.opacity = 1
        }
        root.layer?.opacity = 1
        if morph != nil, let source { holdSource(source) }
        installEventHandlers()
    }

    private static func prepareMorphImage(_ source: () -> NSView?, parent: NSView, animated: Bool, style: Style) -> (view: NSView, image: CGImage)? {
        guard animated, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen, let window = parent.window else { return nil }
        guard let view = source(), view.window === window, !view.isHiddenOrHasHiddenAncestor, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }
        CATransaction.flush()
        guard let image = LoomModalMorph.controlImage(view) else { return nil }
        return (view, image)
    }

    private func morphCandidate() -> NSView? {
        guard presentedAnimated, let morphSource, !contentBelow, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen else { return nil }
        guard let source = morphSource(), source.window === window, source === heldSource || !source.isHiddenOrHasHiddenAncestor, source.bounds.width >= 1, source.bounds.height >= 1 else { return nil }
        return source
    }

    private var morphBorder: (CGFloat, CGColor?) {
        guard let border = container.border else { return (0, nil) }
        return (border.borderWidth, border.borderColor)
    }

    private func startOpenMorph(from source: NSView) {
        let sourceRect = convert(source.bounds, from: source)
        let displayed = convert(LoomModalMorph.displayedBounds(source), from: source)
        sourceImage = source === preparedSource ? preparedImage : LoomModalMorph.controlImage(source)
        preparedSource = nil
        preparedImage = nil
        let shape = LoomModalView.controlShape(source)
        if !(source is LoomMorphLiveLandingSource) { closeMorphRect = sourceRect }
        closeMorphCorner = shape.radius
        closeMorphCorners = shape.corners
        let border = morphBorder
        let clip = container.clip
        morph = LoomModalMorph.open(host: self, realView: container, liveContent: clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: sourceImage, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: shape.radius, controlCorners: shape.corners, from: displayed, to: container.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func startSnapshotMorph(_ snapshot: (image: CGImage, screenRect: CGRect), in window: NSWindow) {
        morphSnapshot = nil
        let rect = convert(window.convertFromScreen(snapshot.screenRect), from: nil)
        let border = morphBorder
        morph = LoomModalMorph.open(host: self, realView: container, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: snapshot.image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: 0, from: rect, to: container.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func reattach(_ view: NSView) {
        view.frame = container.contentFrame(for: container.bounds.size)
        container.addSubview(view)
    }

    static func controlShape(_ view: NSView) -> (radius: CGFloat, corners: CACornerMask) {
        let circle = min(view.bounds.width, view.bounds.height) / 2
        guard circle > 0 else { return (0, LoomModalMorph.allCorners) }
        let threshold = min(view.bounds.width, view.bounds.height) * 0.7
        func scan(_ layer: CALayer) -> CGFloat {
            var radius = layer.cornerRadius
            for sub in layer.sublayers ?? [] where min(sub.bounds.width, sub.bounds.height) >= threshold {
                radius = max(radius, scan(sub))
            }
            return radius
        }
        func scan(_ v: NSView) -> (CGFloat, CACornerMask) {
            if let provider = v as? LoomMorphCornerProviding { return (provider.morphCornerRadius, provider.morphCorners) }
            var best = (v.layer.map(scan) ?? 0, LoomModalMorph.allCorners)
            for sub in v.subviews where min(sub.bounds.width, sub.bounds.height) >= threshold {
                let hit = scan(sub)
                if hit.0 > best.0 { best = hit }
            }
            return best
        }
        let hit = scan(view)
        return (min(circle, hit.0), hit.1)
    }

    private func holdSource(_ view: NSView) {
        heldSource = view
        if LoomModalView.hostsVisualEffect(view) {
            heldViaOpacity = false
            heldHidden = view.isHidden
            view.isHidden = true
        } else {
            heldViaOpacity = true
            heldOpacity = view.layer?.opacity ?? 1
            view.layer?.opacity = 0
        }
        (view as? LoomMorphHoldObserving)?.morphHoldDidChange(true)
    }

    private static func hostsVisualEffect(_ view: NSView) -> Bool {
        view is NSVisualEffectView || view.subviews.contains(where: hostsVisualEffect)
    }

    private func releaseSource() {
        guard let view = heldSource else { return }
        heldSource = nil
        if heldViaOpacity {
            view.layer?.opacity = heldOpacity
        } else {
            view.isHidden = heldHidden
        }
        heldViaOpacity = false
        (view as? LoomMorphHoldObserving)?.morphHoldDidChange(false)
    }

    private func installEventHandlers() {
        guard monitor == nil, removeWindowEscapeHandler == nil else { return }
        if overlayPresentation == nil, let window {
            windowCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.close(.noneDelayed(0))
            }
        }
        let redirect = options.contains(.redirectMouseAfterClosing)
        if !redirect, let window, let removeHandler = Self.installWindowEscapeHandler?(window, { [weak self] in
            self?.handleEscape()
        }) {
            removeWindowEscapeHandler = removeHandler
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: redirect ? [.keyDown, .leftMouseDown] : .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if redirect {
                guard event.type == .leftMouseDown || self.isTop else { return event }
                self.close()
                return event
            }
            guard event.keyCode == 53, self.isTop else { return event }
            self.handleEscape()
            return nil
        }
    }

    private func handleEscape() {
        guard onEscape?() != true, style.closable else { return }
        close()
    }

    private func removeEventHandlers() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        removeWindowEscapeHandler?()
        removeWindowEscapeHandler = nil
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    private var isTop: Bool {
        LoomModalView.presented.last(where: { $0.modal?.window === window && $0.modal?.isClosing == false })?.modal === self
    }

    private static func lastDim(in window: NSWindow?, except: LoomModalView?) -> LoomModalView? {
        presented.compactMap(\.modal).last { $0 !== except && $0.window === window && !$0.isClosing && $0.dimColor != nil }
    }

    func setDim(visible: Bool, against other: LoomModalView, duration: CFTimeInterval) {
        guard let color = dimColor, let layer else { return }
        layer.backgroundColor = visible ? color : CGColor(gray: 0, alpha: 0)
        guard duration > 0, let otherAlpha = other.dimColor?.alpha else { return }
        let steps = (0...10).map { CGFloat($0) / 10 }
        let animation = CAKeyframeAnimation(keyPath: "backgroundColor")
        animation.values = steps.map { value -> CGColor in
            let otherOpacity = visible ? 1 - value : value
            let alpha = max(0, 1 - (1 - color.alpha) / (1 - otherAlpha * otherOpacity))
            return color.copy(alpha: alpha) ?? color
        }
        animation.keyTimes = steps.map { NSNumber(value: Double($0)) }
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "backgroundColor")
    }

    public func resize(_ size: NSSize, animated: Bool = true) {
        resize(size, animated: animated, updatesContent: true)
    }

    public func resizeControllerSurface(_ size: NSSize, animated: Bool) {
        resize(size, animated: animated, updatesContent: false)
    }

    private func resize(_ size: NSSize, animated: Bool, updatesContent: Bool) {
        guard !style.fullScreen else { return }
        if contentBelow {
            contentSize = NSSize(width: max(size.width, 2), height: max(size.height, 2))
            content.setFrameSize(contentSize)
            centerContentBelow()
            return
        }
        let morphing = morph?.isOpening == true
        let animated = animated && !morphing
        let size = NSSize(width: max(size.width, 2), height: max(size.height, 2))
        contentSize = size
        let full = LoomModalView.containerSize(size, border: container.border != nil)
        let target = NSRect(x: round((bounds.width - full.width) / 2), y: round((bounds.height - full.height) / 2), width: full.width, height: full.height)
        guard target != container.frame else { return }
        let duration: CFTimeInterval? = animated ? 0.2 : nil
        LoomModalView.change(container, to: target, duration: duration)
        LoomModalView.change(container.clip, to: container.contentFrame(for: full), duration: duration)
        if let backingView = container.borderBackingView {
            LoomModalView.change(backingView, to: NSRect(origin: .zero, size: full), duration: duration)
        } else if let border = container.border {
            LoomModalView.change(border, size: full, duration: duration)
        }
        if updatesContent {
            LoomModalView.change(content, to: NSRect(origin: .zero, size: size), duration: duration)
        }
        if morphing {
            morph?.retarget(to: target, contentSize: container.contentFrame(for: full).size)
        }
    }

    public func close(_ disappear: Disappear = .common, completion: (() -> Void)? = nil) {
        guard !isClosing else { return }
        let window = self.window
        let wasDimOwner = LoomModalView.lastDim(in: window, except: nil) === self
        isClosing = true
        removeEventHandlers()
        LoomModalView.presented.removeAll { $0.modal == nil || $0.modal === self }
        if wasDimOwner, let below = LoomModalView.lastDim(in: window, except: self) {
            if case .noneDelayed = disappear {
                below.setDim(visible: true, against: self, duration: 0)
            } else {
                below.setDim(visible: true, against: self, duration: 0.25)
            }
        }
        let root = self.root
        let below = contentBelow ? content : nil
        let finish: () -> Void = { [weak self, weak root, weak below] in
            root?.removeFromSuperview()
            below?.removeFromSuperview()
            self?.releaseSource()
            self?.overlayPresentation = nil
            self?.onDisappear?()
            completion?()
        }
        if disappear == .common, closeMorph(finish: finish) {
            return
        }
        if heldSource is LoomMorphLiveLandingSource {
            morph?.cancel()
            morph = nil
        }
        releaseSource()
        switch disappear {
        case let .noneDelayed(duration):
            if duration > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
            } else {
                finish()
            }
            return
        case .common, .noMorph, .scaleToRect:
            guard let layer = root.layer else { return finish() }
            if let below {
                LoomModalView.add(below.layer, "opacity", from: 1, to: 0, duration: 0.25, removeOnCompletion: false)
            }
            LoomModalView.add(layer, "opacity", from: 1, to: 0, duration: 0.25, removeOnCompletion: false, completion: { _ in finish() })
        }
        if case let .scaleToRect(rect, view) = disappear {
            let old = view.convert(view.bounds, to: root)
            root.addSubview(view)
            guard let layer = view.layer else { return }
            LoomModalView.add(layer, "position", from: NSValue(point: old.origin), to: NSValue(point: rect.origin), duration: 0.25, spring: true, removeOnCompletion: false)
            LoomModalView.add(layer, "transform.scale.x", from: 1, to: rect.width / max(1, old.width), duration: 0.25, spring: true, removeOnCompletion: false)
            LoomModalView.add(layer, "transform.scale.y", from: 1, to: rect.height / max(1, old.height), duration: 0.25, spring: true, removeOnCompletion: false)
        }
    }

    private func closeMorph(finish: @escaping () -> Void) -> Bool {
        var target: NSRect?
        var corner: CGFloat = 0
        var corners = LoomModalMorph.allCorners
        var live: (layer: CALayer, host: NSView)?
        if morphSource != nil {
            if let source = morphCandidate() {
                if let landing = source as? LoomMorphLiveLandingSource, source === heldSource, container.clip.frame.width >= 1, container.clip.frame.height >= 1, let layer = landing.morphLandingLayer, let host = source.superview {
                    live = (layer, host)
                }
                if !(source is LoomMorphLiveLandingSource) || live != nil {
                    target = convert(source.bounds, from: source)
                    let shape = LoomModalView.controlShape(source)
                    corner = shape.radius
                    corners = shape.corners
                }
            } else if let stored = closeMorphRect, sourceImage != nil {
                target = stored
                corner = closeMorphCorner
                corners = closeMorphCorners
            }
        }
        guard let target, let layer else { return false }
        if live == nil {
            let from = layer.backgroundColor
            layer.backgroundColor = CGColor(gray: 0, alpha: 0)
            let dim = CABasicAnimation(keyPath: "backgroundColor")
            dim.fromValue = from
            dim.toValue = CGColor(gray: 0, alpha: 0)
            dim.duration = 0.4
            dim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dim.isRemovedOnCompletion = false
            dim.fillMode = .forwards
            layer.add(dim, forKey: "modalMorph.dim")
        }
        let border = morphBorder
        let image = live == nil ? sourceImage : nil
        let starting = live != nil ? morph?.presentedOpeningFrame : nil
        morph?.cancel()
        let root = self.root
        morph = LoomModalMorph.close(host: self, realView: container, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: corner, controlCorners: corners, to: target, from: container.frame, liveControl: live, startingFrame: starting, completion: { [weak self, weak root] in
            if live != nil {
                self?.morph?.cancel()
                self?.morph = nil
                finish()
                return
            }
            self?.morph = nil
            self?.releaseSource()
            guard let rootLayer = root?.layer else { return finish() }
            LoomModalView.add(rootLayer, "opacity", from: 1, to: 0, duration: 0.15, removeOnCompletion: false, completion: { _ in finish() })
        })
        return true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard options.contains(.redirectMouseAfterClosing) else { return hit }
        return hit === self || hit === container || hit === container.clip ? nil : hit
    }

    public override func scrollWheel(with event: NSEvent) {
        if options.contains(.redirectMouseAfterClosing) { super.scrollWheel(with: event) }
    }
    public override func mouseMoved(with event: NSEvent) {}
    public override func mouseEntered(with event: NSEvent) {}
    public override func mouseExited(with event: NSEvent) {}
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    public override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    private func outside(_ event: NSEvent, requiresBackground: Bool = true) -> Bool {
        let location = isControllerSurface ? window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow : event.locationInWindow
        let point = convert(location, from: nil)
        return (!requiresBackground || bounds.contains(point)) && !container.frame.contains(point)
    }

    public override func mouseDown(with event: NSEvent) {
        if isControllerSurface {
            controllerPressWindowOrigin = window?.frame.origin
            if event.modifierFlags.contains(.control) {
                pressedOutside = false
                return
            }
        }
        pressedOutside = !isClosing && outside(event)
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            pressedOutside = false
            controllerPressWindowOrigin = nil
        }
        if isControllerSurface {
            guard !event.modifierFlags.contains(.control) else { return }
            if let controllerPressWindowOrigin, let window, controllerPressWindowOrigin != window.frame.origin { return }
        }
        guard pressedOutside, outside(event, requiresBackground: !isControllerSurface) else { return }
        if let onBackgroundClick {
            onBackgroundClick()
        } else if style.closable {
            close()
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        if !isControllerSurface { super.rightMouseDown(with: event) }
    }

    public override func rightMouseUp(with event: NSEvent) {
        if !isControllerSurface { super.rightMouseUp(with: event) }
    }

    static func prepare(_ views: [NSView], attach: () -> Void) -> () -> Void {
        let layers = views.compactMap(\.layer).filter { $0.superlayer == nil }
        let opacities = layers.map(\.opacity)
        layers.forEach { $0.opacity = 0 }
        attach()
        if !layers.isEmpty { CATransaction.flush() }
        return {
            for (layer, opacity) in zip(layers, opacities) { layer.opacity = opacity }
        }
    }

    static func add(_ layer: CALayer?, _ keyPath: String, from: Any, to: Any, duration: CFTimeInterval, spring: Bool = false, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let layer else { return }
        let animation: CABasicAnimation
        if spring {
            let s = CASpringAnimation(keyPath: keyPath)
            s.mass = 3
            s.stiffness = 1000
            s.damping = 500
            s.initialVelocity = 0
            s.duration = 0.5
            s.timingFunction = CAMediaTimingFunction(name: .linear)
            s.speed = Float(s.duration / duration)
            animation = s
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.isRemovedOnCompletion = removeOnCompletion
        animation.fillMode = .forwards
        if let completion { animation.delegate = LoomRevealDelegate(completion) }
        layer.add(animation, forKey: keyPath)
    }

    static func scaleSpring(_ layer: CALayer, from: CGFloat, size: NSSize, scale: CGFloat, duration: CFTimeInterval) {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = 5
        a.stiffness = 900
        a.damping = 88
        a.initialVelocity = 0
        a.duration = a.settlingDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        let cx = floor(size.width / 2 * scale) / scale, cy = floor(size.height / 2 * scale) / scale
        func transform(_ s: CGFloat) -> CATransform3D {
            CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), s, s, 1), -cx, -cy, 0)
        }
        a.fromValue = NSValue(caTransform3D: transform(from))
        a.toValue = NSValue(caTransform3D: transform(1))
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        a.speed = Float(a.duration / duration)
        layer.add(a, forKey: "transform")
    }

    static func change(_ view: NSView, to frame: NSRect, duration: CFTimeInterval?) {
        if let duration, let layer = view.layer {
            if frame.origin != view.frame.origin {
                var from = view.frame.origin
                if layer.animation(forKey: "position") != nil, let p = layer.presentation() { from = p.frame.origin }
                add(layer, "position", from: NSValue(point: from), to: NSValue(point: frame.origin), duration: duration)
            }
            if frame.size != view.frame.size {
                animateSize(layer, to: frame.size, duration: duration)
            }
        } else {
            view.layer?.removeAnimation(forKey: "position")
            view.layer?.removeAnimation(forKey: "bounds")
            view.layer?.removeAnimation(forKey: "bounds.size.height")
        }
        view.frame = frame
    }

    static func change(_ layer: CALayer, size: NSSize, duration: CFTimeInterval?) {
        if let duration, layer.bounds.size != size {
            animateSize(layer, to: size, duration: duration)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = NSRect(origin: .zero, size: size)
        CATransaction.commit()
    }

    private static func animateSize(_ layer: CALayer, to size: NSSize, duration: CFTimeInterval) {
        var present = layer.bounds
        if layer.animation(forKey: "bounds") != nil || layer.animation(forKey: "bounds.size.height") != nil, let p = layer.presentation() {
            present.size = p.bounds.size
        }
        if present.width == size.width {
            layer.removeAnimation(forKey: "bounds")
            add(layer, "bounds.size.height", from: present.height, to: size.height, duration: duration)
        } else {
            layer.removeAnimation(forKey: "bounds.size.height")
            add(layer, "bounds", from: NSValue(rect: present), to: NSValue(rect: NSRect(origin: .zero, size: size)), duration: duration)
        }
    }
}
