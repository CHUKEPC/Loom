import AppKit
import LoomCore

public enum LoomWallpaperMode: Equatable {
    case color(CGColor)
    case gradient([CGColor], rotation: CGFloat)
    case pattern(CGImage, size: CGSize, colors: [CGColor], intensity: CGFloat, rotation: CGFloat)

    public static func == (a: LoomWallpaperMode, b: LoomWallpaperMode) -> Bool {
        switch (a, b) {
        case let (.color(x), .color(y)): return x == y
        case let (.gradient(x, r1), .gradient(y, r2)): return x == y && r1 == r2
        case let (.pattern(i1, s1, c1, n1, r1), .pattern(i2, s2, c2, n2, r2)): return i1 === i2 && s1 == s2 && c1 == c2 && n1 == n2 && r1 == r2
        default: return false
        }
    }
}

public struct LoomTheme {
    public var colors: [String: CGColor] {
        didSet { identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark) }
    }
    public var fontSizes: [String: (CGFloat, String)] {
        didSet { identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark) }
    }
    public var nativeFonts: [String: NSFont] = [:] {
        didSet { identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark) }
    }
    public var isDark: Bool {
        didSet { identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark) }
    }
    public private(set) var identity: Int
    public var symbolsOnly = false
    public var images: ((String) -> CGImage?)?
    public var imageScale: CGFloat? = nil
    public var prefetchImages: (([String]) -> Void)?
    public var wallpaper: LoomWallpaperMode?
    public var wallpaperPhase = 0
    public var wallpaperProvider: (() -> (mode: LoomWallpaperMode?, phase: Int))?
    public var hostTextContentFilter: LoomHostTextContentFilter?

    public init(colors: [String: CGColor], fontSizes: [String: (CGFloat, String)]? = nil, isDark: Bool, images: ((String) -> CGImage?)? = nil) {
        self.colors = colors
        self.fontSizes = fontSizes ?? LoomTheme.baseFonts
        self.isDark = isDark
        self.images = images
        self.identity = LoomTheme.identity(colors, self.fontSizes, [:], isDark)
    }

    static func identity(_ colors: [String: CGColor], _ fonts: [String: (CGFloat, String)], _ nativeFonts: [String: NSFont], _ dark: Bool) -> Int {
        var colorHash = 0
        for (k, c) in colors {
            var h = Hasher()
            h.combine(k)
            h.combine(c.numberOfComponents)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in fonts {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(nativeFonts)
        h.combine(dark)
        return h.finalize()
    }

    public func samePalette(_ other: LoomTheme) -> Bool {
        identity == other.identity && symbolsOnly == other.symbolsOnly && isDark == other.isDark && imageScale == other.imageScale && colors == other.colors && sameFonts(other)
    }

    func resolvedImageScale(fallback: CGFloat) -> CGFloat {
        max(1, imageScale ?? fallback)
    }

    public func sameFonts(_ other: LoomTheme) -> Bool {
        nativeFonts == other.nativeFonts && fontSizes.count == other.fontSizes.count && fontSizes.allSatisfy { k, v in other.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }
    }

    public static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor.loomSRGB(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    static let baseFonts: [String: (CGFloat, String)] = [
        "largeTitle": (26, "bold"), "title": (20, "semibold"), "title2": (17, "semibold"), "headline": (15, "semibold"),
        "body": (13, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"), "caption": (11, "regular"), "footnote": (10, "regular"),
    ]

    public static let light = LoomTheme(colors: [
        "text": rgb(0x000000), "secondary": rgb(0x8e8e93), "muted": rgb(0x6e6e73), "accent": rgb(0x2481cc), "accentText": rgb(0xffffff),
        "background": rgb(0xffffff), "groupedBackground": rgb(0xf4f4f5), "surface": rgb(0xf4f4f5), "card": rgb(0xffffff), "separator": rgb(0xe3e3e8),
        "red": rgb(0xff3b30), "green": rgb(0x34c759), "orange": rgb(0xff9500), "blue": rgb(0x007aff), "yellow": rgb(0xffcc00),
        "purple": rgb(0xaf52de), "pink": rgb(0xff2d55), "gray": rgb(0x8e8e93), "teal": rgb(0x30b0c7), "indigo": rgb(0x5856d6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0xe5e5ea), "overlay": rgb(0x000000, 0.4),
    ], fontSizes: baseFonts, isDark: false)

    public static let dark = LoomTheme(colors: [
        "text": rgb(0xffffff), "secondary": rgb(0x8e8e93), "muted": rgb(0x98989d), "accent": rgb(0x3e88f7), "accentText": rgb(0xffffff),
        "background": rgb(0x1c1c1e), "groupedBackground": rgb(0x1c1c1e), "surface": rgb(0x2c2c2e), "card": rgb(0x242426), "separator": rgb(0x3a3a3c),
        "red": rgb(0xff453a), "green": rgb(0x30d158), "orange": rgb(0xff9f0a), "blue": rgb(0x0a84ff), "yellow": rgb(0xffd60a),
        "purple": rgb(0xbf5af2), "pink": rgb(0xff375f), "gray": rgb(0x8e8e93), "teal": rgb(0x40c8e0), "indigo": rgb(0x5e5ce6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0x3a3a3c), "overlay": rgb(0x000000, 0.6),
    ], fontSizes: baseFonts, isDark: true)

    public func color(_ ref: ColorRef?, default d: String) -> CGColor {
        guard let ref = ref else { return colors[d] ?? LoomTheme.rgb(0) }
        return resolve(ref) ?? colors[d] ?? LoomTheme.rgb(0)
    }

    public func colorOrNil(_ ref: ColorRef?) -> CGColor? {
        guard let ref = ref else { return nil }
        return resolve(ref)
    }

    func resolve(_ ref: ColorRef) -> CGColor? {
        switch ref {
        case let .token(t): return colors[t] ?? shade(t)
        case let .rgba(v): return LoomTheme.rgb(v >> 8, CGFloat(v & 0xff) / 255)
        case let .themed(light, dark): return resolve(isDark ? dark : light)
        case let .alpha(base, o):
            guard let c = resolve(base) else { return nil }
            return c.copy(alpha: c.alpha * CGFloat(o)) ?? c
        }
    }

    func shade(_ token: String) -> CGColor? {
        let amount: CGFloat
        let base: Substring
        if token.hasSuffix(".darker") {
            amount = 0.85
            base = token.dropLast(7)
        } else if token.hasSuffix(".lighter") {
            amount = 1.15
            base = token.dropLast(8)
        } else {
            return nil
        }
        guard let c = colors[String(base)] else { return nil }
        let key = LoomTheme.ShadeKey(color: c, amount: amount)
        if let cached = LoomTheme.shades[key] { return cached }
        let made = LoomTheme.brightness(c, amount)
        if LoomTheme.shades.count > 64 { LoomTheme.shades.removeAll() }
        LoomTheme.shades[key] = made
        return made
    }

    struct ShadeKey: Hashable {
        let color: CGColor
        let amount: CGFloat
    }

    static var shades: [ShadeKey: CGColor] = [:]

    static func brightness(_ c: CGColor, _ amount: CGFloat) -> CGColor? {
        guard let color = NSColor(cgColor: c)?.usingColorSpace(.deviceRGB) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(hue: hue, saturation: saturation, brightness: brightness * amount, alpha: alpha).cgColor
    }

    static func weight(_ name: String) -> NSFont.Weight {
        switch name {
        case "ultraLight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .regular
        }
    }

    public mutating func setNativeRichTruncationInk(_ ink: CGColor, for style: String) {
        colors[Self.nativeRichTruncationKey(style)] = ink
    }

    func nativeRichTruncationInk(_ style: String) -> ColorRef? {
        let key = Self.nativeRichTruncationKey(style)
        return colors[key].map { _ in .token(key) }
    }

    private static func nativeRichTruncationKey(_ style: String) -> String {
        "nativeRichTruncation." + style
    }

    func nativeFont(_ spec: FontSpec) -> NSFont? {
        guard let style = spec.style, spec.digits != true, spec.monospaced != true, spec.designName == nil else { return nil }
        let variant = spec.weight.flatMap { nativeFonts["\(style).\($0)"] }
        if let variant, spec.size.map({ $0 == variant.pointSize }) ?? true { return variant }
        guard let font = nativeFonts[style], spec.size.map({ $0 == font.pointSize }) ?? true else { return nil }
        return font
    }

    public func font(_ spec: FontSpec) -> NSFont {
        if let nativeFont = nativeFont(spec) { return nativeFont }
        let base = fontSizes[spec.style ?? "body"] ?? fontSizes["body"]!
        let size = max(1, min(200, spec.size ?? base.0))
        let weight = LoomTheme.weight(spec.weight ?? base.1)
        let font: NSFont
        if spec.digits == true {
            font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        } else if spec.monospaced == true {
            if #available(macOS 10.15, *) { font = NSFont.monospacedSystemFont(ofSize: size, weight: weight) } else { font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) }
        } else {
            font = NSFont.systemFont(ofSize: size, weight: weight)
        }
        guard let name = spec.designName else { return font }
        return LoomTheme.font(font, design: name, size: size)
    }

    static func font(_ font: NSFont, design: String, size: CGFloat) -> NSFont {
        guard #available(macOS 10.15, *) else { return font }
        let system: NSFontDescriptor.SystemDesign
        switch design {
        case "rounded": system = .rounded
        case "serif": system = .serif
        default: system = .monospaced
        }
        guard let descriptor = font.fontDescriptor.withDesign(system), let designed = NSFont(descriptor: descriptor, size: size) else { return font }
        return designed
    }
}

public struct LoomUIContext {
    #if DEBUG
    public struct LiveAppearance {
        let theme: (LoomTheme) -> LoomTheme
        let observe: (@escaping () -> Void) -> LoomLiveRevisions.Subscription

        public init(theme: @escaping (LoomTheme) -> LoomTheme,
                    observe: @escaping (@escaping () -> Void) -> LoomLiveRevisions.Subscription) {
            self.theme = theme
            self.observe = observe
        }
    }

    public var liveAppearance: LiveAppearance?
    #endif
    public var theme: LoomTheme
    public var localize: (String) -> String
    public var locale: Locale?
    public var timeZone: TimeZone?
    public var nativeControls: Set<NodeKind>
    public var makeNativeControl: LoomNativeControlFactory?
    public var measureNativeControl: LoomNativeControlMeasure?
    public var previewNativeControl: LoomNativeControlPreview?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?
    public var usesFrameTimers = false
    public var maximumElements = LoomRuntimeLimits.elements
    public var virtualizesLists = true
    public var libraries: LoomLibraries = .standard
    public var format: ((String, [Value]) -> String?)?
    public var textMenu: LoomTextMenuPresenter?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?

    public init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], makeNativeControl: LoomNativeControlFactory? = nil, measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.theme = theme
        self.localize = localize
        self.nativeControls = nativeControls
        self.makeNativeControl = makeNativeControl
        self.measureNativeControl = measureNativeControl
    }
}

final class ContextEnvironment: LoomEnvironment {
    let localize: (String) -> String
    let locale: Locale?
    let timeZone: TimeZone?
    var loomLocale: Locale { locale ?? .current }
    var loomTimeZone: TimeZone { timeZone ?? .current }
    let format: ((String, [Value]) -> String?)?
    init(_ context: LoomUIContext) {
        self.localize = context.localize
        self.locale = context.locale
        self.timeZone = context.timeZone
        self.format = context.format
    }
    func localized(_ key: String) -> String { localize(key) }
    func formatted(_ key: String, _ args: [Value]) -> String? { format?(key, args) }
}
