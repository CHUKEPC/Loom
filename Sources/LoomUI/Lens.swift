import AppKit
import ObjectiveC
import QuartzCore

final class LoomLensRuntime {
    static let shared = LoomLensRuntime()

    static var portalType: CALayer.Type? {
        guard #available(macOS 26.0, *), LoomGlassTemplates.available else { return nil }
        return validatedPortalType
    }

    private static let validatedPortalType: CALayer.Type? = {
        guard let type = NSClassFromString("CAPortalLayer") as? CALayer.Type,
              supports(type, setters: ["sourceLayer": "@", "hidesSourceLayer": "B", "matchesPosition": "B", "matchesTransform": "B"]) else { return nil }
        return type
    }()

    private let layerTypes: [String: CALayer.Type]
    private let effectTypes: [String: NSObject.Type]
    private let filterClass: NSObjectProtocol
    private let filterSelector = NSSelectorFromString("filterWithName:")

    private init?() {
        guard let portalType = Self.portalType else { return nil }
        var layerTypes: [String: CALayer.Type] = ["CAPortalLayer": portalType]
        var effectTypes: [String: NSObject.Type] = [:]
        for name in ["CABackdropLayer", "CASDFLayer", "CASDFElementLayer"] {
            guard let type = NSClassFromString(name) as? CALayer.Type else { return nil }
            layerTypes[name] = type
        }
        for name in ["CASDFOutputEffect", "CASDFGlassDisplacementEffect", "CASDFKeyFillHighlightEffect"] {
            guard let type = NSClassFromString(name) as? NSObject.Type else { return nil }
            effectTypes[name] = type
        }
        guard let filterType = NSClassFromString("CAFilter"),
              let filterClass = filterType as AnyObject as? NSObjectProtocol,
              let factory = class_getClassMethod(filterType, filterSelector),
              Self.matches(factory, result: "@", arguments: ["@"]),
              Self.supports(filterType, setters: ["name": "@"]),
              Self.supports(layerTypes["CABackdropLayer"]!, setters: ["scale": "d"]),
              Self.supports(layerTypes["CASDFLayer"]!, setters: ["effect": "@", "smoothness": "d"]),
              Self.supports(layerTypes["CASDFElementLayer"]!, setters: ["mode": "@", "operation": "@"]),
              Self.supports(effectTypes["CASDFOutputEffect"]!, setters: ["minimum": "d", "maximum": "d"]),
              Self.supports(effectTypes["CASDFGlassDisplacementEffect"]!, setters: ["height": "d", "curvature": "d", "angle": "d", "maskOffset": "d"]),
              Self.supports(effectTypes["CASDFKeyFillHighlightEffect"]!, setters: [
                "keyColor": "^{CGColor", "fillColor": "^{CGColor", "keyHeight": "d", "fillHeight": "d",
                "keyAngle": "d", "fillAngle": "d", "keySpread": "d", "fillSpread": "d",
                "keyAmount": "d", "fillAmount": "d", "curvature": "d",
              ]) else {
            return nil
        }
        self.layerTypes = layerTypes
        self.effectTypes = effectTypes
        self.filterClass = filterClass
        guard makeFilter("glassBackground", inputs: LoomLensSurface.requiredBackgroundInputs) != nil,
              makeFilter("glassForeground", inputs: LoomLensSurface.foregroundInputs) != nil,
              makeFilter("gaussianBlur", inputs: ["inputRadius", "inputNormalizeEdges"]) != nil,
              makeFilter("colorMatrix", inputs: ["inputColorMatrix", "inputPremultipliedValues"]) != nil,
              makeFilter("vibrantColorMatrix", inputs: ["inputColorMatrix", "inputClamp"]) != nil,
              makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]) != nil else {
            return nil
        }
    }

    static func hasSetter(_ object: NSObject, key: String) -> Bool {
        object.responds(to: NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":"))
    }

    private static func supports(_ type: AnyClass, setters: [String: String]) -> Bool {
        for (key, argument) in setters {
            let selector = NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            guard let method = class_getInstanceMethod(type, selector), matches(method, result: "v", arguments: [argument]) else { return false }
        }
        return true
    }

    private static func matches(_ method: Method, result: String, arguments: [String]) -> Bool {
        guard method_getNumberOfArguments(method) == arguments.count + 2 else { return false }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType).hasPrefix(result) else { return false }
        for (index, expected) in arguments.enumerated() {
            guard let argument = method_copyArgumentType(method, UInt32(index + 2)) else { return false }
            let actual = String(cString: argument)
            free(argument)
            guard actual.hasPrefix(expected) else { return false }
        }
        return true
    }

    func layer(_ name: String) -> CALayer {
        let layer = layerTypes[name]!.init()
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        return layer
    }

    func effect(_ name: String) -> NSObject {
        effectTypes[name]!.init()
    }

    func makeFilter(_ name: String, inputs: Set<String>) -> NSObject? {
        guard let filter = filterClass.perform(filterSelector, with: name)?.takeUnretainedValue() as? NSObject,
              filter.responds(to: NSSelectorFromString("inputKeys")),
              let keys = filter.value(forKey: "inputKeys") as? [String], inputs.isSubset(of: Set(keys)) else {
            return nil
        }
        return filter
    }

    func shape(effect: NSObject, name: String) -> CALayer {
        let field = layer("CASDFLayer")
        field.name = name
        field.frame = .zero
        field.setValue(effect, forKey: "effect")
        field.setValue(0.0, forKey: "smoothness")
        let element = layer("CASDFElementLayer")
        element.frame = field.bounds
        element.cornerRadius = 0
        element.setValue("bounds", forKey: "mode")
        element.setValue("union", forKey: "operation")
        field.addSublayer(element)
        return field
    }
}

enum LoomLensAnimation {
    case immediate
    case animated(duration: TimeInterval, timingFunction: CAMediaTimingFunctionName)
    case spring(duration: TimeInterval)

    var duration: TimeInterval {
        switch self {
        case .immediate: return 0
        case let .animated(duration, _), let .spring(duration): return max(0, duration)
        }
    }

    func update(_ layer: CALayer, key: String, value: Any) {
        if let current = layer.value(forKeyPath: key) as? NSObject, let next = value as? NSObject, current.isEqual(next) {
            if case .immediate = self { layer.removeAnimation(forKey: key) }
            return
        }
        let existing = layer.animation(forKey: key) as? CABasicAnimation
        let previous = existing.map { layer.presentation()?.value(forKeyPath: key) ?? $0.fromValue } ?? layer.value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        layer.removeAnimation(forKey: key)
        guard duration > 0, let previous else { return }
        let animation: CABasicAnimation
        switch self {
        case .immediate:
            return
        case let .animated(duration, timingFunction):
            animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timingFunction)
        case let .spring(duration):
            let spring = CASpringAnimation(keyPath: key)
            spring.mass = 3
            spring.stiffness = 1000
            spring.damping = 500
            spring.duration = 0.5
            spring.speed = Float(0.5 / duration)
            spring.timingFunction = CAMediaTimingFunction(name: .linear)
            animation = spring
        }
        animation.fromValue = previous
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    func frame(_ layer: CALayer, _ frame: CGRect, boundsOrigin: CGPoint = .zero) {
        update(layer, key: "position", value: NSValue(point: frame.origin))
        update(layer, key: "bounds", value: NSValue(rect: CGRect(origin: boundsOrigin, size: frame.size)))
    }
}

struct LoomLensSource {
    let layer: CALayer
    let frame: CGRect
    let bounds: CGRect
    let magnificationCenter: CGPoint
}

final class LoomLensPortal {
    let layer: CALayer

    init(source: CALayer, runtime: LoomLensRuntime) {
        layer = runtime.layer("CAPortalLayer")
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.setValue(source, forKey: "sourceLayer")
        layer.setValue(true, forKey: "hidesSourceLayer")
        layer.setValue(false, forKey: "matchesPosition")
        layer.setValue(false, forKey: "matchesTransform")
    }

    func remove() {
        layer.setValue(nil, forKey: "sourceLayer")
        layer.removeFromSuperlayer()
    }
}

final class LoomLensRestingBackdrop {
    let layer = CALayer()
    private let backdrop: CALayer
    private let tint = CALayer()

    init?(runtime: LoomLensRuntime) {
        guard let blur = runtime.makeFilter("gaussianBlur", inputs: ["inputRadius", "inputNormalizeEdges"]) else { return nil }
        blur.setValue("lensRestingBlur", forKey: "name")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        backdrop = runtime.layer("CABackdropLayer")
        backdrop.filters = [blur]
        layer.name = "lensRestingBackground"
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        tint.anchorPoint = .zero
        layer.addSublayer(backdrop)
        layer.addSublayer(tint)
    }

    func update(frame: CGRect, opacity: CGFloat, blurRadius: CGFloat, tintColor: CGColor?, scale: CGFloat, animation: LoomLensAnimation) {
        let bounds = CGRect(origin: .zero, size: frame.size)
        animation.frame(layer, frame)
        animation.update(layer, key: "cornerRadius", value: frame.height / 2)
        animation.update(layer, key: "opacity", value: Float(opacity))
        for child in [backdrop, tint] {
            animation.frame(child, bounds)
            child.contentsScale = scale
        }
        layer.contentsScale = scale
        backdrop.setValue(scale, forKey: "scale")
        backdrop.setValue(blurRadius, forKeyPath: "filters.lensRestingBlur.inputRadius")
        tint.backgroundColor = tintColor
    }

    func remove() {
        layer.removeAllAnimations()
        layer.removeFromSuperlayer()
    }
}

final class LoomLensSurface {
    static let renderOutset: CGFloat = 32

    static let backgroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputInnerRefractionAmount", "inputInnerRefractionHeight",
        "inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity",
        "inputBlurRadius", "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
        "inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixBlack", "inputFaceColorMatrixSaturation",
        "inputFaceColorMatrixFillColor", "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputBleedOpacity", "inputShadowOffset", "inputShadowAmount", "inputShadowHeight", "inputShadowOpacity",
        "inputShadowColorMatrixFillColor", "inputShadowRadius", "inputRingShadowOffset", "inputRingShadowStrokeWidth",
        "inputRingShadowBlurRadius", "inputRingShadowOpacity", "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle",
        "inputKeyFillHighlightSpread", "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount",
        "inputKeyFillHighlightEffectOffset", "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    static let tuningBackgroundInputs: Set<String> = [
        "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR",
        "inputRingShadowOffset", "inputRingShadowStrokeWidth", "inputRingShadowBlurRadius", "inputRingShadowOpacity",
        "inputKeyFillHighlightHeight", "inputKeyFillHighlightAngle", "inputKeyFillHighlightSpread",
        "inputKeyFillHighlightSpreadSDR", "inputKeyFillHighlightAmount", "inputKeyFillHighlightEffectOffset",
        "inputKeyFillHighlightColorBias",
        "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity",
    ]
    static let requiredBackgroundInputs = backgroundInputs.subtracting(tuningBackgroundInputs)
    static let foregroundInputs: Set<String> = [
        "inputSourceSublayerName", "inputRefractionAmount", "inputRefractionHeight", "inputRefractionOffset",
        "inputAberrationAmount", "inputAberrationHeight", "inputAberrationOffset", "inputAberrationAngle",
        "inputEdgeStart", "inputEdgeEnd", "inputEdgeOpacityStart", "inputEdgeOpacityEnd",
    ]

    let backdrop: CALayer
    let surface = CALayer()
    let unlensedContent = CALayer()
    private let background: CALayer
    private let content = CALayer()
    private let foreground: CALayer
    private let highlight: CALayer
    private let contentMask = CAShapeLayer()
    private let backdropField: CALayer
    private let backgroundField: CALayer
    private let contentField: CALayer
    private let foregroundField: CALayer
    private let runtime: LoomLensRuntime
    private var portals: [ObjectIdentifier: LoomLensPortal] = [:]
    private var unlensedPortals: [ObjectIdentifier: LoomLensPortal] = [:]

    var portalCount: Int { portals.count }

    init?(runtime: LoomLensRuntime) {
        guard let backgroundFilter = runtime.makeFilter("glassBackground", inputs: Self.requiredBackgroundInputs),
              let foregroundFilter = runtime.makeFilter("glassForeground", inputs: Self.foregroundInputs),
              let highlightFilter = runtime.makeFilter("vibrantColorMatrix", inputs: ["inputColorMatrix", "inputClamp"]),
              let backdropDisplacement = runtime.makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]),
              let contentDisplacement = runtime.makeFilter("displacementMap", inputs: ["inputAmount", "inputSourceSublayerName"]) else {
            return nil
        }
        self.runtime = runtime
        backdrop = runtime.layer("CABackdropLayer")
        background = runtime.layer("CABackdropLayer")
        foreground = runtime.layer("CABackdropLayer")
        let backdropEffect = runtime.effect("CASDFGlassDisplacementEffect")
        let contentEffect = runtime.effect("CASDFGlassDisplacementEffect")
        for effect in [backdropEffect, contentEffect] {
            effect.setValue(1.0, forKey: "curvature")
            effect.setValue(0.0, forKey: "angle")
            effect.setValue(0.0, forKey: "maskOffset")
        }
        backdropField = runtime.shape(effect: backdropEffect, name: "lensBackdropField")
        contentField = runtime.shape(effect: contentEffect, name: "lensContentField")
        func output() -> NSObject {
            let effect = runtime.effect("CASDFOutputEffect")
            effect.setValue(-10000.0, forKey: "minimum")
            effect.setValue(Self.renderOutset, forKey: "maximum")
            return effect
        }
        backgroundField = runtime.shape(effect: output(), name: "lensBackgroundField")
        foregroundField = runtime.shape(effect: output(), name: "lensForegroundField")
        let highlightEffect = runtime.effect("CASDFKeyFillHighlightEffect")
        highlightEffect.setValue(CGColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "keyColor")
        highlightEffect.setValue(CGColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "fillColor")
        for (key, value) in ["keyHeight": 1.0, "fillHeight": 1.0, "keyAngle": 0.0, "fillAngle": Double.pi,
                             "keySpread": 1.396263401595464, "fillSpread": 1.396263401595464,
                             "keyAmount": 0.5, "fillAmount": 0.5, "diffuseAmountScale": 0.15, "curvature": 0.75] {
            if LoomLensRuntime.hasSetter(highlightEffect, key: key) { highlightEffect.setValue(value, forKey: key) }
        }
        highlight = runtime.shape(effect: highlightEffect, name: "lensHighlight")
        let matrix: [Float] = [
            1.1201999, -0.1894, -0.019, 0, 0.1471,
            -0.0563, 0.98709995, -0.0191, 0, 0.1471,
            -0.0563, -0.1893, 1.1574, 0, 0.1471,
            0, 0, 0, 1, 0,
        ]
        let matrixValue = matrix.withUnsafeBufferPointer {
            NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
        }
        highlightFilter.setValue(matrixValue, forKey: "inputColorMatrix")
        highlightFilter.setValue(1.0, forKey: "inputClamp")
        highlight.filters = [highlightFilter]
        for (filter, name, field) in [
            (backgroundFilter, "lensBackground", backgroundField),
            (foregroundFilter, "lensForeground", foregroundField),
            (backdropDisplacement, "lensBackdrop", backdropField),
            (contentDisplacement, "lensContent", contentField),
        ] {
            filter.setValue(name, forKey: "name")
            filter.setValue(field.name!, forKey: "inputSourceSublayerName")
        }
        let backgroundKeys = Set(backgroundFilter.value(forKey: "inputKeys") as? [String] ?? [])
        func setBackground(_ value: Any, forKey key: String) {
            if backgroundKeys.contains(key) { backgroundFilter.setValue(value, forKey: key) }
        }
        for key in ["inputOuterRefractionAmount", "inputOuterRefractionHeight", "inputRefractionOpacity", "inputBlurRadius",
                    "inputBlurOpacity0", "inputBlurOpacity1", "inputBlurOpacity2", "inputBlurOpacity3",
                    "inputFaceColorMatrixBlack", "inputBleedOpacity", "inputShadowHeight",
                    "inputBlurFillLightenOpacity", "inputBlurFillDarkenOpacity", "inputBlurFillNormalOpacity"] {
            setBackground(0.0, forKey: key)
        }
        for key in ["inputFaceOpacity", "inputFaceColorMatrixWhite", "inputFaceColorMatrixSaturation",
                    "inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR"] {
            setBackground(1.0, forKey: key)
        }
        setBackground(CGColor(red: 0, green: 0, blue: 0, alpha: 0), forKey: "inputFaceColorMatrixFillColor")
        setBackground(CGColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputShadowColorMatrixFillColor")
        setBackground(NSValue(size: NSSize(width: 0, height: 7)), forKey: "inputShadowOffset")
        for (key, value) in ["inputShadowOpacity": 0.001, "inputShadowRadius": 8.0, "inputRingShadowOffset": 8.0,
                             "inputRingShadowStrokeWidth": 4.0, "inputRingShadowBlurRadius": 3.0, "inputRingShadowOpacity": 0.1,
                             "inputKeyFillHighlightHeight": 1.0, "inputKeyFillHighlightAngle": Double.pi / 2,
                             "inputKeyFillHighlightSpread": Double.pi / 2, "inputKeyFillHighlightSpreadSDR": Double.pi * 2 / 3,
                             "inputKeyFillHighlightAmount": 0.5, "inputKeyFillHighlightEffectOffset": -1.0,
                             "inputKeyFillHighlightColorBias": -0.3] {
            setBackground(value, forKey: key)
        }
        for (key, value) in ["inputRefractionAmount": 0.0, "inputRefractionHeight": 0.0, "inputRefractionOffset": 0.0,
                             "inputAberrationHeight": 0.0, "inputAberrationAngle": -Double.pi / 12,
                             "inputEdgeEnd": 0.0, "inputEdgeOpacityStart": 1.0, "inputEdgeOpacityEnd": 0.0] {
            foregroundFilter.setValue(value, forKey: key)
        }
        backdropDisplacement.setValue(0.0, forKey: "inputAmount")
        contentDisplacement.setValue(0.0, forKey: "inputAmount")
        backdrop.filters = [backdropDisplacement]
        background.filters = [backgroundFilter]
        content.filters = [contentDisplacement]
        foreground.filters = [foregroundFilter]
        backdrop.addSublayer(backdropField)
        background.addSublayer(backgroundField)
        content.addSublayer(contentField)
        foreground.addSublayer(foregroundField)
        contentField.zPosition = -1
        unlensedContent.name = "lensUnlensedContent"
        for layer in [surface, content, contentMask, unlensedContent] {
            layer.anchorPoint = .zero
            layer.masksToBounds = false
        }
        content.mask = contentMask
        contentMask.fillColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        for layer in [background, content, foreground, highlight] { surface.addSublayer(layer) }
    }

    func update(frame: CGRect, progress: CGFloat, canvasSize: CGSize, sources: [LoomLensSource], scale: CGFloat, animation: LoomLensAnimation) {
        let radius = frame.height / 2
        let bounds = CGRect(origin: .zero, size: frame.size)
        let fieldBounds = bounds.insetBy(dx: -Self.renderOutset, dy: -Self.renderOutset)
        unlensedContent.frame = CGRect(origin: .zero, size: canvasSize)
        animation.frame(backdrop, frame.insetBy(dx: -Self.renderOutset, dy: -Self.renderOutset), boundsOrigin: fieldBounds.origin)
        animation.frame(surface, frame)
        for layer in [backdrop, background, foreground, highlight] {
            animation.update(layer, key: "opacity", value: Float(progress))
        }
        for layer in [content, contentMask] {
            animation.frame(layer, bounds)
            layer.contentsScale = scale
        }
        for layer in [background, foreground] {
            animation.frame(layer, fieldBounds, boundsOrigin: fieldBounds.origin)
            layer.contentsScale = scale
        }
        for field in [backdropField, backgroundField, contentField, foregroundField, highlight] {
            animation.frame(field, fieldBounds, boundsOrigin: fieldBounds.origin)
            field.contentsScale = scale
            if let shape = field.sublayers?.first {
                animation.frame(shape, bounds)
                animation.update(shape, key: "cornerRadius", value: radius)
                shape.contentsScale = scale
            }
        }
        for layer in [backdrop, background, foreground] { layer.setValue(scale, forKey: "scale") }
        animation.update(contentMask, key: "path", value: CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        animation.update(backdrop, key: "filters.lensBackdrop.inputAmount", value: 9 * progress)
        animation.update(backdropField, key: "effect.height", value: canvasSize.height * 0.75)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionAmount", value: -0.3 * radius)
        animation.update(background, key: "filters.lensBackground.inputInnerRefractionHeight", value: 0.2 * radius)
        animation.update(background, key: "filters.lensBackground.inputShadowAmount", value: 0.5 * radius)
        animation.update(content, key: "filters.lensContent.inputAmount", value: -0.4 * radius * progress)
        animation.update(contentField, key: "effect.height", value: 0.32 * radius)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationAmount", value: frame.height / 19)
        animation.update(foreground, key: "filters.lensForeground.inputAberrationOffset", value: radius / 0.9)
        animation.update(foreground, key: "filters.lensForeground.inputEdgeStart", value: -0.4 * radius)
        updatePortals(sources: sources, frame: frame, progress: progress, scale: scale, animation: animation)
    }

    private func updatePortals(sources: [LoomLensSource], frame: CGRect, progress: CGFloat, scale: CGFloat, animation: LoomLensAnimation) {
        let identifiers = Set(sources.map { ObjectIdentifier($0.layer) })
        for identifier in Array(portals.keys) where !identifiers.contains(identifier) {
            portals.removeValue(forKey: identifier)?.remove()
            unlensedPortals.removeValue(forKey: identifier)?.remove()
        }
        for (index, source) in sources.enumerated() {
            let identifier = ObjectIdentifier(source.layer)
            let portal: LoomLensPortal
            if let existing = portals[identifier] {
                portal = existing
            } else {
                portal = LoomLensPortal(source: source.layer, runtime: runtime)
                portals[identifier] = portal
                unlensedPortals[identifier] = LoomLensPortal(source: source.layer, runtime: runtime)
            }
            if content.sublayers?.indices.contains(index + 1) != true || content.sublayers?[index + 1] !== portal.layer {
                content.insertSublayer(portal.layer, at: UInt32(index + 1))
            }
            portal.layer.contentsScale = scale
            if let original = unlensedPortals[identifier] {
                if unlensedContent.sublayers?.indices.contains(index) != true || unlensedContent.sublayers?[index] !== original.layer {
                    unlensedContent.insertSublayer(original.layer, at: UInt32(index))
                }
                original.layer.frame = source.frame
                original.layer.bounds = source.bounds
                original.layer.contentsScale = scale
            }
            let magnification = 1 + 0.1 * progress
            let position = CGPoint(x: source.magnificationCenter.x + (source.frame.midX - source.magnificationCenter.x) * magnification - frame.minX, y: source.magnificationCenter.y + (source.frame.midY - source.magnificationCenter.y) * magnification - frame.minY)
            animation.update(portal.layer, key: "bounds", value: NSValue(rect: source.bounds))
            animation.update(portal.layer, key: "position", value: NSValue(point: position))
            animation.update(portal.layer, key: "transform", value: NSValue(caTransform3D: CATransform3DMakeScale(magnification, magnification, 1)))
        }
    }

    func remove() {
        for portal in Array(portals.values) + Array(unlensedPortals.values) { portal.remove() }
        portals.removeAll()
        unlensedPortals.removeAll()
        backdrop.removeFromSuperlayer()
        unlensedContent.removeFromSuperlayer()
        surface.removeFromSuperlayer()
    }
}

final class LoomLensLayers {
    private struct State: Equatable {
        let frame: CGRect
        let progress: CGFloat
        let size: CGSize
        let scale: CGFloat
        let restingTint: CGColor?
        let sources: [CGRect]
    }

    let root = LoomLensLayers.plain()
    let content = LoomLensLayers.plain()
    private let backdropHost = LoomLensLayers.plain()
    private let contentClip = LoomLensLayers.plain()
    private let unlensed = LoomLensLayers.plain()
    private let surfaceHost = LoomLensLayers.plain()
    private let contentMask = CAShapeLayer()
    private let runtime: LoomLensRuntime
    private var state: State?
    private(set) var surface: LoomLensSurface?
    private var restingBackdrop: LoomLensRestingBackdrop?
    private var cleanup: DispatchWorkItem?
    private var generation = 0

    static func plain() -> CALayer {
        let l = CALayer()
        l.anchorPoint = .zero
        l.masksToBounds = false
        l.delegate = LoomActionlessDelegate.shared
        return l
    }

    init(runtime: LoomLensRuntime) {
        self.runtime = runtime
        for l in [backdropHost, contentClip, unlensed, surfaceHost] { root.addSublayer(l) }
        contentClip.addSublayer(content)
        contentMask.anchorPoint = .zero
        contentMask.fillRule = .evenOdd
        contentMask.fillColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    }

    deinit {
        cleanup?.cancel()
        surface?.remove()
    }

    var hasSurface: Bool { surface != nil }
    var currentFrame: CGRect? { state?.frame }
    var currentProgress: CGFloat? { state?.progress }

    func layoutHost(_ bounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        content.frame = bounds
        contentClip.frame = bounds
        CATransaction.commit()
    }

    func update(lensFrame: CGRect, progress rawProgress: CGFloat, backingScale: CGFloat, animation: LoomLensAnimation, restingBlurRadius: CGFloat, restingTint: CGColor?, sources: [LoomLensSource]) {
        guard lensFrame.width.isFinite, lensFrame.height.isFinite, lensFrame.minX.isFinite, lensFrame.minY.isFinite, rawProgress.isFinite, backingScale.isFinite else {
            reset()
            return
        }
        let bounds = root.bounds
        let next = State(frame: lensFrame, progress: min(1, max(0, rawProgress)), size: bounds.size, scale: max(1, backingScale), restingTint: restingTint, sources: sources.map { $0.frame })
        guard next != state else { return }
        let previous = state
        state = next
        generation += 1
        cleanup?.cancel()
        cleanup = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [contentClip, unlensed] { l.frame = bounds }
        let renderBounds = bounds.union(next.frame).insetBy(dx: -LoomLensSurface.renderOutset, dy: -LoomLensSurface.renderOutset)
        for l in [backdropHost, surfaceHost] {
            l.frame = renderBounds
            l.bounds = renderBounds
        }
        content.frame = bounds
        contentMask.frame = bounds
        contentMask.contentsScale = next.scale
        if restingBlurRadius > 0, next.frame.width > 0, next.frame.height > 0 {
            if restingBackdrop == nil, let backdrop = LoomLensRestingBackdrop(runtime: runtime) {
                restingBackdrop = backdrop
                backdropHost.insertSublayer(backdrop.layer, at: 0)
                let initial = previous ?? next
                backdrop.update(frame: initial.frame, opacity: 1 - initial.progress, blurRadius: restingBlurRadius, tintColor: restingTint, scale: next.scale, animation: .immediate)
            }
            restingBackdrop?.update(frame: next.frame, opacity: 1 - next.progress, blurRadius: restingBlurRadius, tintColor: restingTint, scale: next.scale, animation: animation)
        } else {
            restingBackdrop?.remove()
            restingBackdrop = nil
        }
        if next.progress > 0, surface == nil, next.frame.width > 0, next.frame.height > 0, let surface = LoomLensSurface(runtime: runtime) {
            self.surface = surface
            backdropHost.addSublayer(surface.backdrop)
            unlensed.addSublayer(surface.unlensedContent)
            surfaceHost.addSublayer(surface.surface)
            let initialFrame = previous?.frame ?? next.frame
            surface.update(frame: initialFrame, progress: 0, canvasSize: next.size, sources: sources, scale: next.scale, animation: .immediate)
            contentMask.path = maskPath(frame: initialFrame)
            surface.unlensedContent.mask = contentMask
        }
        if let surface {
            surface.update(frame: next.frame, progress: next.progress, canvasSize: next.size, sources: sources, scale: next.scale, animation: animation)
            animation.update(contentMask, key: "path", value: maskPath(frame: next.frame))
        }
        CATransaction.commit()
        if next.progress == 0 {
            if animation.duration > 0, surface != nil {
                let generation = self.generation
                let cleanup = DispatchWorkItem { [weak self] in
                    guard let self, self.generation == generation, self.state?.progress == 0 else { return }
                    self.removeSurface()
                }
                self.cleanup = cleanup
                DispatchQueue.main.asyncAfter(deadline: .now() + animation.duration, execute: cleanup)
            } else {
                removeSurface()
            }
        }
    }

    private func maskPath(frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addRect(root.bounds.union(frame).insetBy(dx: -128, dy: -128))
        path.addRoundedRect(in: frame, cornerWidth: frame.height / 2, cornerHeight: frame.height / 2)
        return path
    }

    func reset() {
        cleanup?.cancel()
        cleanup = nil
        generation += 1
        state = nil
        removeSurface()
        restingBackdrop?.remove()
        restingBackdrop = nil
    }

    private func removeSurface() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentMask.removeAllAnimations()
        surface?.remove()
        surface = nil
        cleanup = nil
        CATransaction.commit()
    }
}
