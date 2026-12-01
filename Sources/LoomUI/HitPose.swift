import AppKit
import LoomCore

extension LoomView {
    static let hitPosed: UInt8 = 1
    static let hitEscapes: UInt8 = 2
    static let hitMovedChild: UInt8 = 4
    static let hitPosedBelow: UInt8 = 8

    static func poseCenter(_ e: Element) -> CGPoint {
        var box = e.frame
        switch e.kind {
        case .divider, .image, .spinner, .svg, .media, .segments: box = box.inset(by: e.style.padding)
        default: break
        }
        let anchor = Renderer.anchorPoint(e)
        return CGPoint(x: box.minX + box.width * anchor.x, y: box.minY + box.height * anchor.y)
    }

    @inline(__always) static func isTranslation(_ t: CATransform3D) -> Bool {
        t.m11 == 1 && t.m12 == 0 && t.m21 == 0 && t.m22 == 1 && t.m14 == 0 && t.m24 == 0 && t.m44 == 1
    }

    static func unpose(_ e: Element, _ p: CGPoint) -> CGPoint? {
        guard let t = Renderer.localTransform(e, e.style, pose: true) else { return p }
        if isTranslation(t) { return CGPoint(x: p.x - t.m41, y: p.y - t.m42) }
        return unposed(p, t, about: poseCenter(e))
    }

    static func unposed(_ p: CGPoint, _ t: CATransform3D, about c: CGPoint) -> CGPoint? {
        if t.m14 == 0 && t.m24 == 0 && t.m44 == 1 {
            let det = t.m11 * t.m22 - t.m12 * t.m21
            guard det != 0, det.isFinite else { return nil }
            let vx = p.x - c.x - t.m41, vy = p.y - c.y - t.m42
            let q = CGPoint(x: c.x + (vx * t.m22 - vy * t.m21) / det, y: c.y + (vy * t.m11 - vx * t.m12) / det)
            return q.x.isFinite && q.y.isFinite ? q : nil
        }
        let q = untransform(p, t, CGRect(origin: c, size: .zero))
        return q.x == -CGFloat.greatestFiniteMagnitude ? nil : q
    }

    static func pose(_ e: Element) -> CGAffineTransform? {
        guard e.hitFlags & hitPosed != 0, let t = Renderer.localTransform(e, e.style, pose: true) else { return nil }
        if isTranslation(t) { return CGAffineTransform(translationX: t.m41, y: t.m42) }
        let c = poseCenter(e)
        let m = CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.m41, ty: t.m42)
        return CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(m).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    }

    static func notePose(_ e: Element, _ posed: Bool) {
        if posed {
            if e.hitFlags & hitPosed == 0 {
                e.hitFlags |= hitPosed
                markParent(e)
                var x: Element? = e
                while let a = x, a.hitFlags & hitPosedBelow == 0 {
                    a.hitFlags |= hitPosedBelow
                    x = a.parent
                }
            }
            noteEscape(e)
        } else if e.hitFlags & hitPosed != 0 {
            e.hitFlags &= ~hitPosed
        }
    }

    static func noteEscape(_ e: Element) {
        guard let t = pose(e) else { return }
        var r = e.frame.applying(t)
        guard !r.isEmpty else { return }
        var x = e.parent
        while let a = x {
            x = a.parent
            if a.kind.isTransparent { continue }
            if CGRect(origin: .zero, size: a.frame.size).contains(r) || a.kind.isScroll || a.style.clip { return }
            if a.hitFlags & hitEscapes == 0 {
                a.hitFlags |= hitEscapes
                markParent(a)
            }
            r = r.offsetBy(dx: a.frame.minX, dy: a.frame.minY)
            if let t = pose(a) { r = r.applying(t) }
        }
    }

    static func markParent(_ e: Element) {
        var x = e.parent
        while let a = x {
            if !a.kind.isTransparent {
                a.hitFlags |= hitMovedChild
                return
            }
            x = a.parent
        }
    }

    @inline(__always) static func escapesFrame(_ e: Element) -> Bool {
        e.hitFlags & hitEscapes != 0 && !e.kind.isScroll && !e.style.clip
    }

    func drawnFrameInRoot(_ e: Element) -> CGRect {
        var r = e.frame
        if let t = LoomView.pose(e) { r = r.applying(t) }
        var child = e
        var p = e.parent
        while let x = p {
            if let pin = x.pinnedRow, pin.row === child { r.origin.y += pin.dy }
            child = x
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
                if let t = LoomView.pose(x) { r = r.applying(t) }
            }
            p = x.parent
        }
        return r
    }

    func unposedFrameInRoot(_ e: Element) -> CGRect {
        var r = e.kind == .media ? e.frame.inset(by: e.style.padding) : e.frame
        var child = e
        var p = e.parent
        while let x = p {
            if let pin = x.pinnedRow, pin.row === child { r.origin.y += pin.dy }
            child = x
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
            }
            p = x.parent
        }
        return r
    }

    func drawnPoint(_ p: CGPoint, in e: Element) -> CGPoint? {
        var q = p
        if let parent = e.parent {
            guard let c = drawnContentPoint(p, in: parent) else { return nil }
            q = c
        }
        if e.kind.isTransparent { return q }
        if e.hitFlags & LoomView.hitPosed != 0 {
            guard let u = LoomView.unpose(e, q) else { return nil }
            q = u
        }
        return CGPoint(x: q.x - e.frame.minX, y: q.y - e.frame.minY)
    }

    private func drawnContentPoint(_ p: CGPoint, in e: Element) -> CGPoint? {
        guard var q = drawnPoint(p, in: e) else { return nil }
        if e.kind.isScroll {
            q.x += e.scrollOffset.x
            q.y += e.scrollOffset.y
        }
        return q
    }

    func drawnContains(_ e: Element, _ p: CGPoint) -> Bool {
        guard let q = drawnPoint(p, in: e) else { return false }
        return CGRect(origin: .zero, size: e.frame.size).contains(q)
    }
}
