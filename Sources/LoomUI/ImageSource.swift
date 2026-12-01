import AppKit

public final class LoomImageRequest {
    private var onCancel: (() -> Void)?
    private var onPriority: ((Bool) -> Bool)?

    var tracksViewportPriority: Bool { onPriority != nil }

    convenience init(priority: @escaping (Bool) -> Bool, cancel: @escaping () -> Void) {
        self.init(cancel: cancel)
        onPriority = priority
    }

    func setViewportPriority(_ visible: Bool) -> Bool {
        guard onPriority?(visible) == true else {
            onPriority = nil
            return false
        }
        return true
    }

    public init(cancel: @escaping () -> Void) {
        self.onCancel = cancel
    }

    public func cancel() {
        let f = onCancel
        onCancel = nil
        onPriority = nil
        f?()
    }

    deinit {
        onCancel?()
    }
}

public enum LoomImageLoad {
    static weak var loading: ImageLayer?
    static var offered: CGImage?

    public static var rasterSpace: CGColorSpace? {
        loading?.rasterSpace
    }

    public static var shownImage: CGImage? {
        guard let layer = loading, let contents = layer.contents else { return nil }
        let object = contents as AnyObject
        guard CFGetTypeID(object) == CGImage.typeID else { return nil }
        let image = unsafeBitCast(object, to: CGImage.self)
        offered = image
        return image
    }
}

public struct LoomImageOptions: Hashable {
    public var contentMode: String
    public var topLeft: CGFloat
    public var topRight: CGFloat
    public var bottomLeft: CGFloat
    public var bottomRight: CGFloat
    public var blur: CGFloat

    public init(contentMode: String = "fill", topLeft: CGFloat = 0, topRight: CGFloat = 0, bottomLeft: CGFloat = 0, bottomRight: CGFloat = 0, blur: CGFloat = 0) {
        self.contentMode = contentMode
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
        self.blur = blur
    }

    public init(radius: CGFloat, contentMode: String = "fill", blur: CGFloat = 0) {
        self.init(contentMode: contentMode, topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius, blur: blur)
    }

    public var hasCorners: Bool { topLeft > 0 || topRight > 0 || bottomLeft > 0 || bottomRight > 0 }

    var key: String { "\(contentMode)|\(topLeft),\(topRight),\(bottomLeft),\(bottomRight)|\(blur)" }
}

public protocol LoomInlineMedia: AnyObject {
    var layer: CALayer { get }
    func setPlayable(_ playable: Bool)
    func hosted(in view: NSView?)
}

public extension LoomInlineMedia {
    func hosted(in view: NSView?) {}
}

public protocol LoomImageSource: AnyObject {
    func handles(_ name: String) -> Bool
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest?
    func appliesTransforms(_ name: String) -> Bool
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest?
    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia?
    func drawsRowThumbInWindowSpace(_ name: String) -> Bool
    func imageSize(_ name: String, scale: CGFloat) -> CGSize?
    func contentIdentity(_ name: String) -> String
}

public extension LoomImageSource {
    func appliesTransforms(_ name: String) -> Bool { false }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { nil }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool { false }

    func contentIdentity(_ name: String) -> String { name }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, update: update)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        guard handles(name) else { return nil }
        var delivered: CGImage?
        let request = loadImage(name, size: .zero, scale: scale) { image, _ in
            delivered = image
        }
        request?.cancel()
        guard request == nil, let image = delivered else { return nil }
        let factor = max(1, scale)
        return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
    }
}

public protocol LoomModelAssetSource: AnyObject {
    var modelAssetScope: String { get }
    func modelPayloadData(named name: String) -> Data?
}
