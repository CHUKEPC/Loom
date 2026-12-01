import AppKit
import CoreText

final class LoomRevealMask: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }

    static func discrete(_ a: CAAnimation) -> CAAnimation {
        if let k = a as? CAKeyframeAnimation {
            k.calculationMode = .discrete
            k.timingFunctions = nil
            k.keyTimes = nil
        } else if let group = a as? CAAnimationGroup {
            group.animations?.forEach { _ = discrete($0) }
        }
        return a
    }
}

extension TextBox {
    func revealPath(_ count: Int, origin o: CGPoint, bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard count > 0, !lines.isEmpty else { return path }
        var top: CGFloat = 0
        for i in 0..<lines.count {
            let range = lineRange(i)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[i], &ascent, &descent, &leading)
            let bottom = i == lines.count - 1 ? max(bounds.height, top) : o.y + origins[i].y + descent + max(2, leading)
            let height = max(0, bottom - top)
            if count >= range.location + range.length {
                path.addRect(CGRect(x: 0, y: top, width: bounds.width, height: height))
            } else {
                if count > range.location {
                    let x = o.x + origins[i].x + CTLineGetOffsetForStringIndex(lines[i], count, nil)
                    path.addRect(CGRect(x: 0, y: top, width: max(0, x), height: height))
                }
                break
            }
            top = bottom
        }
        return path
    }
}
