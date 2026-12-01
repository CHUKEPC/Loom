import AppKit
import LoomCore

extension ImageLayer {
    func sourceRasterSpace(_ e: Element, _ source: LoomImageSource) -> CGColorSpace? {
        guard rasterSpace !== LoomRasterSpace.sRGB, LoomRasterSpace.inRowGroup(e), source.drawsRowThumbInWindowSpace(e.style.image) else { return nil }
        return rasterSpace
    }

    static func rasterTag(_ space: CGColorSpace) -> String {
        "|space\(UInt(bitPattern: ObjectIdentifier(space).hashValue))"
    }
}
