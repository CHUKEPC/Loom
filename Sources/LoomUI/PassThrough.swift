import AppKit
import LoomCore

extension LoomView {
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        guard passesThroughUnpainted, view === self else { return view }
        return takesClick(at: convert(point, from: superview)) ? self : nil
    }

    public func takesClick(at p: CGPoint) -> Bool {
        if let background = content.backgroundColor, background.alpha > 0 { return true }
        return hit(runtime.root, p, stopsClick) != nil
    }

    private func stopsClick(_ e: Element) -> Bool {
        let s = e.style
        guard s.opacity > 0 else { return false }
        var ancestor: Element? = e
        while let current = ancestor {
            if current.style.hitThrough { return false }
            ancestor = current.parent
        }
        if isInteractive(e) || s.onDrag != nil || s.onPress != nil || s.onScroll != nil || s.onMagnify != nil || s.onRotate != nil || s.onDoubleTap != nil || s.onMenu != nil || s.onDrop != nil || s.onDropHover != nil { return true }
        if e.kind.isScroll || e.kind == .list || e.kind == .hlist { return true }
        if e.kind == .media { return false }
        return Renderer.paintsItself(e)
    }
}
