import AppKit
import LoomCore

public struct LoomPointerCapture {
    public var lock: () -> Void
    public var unlock: () -> Void

    public init(lock: @escaping () -> Void, unlock: @escaping () -> Void) {
        self.lock = lock
        self.unlock = unlock
    }

    public static let system = LoomPointerCapture(lock: {
        NSCursor.hide()
        _ = CGAssociateMouseAndMouseCursorPosition(0)
    }, unlock: {
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    })
}

final class LoomPointerLock {
    weak var element: Element?
    weak var window: NSWindow?
    let point: CGPoint
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var observers: [NSObjectProtocol] = []
    var monitor: Any?
    var stopFrames: (() -> Void)?
    var restoresMouseMoved = false
    private let capture: LoomPointerCapture
    private var captured = true

    init(element: Element, point: CGPoint, window: NSWindow, capture: LoomPointerCapture) {
        self.element = element
        self.point = point
        self.window = window
        self.capture = capture
        capture.lock()
    }

    func end() {
        guard captured else { return }
        captured = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        stopFrames?()
        stopFrames = nil
        if restoresMouseMoved { window?.acceptsMouseMovedEvents = false }
        capture.unlock()
    }

    deinit {
        guard captured else { return }
        if Thread.isMainThread {
            end()
            return
        }
        let observers = observers
        let monitor = monitor
        let stopFrames = stopFrames
        let capture = capture
        DispatchQueue.main.async {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            if let monitor { NSEvent.removeMonitor(monitor) }
            stopFrames?()
            capture.unlock()
        }
    }
}

final class LoomCaptureHintPill {
    static var visibleDuration: TimeInterval = 2.5
    let layer = CALayer()
    private let label = CALayer()
    private var hideWork: DispatchWorkItem?
    private var rendered: (text: String, scale: CGFloat, color: CGColor)?

    init() {
        layer.zPosition = 10_000
        layer.masksToBounds = true
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        label.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        layer.addSublayer(label)
    }

    var isShown: Bool { layer.superlayer != nil }

    func show(_ text: String, in host: CALayer, placedIn reference: CALayer, width: CGFloat, top: CGFloat, scale: CGFloat, fill: CGColor, ink: CGColor) {
        let size = render(text, scale: scale, ink: ink)
        let height = ceil(size.height) + 10
        let pillWidth = min(width - 16, ceil(size.width) + 24)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = fill
        layer.cornerRadius = height / 2
        layer.frame = host.convert(CGRect(x: floor((width - pillWidth) / 2), y: top + 10, width: pillWidth, height: height), from: reference)
        label.frame = CGRect(x: floor((pillWidth - size.width) / 2), y: floor((height - size.height) / 2), width: size.width, height: size.height)
        if layer.superlayer !== host { host.addSublayer(layer) }
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 0
        fade.toValue = 1
        fade.duration = 0.15
        layer.opacity = 1
        layer.add(fade, forKey: "fade")
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fadeOut() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomCaptureHintPill.visibleDuration, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        layer.removeAnimation(forKey: "fade")
        layer.removeFromSuperlayer()
    }

    private func fadeOut() {
        hideWork = nil
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.hideWork == nil, self.layer.opacity == 0 else { return }
            self.layer.removeFromSuperlayer()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.3
        layer.opacity = 0
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func render(_ text: String, scale: CGFloat, ink: CGColor) -> CGSize {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: ink) ?? NSColor.white])
        let measured = attributed.size()
        let size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
        if let rendered, rendered.text == text, rendered.scale == scale, rendered.color == ink { return size }
        let pixelWidth = max(1, Int(size.width * scale))
        let pixelHeight = max(1, Int(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return size }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        attributed.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        label.contents = context.makeImage()
        label.contentsScale = scale
        rendered = (text, scale, ink)
        return size
    }
}

extension LoomView {
    @_spi(LoomTools) public static var pointerCapture = LoomPointerCapture.system
    @_spi(LoomTools) public static var appIsActive: () -> Bool = { NSApp?.isActive == true }
    private static weak var pointerLockOwner: LoomView?

    public var pointerLocked: Bool { pointerLockState != nil }

    public static func releaseActivePointerLock() {
        pointerLockOwner?.releasePointerLock()
    }

    public func showInputCaptureHint() {
        guard let text = inputCaptureHint, !text.isEmpty, window != nil, bounds.width > 40, let root = layer else { return }
        let pill = captureHintPill ?? LoomCaptureHintPill()
        captureHintPill = pill
        let scale = window?.backingScaleFactor ?? 2
        let fill = theme.color(nil, default: "text").copy(alpha: 0.86) ?? theme.color(nil, default: "text")
        pill.show(text, in: root, placedIn: content, width: bounds.width, top: max(0, visibleRect.minY), scale: scale, fill: fill, ink: theme.color(nil, default: "background"))
    }

    public var inputCaptureHintShown: Bool { captureHintPill?.isShown == true }

    public func hideInputCaptureHint() {
        captureHintPill?.hide()
    }

    func lookTarget(at p: CGPoint) -> Element? {
        guard runtime.lookHandlers, let e = hit(runtime.root, p, { $0.style.onLook != nil && !$0.style.disabled })?.0 else { return nil }
        if controlAbove(e, at: p, scrollOnly: false) { return nil }
        return e
    }

    func pointerLockMouseDown(_ event: NSEvent, at p: CGPoint) {
        guard runtime.lookHandlers, pointerLockState == nil, event.type == .leftMouseDown, inputCaptureHint?.isEmpty == false,
              event.modifierFlags.intersection([.control, .command, .option]).isEmpty,
              let window, event.window === window, window.isKeyWindow, LoomView.appIsActive(),
              window.attachedSheet == nil, NSApp?.modalWindow == nil, playbackActive,
              !isHiddenOrHasHiddenAncestor, visibleRect.contains(p), let e = lookTarget(at: p) else { return }
        if window.firstResponder !== self, acceptsFocus { window.makeFirstResponder(self) }
        guard window.firstResponder === self else { return }
        beginPointerLock(e, at: p, in: window)
    }

    private func beginPointerLock(_ e: Element, at p: CGPoint, in window: NSWindow) {
        LoomView.pointerLockOwner?.releasePointerLock()
        let lock = LoomPointerLock(element: e, point: p, window: window, capture: LoomView.pointerCapture)
        pointerLockState = lock
        LoomView.pointerLockOwner = self
        if !window.acceptsMouseMovedEvents {
            window.acceptsMouseMovedEvents = true
            lock.restoresMouseMoved = true
        }
        let center = NotificationCenter.default
        let release: (Notification) -> Void = { [weak self] _ in self?.releasePointerLock() }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            lock.observers.append(center.addObserver(forName: name, object: window, queue: .main, using: release))
        }
        lock.observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
            if window?.occlusionState.contains(.visible) != true { self?.releasePointerLock() }
        })
        for name in [NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            lock.observers.append(center.addObserver(forName: name, object: nil, queue: .main, using: release))
        }
        lock.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.pointerLockMonitor(event)
            return event
        }
        lock.stopFrames = loomFrames(maxFps: 0) { [weak self] _ in self?.flushPointerLook() }
        deliverLook(e, dx: 0, dy: 0, locked: true)
        showInputCaptureHint()
    }

    public func releasePointerLock() {
        guard let lock = pointerLockState else { return }
        pointerLockState = nil
        if LoomView.pointerLockOwner === self { LoomView.pointerLockOwner = nil }
        lock.end()
        if let e = lock.element, e.style.onLook != nil, attached(e) {
            deliverLook(e, dx: lock.dx, dy: lock.dy, locked: false)
        }
    }

    func pointerLockMonitor(_ event: NSEvent) {
        guard pointerLockState != nil else { return }
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 || event.modifierFlags.contains(.command) { releasePointerLock() }
        case .rightMouseDown:
            releasePointerLock()
        case .leftMouseDown:
            if event.modifierFlags.contains(.control) || event.window !== window { releasePointerLock() }
        default:
            break
        }
    }

    private func attached(_ e: Element) -> Bool {
        var current: Element? = e
        while let x = current {
            if x === runtime.root { return true }
            current = x.parent
        }
        return false
    }

    func validLookElement() -> Element? {
        guard let lock = pointerLockState, let e = lock.element, e.style.onLook != nil, !e.style.disabled, !e.style.hidden, attached(e),
              let window, window === lock.window, window.isKeyWindow, window.firstResponder === self,
              playbackActive, !isHiddenOrHasHiddenAncestor, visibleRect.contains(lock.point) else { return nil }
        return e
    }

    public func routeCapturedPointer(_ event: NSEvent) -> Bool {
        guard let lock = pointerLockState else { return false }
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard validLookElement() != nil else {
                releasePointerLock()
                return false
            }
            lock.dx += event.deltaX
            lock.dy += event.deltaY
            return true
        case .scrollWheel, .magnify, .rotate, .swipe:
            deliverCapturedGesture(event)
            return true
        default:
            return false
        }
    }

    @_spi(LoomTools) public func flushPointerLook() {
        guard let lock = pointerLockState, lock.dx != 0 || lock.dy != 0 else { return }
        guard let e = validLookElement() else {
            releasePointerLock()
            return
        }
        let dx = lock.dx
        let dy = lock.dy
        lock.dx = 0
        lock.dy = 0
        deliverLook(e, dx: dx, dy: dy, locked: true)
    }

    private func deliverLook(_ e: Element, dx: CGFloat, dy: CGFloat, locked: Bool) {
        guard let action = e.style.onLook else { return }
        renderer.tracking = true
        runtime.perform(action: action, on: e, arguments: [.double(Double(dx)), .double(Double(dy)), .bool(locked)])
        updateNow()
        renderer.tracking = false
    }

    public func capturesGesture(_ event: NSEvent) -> Bool {
        if pointerLockState != nil { return true }
        return capturesGesture(event.type, at: convert(event.locationInWindow, from: nil))
    }

    func capturesGesture(_ type: NSEvent.EventType, at p: CGPoint) -> Bool {
        guard visibleRect.contains(p) else { return false }
        switch type {
        case .scrollWheel:
            if runtime.scrollHandlers, scrollHandler(at: p) != nil { return true }
            return hit(runtime.root, p, { $0.style.onSwipe != nil && !$0.style.disabled }) != nil
        case .magnify:
            return runtime.pinchHandlers && hit(runtime.root, p, { $0.style.onMagnify != nil && !$0.style.disabled }) != nil
        case .rotate:
            return runtime.pinchHandlers && hit(runtime.root, p, { $0.style.onRotate != nil && !$0.style.disabled }) != nil
        default:
            return false
        }
    }

    public func deliverCapturedGesture(_ event: NSEvent) {
        let p = pointerLockState?.point ?? convert(event.locationInWindow, from: nil)
        switch event.type {
        case .scrollWheel:
            if runtime.scrollHandlers, gestureScroll(at: p, phase: event.phase, momentum: event.momentumPhase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                                     timestamp: event.timestamp, precise: event.hasPreciseScrollingDeltas, modifiers: event.modifierFlags) { return }
            _ = swipeScrollWheel(event, at: p)
        case .magnify:
            _ = gestureMagnify(at: p, phase: event.phase, magnification: event.magnification)
        case .rotate:
            _ = gestureRotate(at: p, phase: event.phase, degrees: CGFloat(event.rotation))
        default:
            break
        }
    }
}
