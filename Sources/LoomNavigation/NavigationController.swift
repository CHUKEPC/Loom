import AppKit

public final class LoomNavigationController<Screen: AnyObject> {
    public let stage: LoomNavigationStage
    public var screens: [Screen]

    private final class Focus {
        weak var view: NSView?

        init(_ view: NSView) {
            self.view = view
        }
    }

    private var focus: [ObjectIdentifier: Focus] = [:]

    public init(root: Screen) {
        screens = [root]
        stage = LoomNavigationStage(frame: .zero)
    }

    public func push(_ screen: Screen) {
        if let index = screens.firstIndex(where: { $0 === screen }) {
            screens.remove(at: index)
        }
        screens.append(screen)
    }

    @discardableResult
    public func pop() -> Screen? {
        guard screens.count > 1 else { return nil }
        let screen = screens.removeLast()
        forgetFocus(for: screen)
        return screen
    }

    @discardableResult
    public func replace(with screen: Screen, above root: Screen) -> [Screen] {
        let removed = screens.filter { $0 !== root && $0 !== screen }
        screens = screen === root ? [root] : [root, screen]
        for screen in removed {
            forgetFocus(for: screen)
        }
        return removed
    }

    @discardableResult
    public func popToRoot() -> ArraySlice<Screen> {
        let removed = screens.dropFirst()
        if !removed.isEmpty {
            screens.removeLast(removed.count)
            for screen in removed {
                forgetFocus(for: screen)
            }
        }
        return removed
    }

    public func rememberFocus(for screen: Screen, in page: NSView, window: NSWindow) {
        var view = window.firstResponder as? NSView
        if let editor = view as? NSTextView, editor.isFieldEditor {
            view = editor.delegate as? NSView
        }
        guard let view, view.isDescendant(of: page), view !== page else { return }
        focus[ObjectIdentifier(screen)] = Focus(view)
    }

    public func forgetFocus(for screen: Screen) {
        focus.removeValue(forKey: ObjectIdentifier(screen))
    }

    @discardableResult
    public func restoreFocus(for screen: Screen, in page: NSView, window: NSWindow) -> Bool {
        guard let view = focus.removeValue(forKey: ObjectIdentifier(screen))?.view,
              view.window === window, !view.isHiddenOrHasHiddenAncestor, view.isDescendant(of: page) else { return false }
        return window.makeFirstResponder(view)
    }
}

public final class LoomNavigationStage: NSView {
    private static let positionKey = "position"
    private static let opacityKey = "opacity"
    private static let headerDuration: CFTimeInterval = 0.2

    private final class AnimationCompletion: NSObject, CAAnimationDelegate {
        private let completion: (Bool) -> Void

        init(_ completion: @escaping (Bool) -> Void) {
            self.completion = completion
        }

        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
            completion(flag)
        }
    }

    private var lastSwipeTime: TimeInterval?
    private var swipeVelocity: CGFloat = 0
    public var swipeBackUsesDistanceThreshold = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }

    public func startTrackingSwipe(at time: TimeInterval) {
        lastSwipeTime = time
        swipeVelocity = 0
    }

    public func trackSwipe(delta: CGFloat, at time: TimeInterval) {
        if let lastSwipeTime, time > lastSwipeTime {
            let elapsed = time - lastSwipeTime
            let velocity = delta / max(1.0 / 120, elapsed)
            swipeVelocity = elapsed < 0.1 ? (swipeVelocity + velocity) / 2 : 0
        }
        lastSwipeTime = time
    }

    public func shouldCommitSwipe(distance: CGFloat, at time: TimeInterval, cancelled: Bool) -> Bool {
        guard !cancelled, distance > 0 else { return false }
        if distance > bounds.width / 4 { return true }
        guard let lastSwipeTime, time - lastSwipeTime < 0.08, distance >= 36 else { return false }
        return swipeVelocity > 600 && distance + swipeVelocity * 0.10 > bounds.width / 4
    }

    public func prepareTransition(to incoming: NSView, from outgoing: NSView, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        let layer = incoming.layer
        let detached = layer?.superlayer == nil
        let opacity = layer?.opacity ?? 1
        if detached { layer?.opacity = 0 }
        addSubview(incoming, positioned: isPush ? .above : .below, relativeTo: outgoing.superview === self ? outgoing : nil)
        updateHeaders()
        if detached { CATransaction.flush() }
        return {
            if detached { layer?.opacity = opacity }
        }
    }

    public struct Header {
        public let view: NSView
        public let height: CGFloat
        public let realHeight: CGFloat

        public init(view: NSView, height: CGFloat, realHeight: CGFloat) {
            self.view = view
            self.height = height
            self.realHeight = realHeight
        }
    }

    @discardableResult
    public func layoutHeaders(_ headers: [Header], x: CGFloat, width: CGFloat, place: (NSView, NSRect) -> Void) -> CGFloat {
        var reserved: CGFloat = 0
        var bottom: CGFloat = 0
        for header in headers {
            let top = max(reserved, bottom)
            if header.view.superview !== self {
                addSubview(header.view)
            }
            place(header.view, NSRect(x: x, y: top, width: width, height: header.realHeight))
            bottom = top + header.realHeight
            reserved += header.height
        }
        return max(0, bottom - reserved)
    }

    public func raiseHeaders(_ headers: [Header]) {
        for header in headers {
            addSubview(header.view, positioned: .above, relativeTo: nil)
        }
    }

    public func setPageFrame(_ frame: NSRect, for page: NSView, animated: Bool) {
        guard animated, let layer = page.layer, page.frame != frame else {
            if page.frame != frame { page.frame = frame }
            return
        }
        let presentation = layer.presentation() ?? layer
        let y = presentation.position.y
        let bounds = presentation.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.frame = frame
        if y != layer.position.y {
            Self.animate(layer, key: "loom.header.position", keyPath: "position.y", from: y, to: layer.position.y, duration: Self.headerDuration, curve: .easeOut)
        }
        if bounds.size != layer.bounds.size {
            Self.animate(layer, key: "loom.header.bounds", keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds), duration: Self.headerDuration, curve: .easeOut)
        }
        CATransaction.commit()
    }

    public static func retreat(width: CGFloat, fullSlide: Bool) -> CGFloat {
        fullSlide ? -width : -round(width / 3)
    }

    public static func swipePosition(delta: CGFloat, width: CGFloat, activeX: CGFloat, previousX: CGFloat, fullSlide: Bool) -> (position: CGFloat, previous: CGFloat, opacity: Float) {
        let positive = max(0, delta)
        let progress = min(1, positive / max(1, width))
        return (
            min(activeX + positive, width),
            min(previousX + positive / (fullSlide ? 1 : 3), 0),
            Float(1 - min(1, progress * (fullSlide ? 1 : 2)))
        )
    }

    public static func move(_ view: NSView, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, completion: ((Bool) -> Void)? = nil) {
        let origin = view.frame.origin
        let target = NSPoint(x: x, y: origin.y)
        guard let layer = view.layer else {
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let moving = layer.animation(forKey: positionKey) != nil
        let from = moving ? layer.presentation().map { NSPoint(x: $0.frame.minX, y: origin.y) } ?? origin : origin
        if !animated {
            if moving { layer.removeAnimation(forKey: positionKey) }
        } else if from != target, duration > 0 {
            let offset = NSPoint(x: from.x - target.x, y: 0)
            view.setFrameOrigin(target)
            animate(layer, key: positionKey, from: NSValue(point: offset), to: NSValue(point: .zero), duration: duration, curve: curve, additive: true, completion: completion)
            return
        }
        view.setFrameOrigin(target)
        completion?(true)
    }

    public static func fade(_ view: NSView, to value: Float, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil) {
        guard let layer = view.layer else { return }
        let moving = layer.animation(forKey: opacityKey) != nil
        let from = moving ? layer.presentation()?.opacity ?? layer.opacity : layer.opacity
        if !animated {
            if moving { layer.removeAnimation(forKey: opacityKey) }
        } else if from != value, duration > 0 {
            animate(layer, key: opacityKey, from: from, to: value, duration: duration, curve: curve)
        }
        layer.opacity = value
    }

    private static func animate(_ layer: CALayer, key: String, keyPath: String? = nil, from: Any, to: Any, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let animation: CABasicAnimation
        if let curve {
            animation = CABasicAnimation(keyPath: keyPath ?? key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: curve)
        } else {
            let spring = CASpringAnimation(keyPath: keyPath ?? key)
            spring.mass = 3
            spring.stiffness = 1000
            spring.damping = 500
            spring.initialVelocity = 0
            spring.duration = 0.5
            spring.speed = Float(spring.duration / duration)
            spring.timingFunction = CAMediaTimingFunction(name: .linear)
            animation = spring
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .forwards
        animation.delegate = completion.map(AnimationCompletion.init)
        animation.isAdditive = additive
        layer.add(animation, forKey: key)
    }
}
