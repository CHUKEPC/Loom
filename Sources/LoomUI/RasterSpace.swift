import AppKit
import LoomCore

enum LoomRasterSpace {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let lock = NSLock()
    private static var known: [CGColorSpace] = [sRGB]

    static func canonical(_ space: CGColorSpace?) -> CGColorSpace {
        guard let space = space, space.model == .rgb else { return sRGB }
        lock.lock()
        defer { lock.unlock() }
        if let hit = known.first(where: { $0 === space }) ?? known.first(where: { $0 == space }) { return hit }
        if known.count >= 16 { known.removeLast() }
        known.append(space)
        return space
    }

    static func of(_ window: NSWindow?) -> CGColorSpace {
        guard let window else { return sRGB }
        return canonical(window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace)
    }

    static func context(width: Int, height: Int, space: CGColorSpace = sRGB) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(width), space: space, bitmapInfo: LoomBitmap.bgra)
    }

    static func isChromatic(_ color: CGColor) -> Bool {
        guard let c = color.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return false }
        return (max(c[0], c[1], c[2]) - min(c[0], c[1], c[2])) * 255 > 24
    }

    static func isChromatic(_ image: CGImage) -> Bool {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w * h <= 1 << 20 else { return false }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return false }
        var i = 0
        while i < data.count {
            let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
            if max(r, g, b) - min(r, g, b) > 24 { return true }
            i += 4
        }
        return false
    }

    static func drawn(_ image: CGImage, space: CGColorSpace) -> CGImage {
        guard isChromatic(image), let bitmap = LoomBitmap(width: image.width, height: image.height, space: space, bitsPerComponent: 16, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { return image }
        bitmap.context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bitmap.makeImage() ?? image
    }
}

final class LoomGroupMask: CALayer {
    override init() {
        super.init()
        backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }
}

extension LoomRasterSpace {
    static let group = Value.string("row")

    static let thumb = Value.string("thumb")

    static func inRowGroup(_ e: Element) -> Bool {
        guard e.style.mask == thumb else { return false }
        var p = e.parent
        var depth = 0
        while let x = p, depth < 6 {
            if x.style.mask == group { return true }
            p = x.parent
            depth += 1
        }
        return false
    }

    static func isDeep(_ contents: Any?) -> Bool {
        guard let c = contents, CFGetTypeID(c as CFTypeRef) == CGImage.typeID else { return false }
        return (c as! CGImage).bitsPerComponent > 8
    }

    static func holdsDeepRaster(_ layer: CALayer, depth: Int = 0) -> Bool {
        if layer is ImageLayer, isDeep(layer.contents) { return true }
        guard depth < 6 else { return false }
        for s in layer.sublayers ?? [] where holdsDeepRaster(s, depth: depth + 1) { return true }
        return false
    }
}

final class LoomGroupBand: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}
