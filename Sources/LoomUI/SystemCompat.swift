import AppKit
import Metal

public extension CALayer {
    var loomContinuousCorners: Bool {
        get {
            if #available(macOS 10.15, *) { return cornerCurve == .continuous }
            return false
        }
        set {
            if #available(macOS 10.15, *) { cornerCurve = newValue ? .continuous : .circular }
        }
    }

    func loomCopyCornerCurve(from other: CALayer) {
        if #available(macOS 10.15, *) { cornerCurve = other.cornerCurve }
    }
}

public extension CGColor {
    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> CGColor {
        if #available(macOS 10.15, *) { return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let color = CGColor(colorSpace: space, components: [red, green, blue, alpha]) {
            return color
        }
        return CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public extension NSAppearance {
    static func loom(dark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) { return NSAppearance(named: dark ? .darkAqua : .aqua) }
        return NSAppearance(named: dark ? .vibrantDark : .aqua)
    }

    var loomIsDark: Bool {
        if #available(macOS 10.14, *) { return bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        return name == .vibrantDark
    }
}

public extension NSFont {
    static func loomMonospaced(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if #available(macOS 10.15, *) { return monospacedSystemFont(ofSize: size, weight: weight) }
        return NSFont(name: weight.rawValue >= NSFont.Weight.semibold.rawValue ? "Menlo-Bold" : "Menlo-Regular", size: size) ?? userFixedPitchFont(ofSize: size) ?? systemFont(ofSize: size, weight: weight)
    }

    func loomRounded(size: CGFloat) -> NSFont? {
        if #available(macOS 10.15, *), let descriptor = fontDescriptor.withDesign(.rounded) { return NSFont(descriptor: descriptor, size: size) }
        return nil
    }
}

public extension NSColor {
    static var loomSeparator: NSColor {
        if #available(macOS 10.14, *) { return separatorColor }
        return gridColor
    }

    static var loomIndigo: NSColor {
        if #available(macOS 10.15, *) { return systemIndigo }
        return NSColor(srgbRed: 88 / 255, green: 86 / 255, blue: 214 / 255, alpha: 1)
    }

    static var loomAccent: NSColor {
        if #available(macOS 10.14, *) { return controlAccentColor }
        return selectedControlColor
    }
}

public extension MTLDevice {
    var loomUnifiedMemory: Bool {
        if #available(macOS 10.15, *) { return hasUnifiedMemory }
        return false
    }
}

public extension ProcessInfo {
    var loomLowPowerMode: Bool {
        if #available(macOS 12.0, *) { return isLowPowerModeEnabled }
        return false
    }
}

public extension NSScreen {
    var loomMaximumFramesPerSecond: Int {
        if #available(macOS 12.0, *) { return maximumFramesPerSecond }
        return 60
    }
}
