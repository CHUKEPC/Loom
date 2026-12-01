import CoreGraphics
@testable import LoomCore

final class FixedMeasurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let w = CGFloat(element.style.text.count * 7)
        if maxWidth.isFinite, w > maxWidth, maxWidth > 0 {
            let lines = (w / maxWidth).rounded(.up)
            return CGSize(width: maxWidth, height: 16 * lines)
        }
        return CGSize(width: w, height: 16)
    }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
}
