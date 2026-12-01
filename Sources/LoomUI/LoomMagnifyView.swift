import AppKit

public final class LoomMagnifyView: NSView {
    public private(set) var magnify: CGFloat = 1
    public var maxMagnify: CGFloat = 8
    public var minMagnify: CGFloat = 1
    public private(set) var contentView: NSView
    public var onMagnify: ((CGFloat) -> Void)?
    public var onSmartSize: ((NSSize) -> Void)?

    private var moveStart: NSPoint = .zero
    private var moveContentStart: NSPoint = .zero
    private var pendingMagnify: DispatchWorkItem?
    private var pendingSmart: DispatchWorkItem?
    private var lastMagnify: CGFloat = 1
    private var lastSmart: NSSize?

    public var contentSize: NSSize {
        didSet {
            if abs(oldValue.width - contentSize.width) > 1 || abs(oldValue.height - contentSize.height) > 1 {
                contentView.frame = focus(magnifiedSize)
            }
        }
    }

    public init(_ contentView: NSView, contentSize: NSSize) {
        self.contentView = contentView
        self.contentSize = contentSize
        contentView.setFrameSize(contentSize)
        contentView.wantsLayer = true
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .clear
        contentView.layer?.backgroundColor = .clear
        addSubview(contentView)
        lastSmart = contentSize
    }

    required init?(coder: NSCoder) { fatalError() }

    public var contentFrame: NSRect {
        let f = contentView.frame
        return NSRect(x: f.minX / magnify, y: f.minY / magnify, width: f.width / magnify, height: f.height / magnify)
    }

    public var mouseInContent: Bool {
        guard let window = window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private var magnifiedSize: NSSize {
        let s = scale
        return NSSize(width: loomFloorPixels(contentSize.width * magnify, scale: s), height: loomFloorPixels(contentSize.height * magnify, scale: s))
    }

    private func focus(_ size: NSSize) -> NSRect {
        NSRect(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2), width: size.width, height: size.height)
    }

    private func centered(_ size: NSSize) -> NSPoint {
        NSPoint(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2))
    }

    public func swapView(_ newView: NSView) {
        contentView.removeFromSuperview()
        newView.removeFromSuperview()
        contentView = newView
        addSubview(newView)
        resetMagnify()
    }

    public func resetMagnify() {
        magnify = 1
        contentView.setFrameSize(magnifiedSize)
        contentView.setFrameOrigin(centered(contentView.frame.size))
    }

    public func zoomIn() {
        add(magnify: 0.5, for: NSPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public func zoomOut() {
        add(magnify: -0.5, for: NSPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, animated: false)
    }

    public func updateLayout(size: NSSize, animated: Bool) {
        let target = NSRect(origin: centered(contentView.frame.size), size: contentView.frame.size)
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    public override func magnify(with event: NSEvent) {
        add(magnify: event.magnification, for: convert(event.locationInWindow, from: nil))
        if event.phase == .ended {
            reportSmart(magnifiedSize, after: 0.3)
            reportMagnify(after: 0.2)
        } else if event.phase == .began {
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }

    public override func smartMagnify(with event: NSEvent) {
        addSmart(for: convert(event.locationInWindow, from: nil))
        reportSmart(magnifiedSize, after: 0.2)
        reportMagnify(after: 0.2)
    }

    public func addSmart(for location: NSPoint) {
        var factor = min(max(floor(frame.width / magnifiedSize.width), floor(frame.height / magnifiedSize.height)), 2)
        if magnify > 1 { factor = 1 - magnify }
        add(magnify: factor, for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: NSPoint, animated: Bool = false) {
        magnify = min(max(minMagnify, magnify + delta), maxMagnify)
        let point = origin(for: location, from: contentView.frame)
        let size = magnifiedSize
        let target = NSRect(x: point.x, y: point.y, width: size.width, height: size.height)
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    private func origin(for location: NSPoint, from past: NSRect) -> NSPoint {
        let size = magnifiedSize
        let focused = centered(size)
        guard past.contains(location) else { return focused }
        var point = past.origin
        if size.width < frame.width {
            point.x = focused.x
        } else {
            point.x -= (size.width - past.width) * ((location.x - past.minX) / past.width)
            point = clamp(point, x: true, y: false)
        }
        if size.height < frame.height {
            point.y = focused.y
        } else {
            point.y -= (size.height - past.height) * ((location.y - past.minY) / past.height)
            point = clamp(point, x: false, y: true)
        }
        return point
    }

    private func clamp(_ point: NSPoint, x: Bool = true, y: Bool = true) -> NSPoint {
        var p = point
        let size = magnifiedSize
        let s = scale
        if x { p.x = loomFloorPixels(max(min(0, p.x), p.x + (frame.width - (p.x + size.width))), scale: s) }
        if y { p.y = loomFloorPixels(max(min(0, p.y), p.y + (frame.height - (p.y + size.height))), scale: s) }
        return p
    }

    public override func mouseDown(with event: NSEvent) {
        moveStart = convert(event.locationInWindow, from: nil)
        moveContentStart = contentView.frame.origin
    }

    public override func mouseUp(with event: NSEvent) {
        moveStart = .zero
        moveContentStart = .zero
        super.mouseUp(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        let size = magnifiedSize
        if moveStart.x == 0 || moveStart.y == 0 || (frame.width > size.width && frame.height > size.height) { return }
        let current = convert(event.locationInWindow, from: nil)
        let moved = clamp(NSPoint(x: moveContentStart.x + current.x - moveStart.x, y: moveContentStart.y + current.y - moveStart.y))
        var point = contentView.frame.origin
        if size.width > frame.width { point.x = moved.x }
        if size.height > frame.height { point.y = moved.y }
        contentView.setFrameOrigin(point)
    }

    public override func scrollWheel(with event: NSEvent) {
        if magnify == minMagnify { super.scrollWheel(with: event) }
        if event.type == .smartMagnify || event.type == .magnify { return }
        let start = contentView.frame.origin
        let size = magnifiedSize
        let moved = clamp(NSPoint(x: start.x + event.scrollingDeltaX, y: start.y - event.scrollingDeltaY))
        var point = start
        if event.scrollingDeltaX != 0 && size.width > frame.width { point.x = moved.x }
        if event.scrollingDeltaY != 0 && size.height > frame.height { point.y = moved.y }
        if point == start { return }
        contentView.setFrameOrigin(point)
    }

    private func reportMagnify(after delay: Double) {
        pendingMagnify?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingMagnify = nil
            guard self.magnify != self.lastMagnify else { return }
            self.lastMagnify = self.magnify
            self.onMagnify?(self.magnify)
        }
        pendingMagnify = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func reportSmart(_ size: NSSize, after delay: Double) {
        pendingSmart?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSmart = nil
            guard size != self.lastSmart else { return }
            self.lastSmart = size
            self.onSmartSize?(size)
        }
        pendingSmart = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingMagnify?.cancel()
            pendingMagnify = nil
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }
}
