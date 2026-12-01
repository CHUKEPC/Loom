import AppKit
import LoomCore

public protocol LoomNativeControl: AnyObject {
    var view: NSView { get }
    func update(_ element: Element, theme: LoomTheme, animated: Bool)
    func frame(for rect: CGRect) -> CGRect
    var followsAncestorOpacity: Bool { get }
    var followsAncestorMotion: Bool { get }
}

public extension LoomNativeControl {
    func frame(for rect: CGRect) -> CGRect { rect }
    var followsAncestorOpacity: Bool { false }
    var followsAncestorMotion: Bool { false }
}

public protocol LoomNativePlaybackControl: LoomNativeControl {
    func setPlayable(_ playable: Bool)
}

public protocol LoomNativeMotionControl: LoomNativeControl {
    var appearanceSpringPivot: CGPoint? { get }
    func move(to frame: CGRect, curve: LoomCurve?)
}

public extension LoomNativeMotionControl {
    var appearanceSpringPivot: CGPoint? { nil }
}

public protocol LoomHostFramedControl: LoomNativeControl {
    func slotChanged(_ frame: CGRect)
}

public extension LoomHostFramedControl {
    func slotChanged(_ frame: CGRect) {}
}

public protocol LoomNativeTextInput: LoomNativeControl {
    var responder: NSResponder? { get }
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public typealias LoomNativeControlFactory = (_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl?
public typealias LoomNativeControlMeasure = (_ element: Element, _ maxWidth: CGFloat) -> CGSize?

public struct LoomNativePreview {
    public var frame: CGRect
    public var image: CGImage?

    public init(frame: CGRect, image: CGImage?) {
        self.frame = frame
        self.image = image
    }
}

public typealias LoomNativeControlPreview = (_ element: Element, _ size: CGSize, _ scale: CGFloat) -> LoomNativePreview?

public struct LoomGlassSpec: Equatable {
    public var radius: CGFloat
    public var tint: CGColor?
    public var tintAlpha: CGFloat
    public var appearance: String?
    public var shadow: Bool
    public var border: Bool
    public var forceBlur: Bool
    public var customTint: Bool

    public init(radius: CGFloat, tint: CGColor? = nil, tintAlpha: CGFloat = 0.3, appearance: String? = nil, shadow: Bool = true, border: Bool = true, forceBlur: Bool = false, customTint: Bool = false) {
        self.radius = radius
        self.tint = tint
        self.tintAlpha = tintAlpha
        self.appearance = appearance
        self.shadow = shadow
        self.border = border
        self.forceBlur = forceBlur
        self.customTint = customTint
    }
}

public struct LoomGlassTransition {
    public var duration: Double
    public var timingFunction: CAMediaTimingFunction
}

public enum LoomHostedGlassLayout {
    case standalone
    case grouped
    case deferred
}

public protocol LoomHostedGlass: AnyObject {
    var view: NSView { get }
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?)
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout)
}

public extension LoomHostedGlass {
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        update(spec, size: size, transition: transition)
    }
}

public typealias LoomGlassFactory = (_ spec: LoomGlassSpec) -> LoomHostedGlass?

public protocol LoomHostedGlassGroup: AnyObject {
    var view: NSView { get }
    func add(_ glass: LoomHostedGlass)
    func remove(_ glass: LoomHostedGlass)
    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool
    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer]
    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?)
    func layout(size: CGSize)
}

public typealias LoomGlassGroupFactory = (_ spacing: CGFloat) -> LoomHostedGlassGroup?
