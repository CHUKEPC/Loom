import AppKit
#if DEBUG
import LoomCore
#endif

public enum LoomSplitState: Int {
    case none = -1
    case single = 0
    case dual = 1
    case triple = 2
    case minimisize = 3
}

public enum LoomSplitSidebarSide: String {
    case leading
    case trailing

    public func isRight(in direction: NSUserInterfaceLayoutDirection) -> Bool {
        (self == .trailing) != (direction == .rightToLeft)
    }
}

public struct LoomSplitProportion: Equatable {
    public var min: CGFloat
    public var max: CGFloat

    public init(min: CGFloat, max: CGFloat) {
        self.min = min
        self.max = max
    }

    var accepts: Bool { min != 0 || max != 0 }
}

public protocol LoomSplitPane: AnyObject {
    var splitPaneView: NSView { get }
    var splitPaneIsLoaded: Bool { get }
    var splitPaneInsets: NSEdgeInsets { get }
    func splitPanePrepare(frame: NSRect)
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat)
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool)
    func splitPaneWillAppear(_ animated: Bool)
    func splitPaneDidAppear(_ animated: Bool)
    func splitPaneWillDisappear(_ animated: Bool)
    func splitPaneDidDisappear(_ animated: Bool)
    func splitPaneSetOverlayMode(_ overlay: Bool)
    func splitPaneDismissOverlay()
}

public extension LoomSplitPane {
    var splitPaneIsLoaded: Bool { true }
    var splitPaneInsets: NSEdgeInsets { NSEdgeInsets() }
    func splitPanePrepare(frame: NSRect) {}
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) {}
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
        splitPaneSetSlot(leading: leading, trailing: trailing)
    }
    func splitPaneWillAppear(_ animated: Bool) {}
    func splitPaneDidAppear(_ animated: Bool) {}
    func splitPaneWillDisappear(_ animated: Bool) {}
    func splitPaneDidDisappear(_ animated: Bool) {}
    func splitPaneSetOverlayMode(_ overlay: Bool) {}
    func splitPaneDismissOverlay() {}
}

public protocol LoomSplitTrailingOwner: AnyObject {
    var splitOwnerIsCovered: Bool { get }
    var splitOwnerNavigationMinY: CGFloat { get }
    func splitTrailingHost(reservedWidth: CGFloat?) -> NSView?
}

public protocol LoomSplitViewDelegate: AnyObject {
    func splitViewDidNeedSwapToLayout(state: LoomSplitState)
    func splitViewIsCanMinimisize() -> Bool
    func splitViewShouldResize(at point: NSPoint)
    func splitResizeCursor(at point: NSPoint) -> NSCursor?
    func splitViewDidEndResize()
}

public extension LoomSplitViewDelegate {
    func splitViewIsCanMinimisize() -> Bool { false }
    func splitViewShouldResize(at point: NSPoint) {}
    func splitResizeCursor(at point: NSPoint) -> NSCursor? { nil }
    func splitViewDidEndResize() {}
}

private struct LoomSplitBezier {
    let ax, bx, cx, ay, by, cy: Float

    init(_ p1x: Float, _ p1y: Float, _ p2x: Float, _ p2y: Float) {
        cx = 3 * p1x
        bx = 3 * (p2x - p1x) - cx
        ax = 1 - cx - bx
        cy = 3 * p1y
        by = 3 * (p2y - p1y) - cy
        ay = 1 - cy - by
    }

    func sampleX(_ t: Float) -> Float { ((ax * t + bx) * t + cx) * t }
    func sampleY(_ t: Float) -> Float { ((ay * t + by) * t + cy) * t }
    func derivativeX(_ t: Float) -> Float { (3 * ax * t + 2 * bx) * t + cx }

    func solveX(_ x: Float, _ epsilon: Float) -> Float {
        var t2 = x
        for _ in 0 ..< 8 {
            t2 = x
            let x2 = sampleX(t2) - x
            if abs(x2) < epsilon { return t2 }
            let d2 = derivativeX(t2)
            if abs(d2) < 1e-6 { break }
            t2 = t2 - x2 / d2
        }
        var t0: Float = 0
        var t1: Float = 1
        t2 = x
        if t2 < t0 { return t0 }
        if t2 > t1 { return t1 }
        while t0 < t1 {
            let x2 = sampleX(t2)
            if abs(x2 - x) < epsilon { return t2 }
            if x > x2 { t0 = t2 } else { t1 = t2 }
            t2 = (t1 - t0) * 0.5 + t0
        }
        return t2
    }

    func solve(_ x: Float, duration: Float) -> Float { sampleY(solveX(x, 1 / (1000 * duration))) }

    static let easeOut = LoomSplitBezier(0, 0, 0.58, 1)
    static let replacement = LoomSplitBezier(0.25, 0.1, 0.25, 1)
}

private final class LoomSplitTween {
    let from: CGFloat
    let to: CGFloat
    let duration: Double
    let start: CFTimeInterval
    let curve: LoomSplitBezier
    let update: (CGFloat) -> Void
    let completion: () -> Void
    var completed = false

    init(duration: Double, from: CGFloat, to: CGFloat, curve: LoomSplitBezier, start: CFTimeInterval, update: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        self.duration = duration
        self.from = from
        self.to = to
        self.curve = curve
        self.start = start
        self.update = update
        self.completion = completion
        update(from)
    }

    func step(_ now: CFTimeInterval) {
        guard !completed else { return }
        let t = Swift.max(0, Swift.min(1, Swift.min(now - start, duration) / duration))
        let solved = curve.solve(Float(t), duration: Float(duration))
        update(from * CGFloat(1 - solved) + to * CGFloat(solved))
        if abs(t - 1) < Double.ulpOfOne {
            completed = true
            completion()
        }
    }
}

private final class LoomSplitBackdrop: NSView {
    var onClick: (() -> Void)?
    private var pressed = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = false }
        guard pressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

final class LoomSplitTicker {
    static let shared = LoomSplitTicker()
    private var splits: [Weak] = []
    private var clock: LoomFrameClock?
    private var stop: (() -> Void)?

    private struct Weak {
        weak var split: LoomSplitView?
    }

    var isRunning: Bool { stop != nil }

    func add(_ split: LoomSplitView) {
        if !split.tickerRegistered {
            split.tickerRegistered = true
            splits.append(Weak(split: split))
        }
        if stop == nil || clock?.view?.window == nil {
            attach(to: split)
        }
    }

    func finished(_ split: LoomSplitView) {
        guard split.tickerRegistered else { return }
        split.tickerRegistered = false
        splits.removeAll { $0.split === split || $0.split == nil }
        if splits.isEmpty {
            detach()
        } else if clock?.view === split, let next = splits.first?.split {
            attach(to: next)
        }
    }

    func refresh() {
        clock?.refresh()
    }

    private func detach() {
        stop?()
        stop = nil
        clock = nil
    }

    private func attach(to split: LoomSplitView) {
        detach()
        let clock = LoomFrameClock(view: split)
        self.clock = clock
        stop = clock.add(maxFps: 0) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let current = splits
        for entry in current {
            entry.split?.stepAnimations()
        }
        splits.removeAll { $0.split == nil }
        if splits.isEmpty {
            detach()
        } else if clock?.view == nil, let next = splits.first?.split {
            attach(to: next)
        }
    }
}

public final class LoomSplitView: NSView {
    private final class Entry {
        weak var pane: LoomSplitPane?
        var proportion: LoomSplitProportion

        init(pane: LoomSplitPane, proportion: LoomSplitProportion) {
            self.pane = pane
            self.proportion = proportion
        }
    }

    private struct WeakPane {
        weak var pane: LoomSplitPane?
    }

    private struct WeakLiveResizeView {
        weak var view: LoomView?
    }

    private struct SidebarAccessory {
        weak var pane: LoomSplitPane?
        let side: LoomSplitSidebarSide
        let collapsedWidth: CGFloat
    }

    private struct TrailingRequest {
        let pane: LoomSplitPane?
        let width: CGFloat
        let minimumLeadingWidth: CGFloat
        let animated: Bool
        let overlayWhenNarrow: Bool
        let replacementIsPop: Bool
        weak var owner: LoomSplitTrailingOwner?
    }

    public weak var delegate: LoomSplitViewDelegate?
    public var mustMinimisize = false
    public private(set) var isAutoMinimisize = false
    public var canChangeState = true

    public var sidebarSide: LoomSplitSidebarSide = .leading {
        didSet {
            if oldValue != sidebarSide { needsLayout = true }
        }
    }

    public var collapseToSingle = false {
        didSet {
            if oldValue != collapseToSingle {
                needsLayout = true
            }
        }
    }

    public var backgroundColor: NSColor = .clear {
        didSet {
            layer?.backgroundColor = backgroundColor.cgColor
        }
    }

    public var state: LoomSplitState = .none {
        didSet {
            if state != oldValue {
                delegate?.splitViewDidNeedSwapToLayout(state: state)
            }
            let active = state == .dual || state == .minimisize
            if active != handleActive {
                handleActive = active
                refreshHandleTracking()
            }
        }
    }

    private var entries: [Entry] = []
    private var fixedPanes: [WeakPane] = []
    private var sidebarAccessory: SidebarAccessory?
    private var dualProportion: LoomSplitProportion?
    private var tripleProportion: LoomSplitProportion?
    private var forceNotice = false
    private var handleActive = false
    private(set) var handleFrame: NSRect = .zero
    var isHandleActive: Bool { handleActive }
    private var handleTracking: NSTrackingArea?
    private var handleDown = false
    private var dragStart: NSPoint = .zero
    private var acceptAllDrags = false
    private var handleLiveResize: [WeakLiveResizeView]?
    private var orderDirty = true

    private var trailingPane: LoomSplitPane?
    private var trailingHiding: LoomSplitPane?
    private var trailingOutgoing: LoomSplitPane?
    private weak var trailingOwner: LoomSplitTrailingOwner?
    private var trailingWidth: CGFloat = 0
    private var trailingMinimumLeadingWidth: CGFloat = 0
    private var trailingOverlayWhenNarrow = false
    private var trailingAnimatesChange = false
    private var trailingSuspended = false
    private var trailingTarget: CGFloat = 0
    private var trailingShown: CGFloat = 0
    private var trailingReplacementIsPop = false
    private var trailingReplacementProgress: CGFloat = 1
    private var trailingQueued: TrailingRequest?
    private var lastPaneAvailableWidth: CGFloat = 0
    private var lastPaneMaxX: CGFloat = 0
    private var lastTrailingOccupied: CGFloat = 0
    private weak var lastLayoutPane: LoomSplitPane?
    private var lastLayoutLeading: CGFloat = 0
    private var lastLayoutOverlay = false
    private var inLayout = false
    private var trailingContainer: NSView?
    private var backdrop: LoomSplitBackdrop?
    private var showTween: LoomSplitTween?
    private var replacementTween: LoomSplitTween?

    var clockNow: (() -> CFTimeInterval)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizesSubviews = false
        autoresizingMask = [.width, .height]
        _ = makeTrailingContainer()
    }

    required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: Swift.max(0, newSize.width), height: Swift.max(0, newSize.height)))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isAnimating {
            LoomSplitTicker.shared.refresh()
        }
    }

    private func inTrailing(_ pane: LoomSplitPane) -> Bool {
        guard let container = trailingContainer, pane.splitPaneIsLoaded else { return false }
        return pane.splitPaneView.superview === container
    }

    private func isFixed(_ pane: LoomSplitPane) -> Bool {
        fixedPanes.contains { $0.pane === pane }
    }

    public func add(pane: LoomSplitPane, proportion: LoomSplitProportion) {
        pane.splitPanePrepare(frame: NSRect(x: 0, y: 0, width: proportion.min, height: frame.height))
        addSubview(pane.splitPaneView)
        orderDirty = true
        pane.splitPaneWillAppear(false)
        entries.append(Entry(pane: pane, proportion: proportion))
        pane.splitPaneDidAppear(false)
    }

    public func insert(pane: LoomSplitPane, proportion: LoomSplitProportion, at index: Int) {
        let insets = pane.splitPaneInsets
        pane.splitPanePrepare(frame: NSRect(x: insets.left, y: insets.top, width: Swift.max(0, proportion.min - insets.left - insets.right), height: Swift.max(0, frame.height - insets.top - insets.bottom)))
        let clamped = Swift.max(0, Swift.min(index, entries.count))
        let view = pane.splitPaneView
        if clamped < entries.count, let below = entries[clamped].pane?.splitPaneView, below.superview === self {
            addSubview(view, positioned: .below, relativeTo: below)
        } else {
            addSubview(view)
        }
        orderDirty = true
        pane.splitPaneWillAppear(false)
        entries.insert(Entry(pane: pane, proportion: proportion), at: clamped)
        pane.splitPaneDidAppear(false)
        needsLayout = true
    }

    public func remove(pane: LoomSplitPane) {
        if sidebarAccessory?.pane === pane {
            sidebarAccessory = nil
        }
        pane.splitPaneWillDisappear(false)
        if let index = entries.firstIndex(where: { $0.pane === pane }) {
            pane.splitPaneView.removeFromSuperview()
            entries.remove(at: index)
        }
        pane.splitPaneDidDisappear(false)
        needsLayout = true
    }

    public func contains(pane: LoomSplitPane) -> Bool {
        entries.contains { $0.pane === pane }
    }

    public func setFixed(pane: LoomSplitPane, fixed: Bool) {
        fixedPanes.removeAll { $0.pane == nil || $0.pane === pane }
        if fixed {
            fixedPanes.append(WeakPane(pane: pane))
        }
        needsLayout = true
    }

    public var fixedLeadingWidth: CGFloat {
        fixedWidth(collapsed: state == .minimisize)
    }

    public func setSidebarAccessory(pane: LoomSplitPane, side: LoomSplitSidebarSide, width: CGFloat, collapsedWidth: CGFloat) {
        guard let entry = entries.first(where: { $0.pane === pane }) else { return }
        if !isFixed(pane) {
            setFixed(pane: pane, fixed: true)
        }
        entry.proportion = LoomSplitProportion(min: width, max: width)
        sidebarAccessory = SidebarAccessory(pane: pane, side: side, collapsedWidth: collapsedWidth)
        needsLayout = true
    }

    private func fixedWidth(collapsed: Bool) -> CGFloat {
        var width: CGFloat = 0
        for entry in entries {
            if let pane = entry.pane, isFixed(pane) {
                if collapsed, let accessory = sidebarAccessory, accessory.pane === pane {
                    width += accessory.collapsedWidth
                } else {
                    width += entry.proportion.min
                }
            }
        }
        return width
    }

    private func accessoryWidth(collapsed: Bool) -> CGFloat {
        guard let accessory = sidebarAccessory, let pane = accessory.pane,
              let entry = entries.first(where: { $0.pane === pane }) else { return 0 }
        return collapsed ? accessory.collapsedWidth : entry.proportion.min
    }

    public var fixedPaneCount: Int {
        entries.reduce(0) { count, entry in
            guard let pane = entry.pane, isFixed(pane) else { return count }
            return count + 1
        }
    }

    public func setProportion(_ proportion: LoomSplitProportion, state: LoomSplitState) {
        switch state {
        case .dual: dualProportion = proportion
        case .triple: tripleProportion = proportion
        default: break
        }
    }

    public func updateStartSize(size: NSSize, pane: LoomSplitPane) {
        if let entry = entries.first(where: { $0.pane === pane }) {
            entry.proportion = LoomSplitProportion(min: size.width, max: size.height)
        }
        needsLayout = true
    }

    public func update(_ forceNotice: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.forceNotice = forceNotice
            self.needsLayout = true
        }
    }

    public var nextLayout: LoomSplitState {
        let mainWidth = frame.width - fixedWidth(collapsed: false)
        let narrow: LoomSplitState = collapseToSingle ? .single : .minimisize
        if canChangeState && !mustMinimisize {
            if let dual = dualProportion, dual.accepts {
                if mainWidth >= dual.min {
                    if let triple = tripleProportion, triple.accepts {
                        if mainWidth <= dual.max {
                            if state != .dual { return .dual }
                        } else if state != .triple {
                            return .triple
                        }
                    } else if state != .dual {
                        return .dual
                    }
                } else if state != narrow {
                    return narrow
                }
            }
        } else if mustMinimisize, state != .minimisize {
            return .minimisize
        }
        return state
    }

    public func needFullsize() {
        mustMinimisize = false
        isAutoMinimisize = false
        let next = nextLayout
        forceNotice = state == next
        state = next
        needsLayout = true
    }

    public func needMinimisize() {
        mustMinimisize = true
        isAutoMinimisize = false
        state = .minimisize
        forceNotice = true
        needsLayout = true
    }

    private func updateState(mainWidth: CGFloat) {
        let narrow: LoomSplitState = collapseToSingle ? .single : .minimisize
        if canChangeState && !mustMinimisize {
            guard let dual = dualProportion, dual.accepts else { return }
            if mainWidth >= dual.min {
                isAutoMinimisize = false
                if let triple = tripleProportion, triple.accepts {
                    if mainWidth <= dual.max {
                        if state != .dual { state = .dual }
                    } else if state != .triple {
                        state = .triple
                    }
                } else if state != .dual {
                    state = .dual
                }
            } else if state != narrow {
                isAutoMinimisize = narrow == .minimisize
                state = narrow
            }
        } else if mustMinimisize, state != .minimisize {
            state = .minimisize
        }
    }

    public func applySidebarSide(_ side: LoomSplitSidebarSide, animated: Bool) {
        guard side != sidebarSide else { return }
        updateSidebarLayout(animated: animated) { sidebarSide = side }
    }

    public func updateSidebarLayout(animated: Bool, _ update: () -> Void) {
        let paneViews = entries.dropLast().compactMap { entry -> NSView? in
            guard let pane = entry.pane, pane.splitPaneIsLoaded else { return nil }
            return pane.splitPaneView
        }
        let positions = paneViews.map { $0.layer?.presentation()?.position ?? $0.layer?.position }
        let singlePane = state == .single ? lastLayoutPane?.splitPaneView.layer : nil
        let singlePosition = singlePane?.presentation()?.position
        let singleOrigin = singlePane?.position
        let oldLeading = lastLayoutLeading
        update()
        layoutSubtreeIfNeeded()
        guard animated, window?.isVisible == true, !inLiveResize,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (view, previous) in zip(paneViews, positions) {
            if let layer = view.layer, let previous, view.superview === self {
                animateSidebarPosition(layer, from: previous)
            }
        }
        if state == .single, let layer = singlePane, let origin = singleOrigin, oldLeading != lastLayoutLeading {
            var previous = layer.position
            previous.x += oldLeading - lastLayoutLeading + (singlePosition?.x ?? origin.x) - origin.x
            animateSidebarPosition(layer, from: previous)
        }
    }

    private func animateSidebarPosition(_ layer: CALayer, from previous: CGPoint) {
        guard layer.position != previous else {
            layer.removeAnimation(forKey: "loomSidebarSide")
            return
        }
        let motion = CABasicAnimation(keyPath: "position")
        motion.fromValue = NSValue(point: previous)
        motion.toValue = NSValue(point: layer.position)
        motion.duration = 0.2
        motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(motion, forKey: "loomSidebarSide")
    }

    public override func layout() {
        super.layout()
        updateState(mainWidth: frame.width - fixedWidth(collapsed: false))
        if forceNotice {
            forceNotice = false
            delegate?.splitViewDidNeedSwapToLayout(state: state)
        }

        var width = frame.width
        let fullWidth = width
        let height = frame.height
        let count = entries.count
        let sidebarIndex = handleActive ? entries.dropLast().firstIndex { entry in
            guard let pane = entry.pane else { return false }
            return !isFixed(pane)
        } : nil
        let accessory = sidebarAccessory
        let accessoryPane = accessory?.pane
        let accessoryWidth = Swift.min(Swift.max(0, width), self.accessoryWidth(collapsed: state == .minimisize))
        let accessoryOnRight = accessory?.side.isRight(in: userInterfaceLayoutDirection) ?? false
        let sidebarOnRight = sidebarIndex != nil && sidebarSide == .trailing
        let reserveAccessoryOnRight = sidebarOnRight || (sidebarIndex == nil && accessoryOnRight)
        if reserveAccessoryOnRight {
            width -= accessoryWidth
        }
        var accessoryX = reserveAccessoryOnRight ? width : 0
        var sidebarEdge: CGFloat?
        var x: CGFloat = 0
        var reserved: CGFloat = 0
        var overlayActive = false
        inLayout = true
        lastLayoutPane = nil
        defer { inLayout = false }

        for index in 0 ..< count {
            guard index < entries.count, let pane = entries[index].pane else { continue }
            if pane === accessoryPane {
                if !reserveAccessoryOnRight {
                    accessoryX = x
                    x += accessoryWidth
                }
                continue
            }
            let proportion = entries[index].proportion
            let isLast = index == count - 1
            var paneMin = proportion.min
            if proportion.max == .greatestFiniteMagnitude && !isLast {
                var rest: CGFloat = 0
                for next in entries[(index + 1)...] where next.pane != nil {
                    rest += next.proportion.min
                }
                paneMin = width - x - rest
            }
            if !isLast, state != .minimisize {
                let available = accessoryPane != nil && index == sidebarIndex ? width - x : width
                paneMin = Swift.min(paneMin, available - 350)
            }
            if isLast {
                lastPaneAvailableWidth = width - x
                overlayActive = !trailingSuspended && trailingOverlayWhenNarrow && (trailingPane != nil || trailingHiding != nil) && lastPaneAvailableWidth < trailingWidth + trailingMinimumLeadingWidth
                let target: CGFloat
                if trailingPane == nil || trailingSuspended {
                    target = 0
                } else if overlayActive {
                    target = trailingContentWidth(available: lastPaneAvailableWidth, overlay: true)
                } else {
                    target = trailingReservedWidth(available: lastPaneAvailableWidth)
                }
                updateTrailingShown(target: target)
                reserved = trailingShown
                paneMin = width - x - (overlayActive ? 0 : reserved)
            }
            let paneWidth = Swift.max(0, Swift.min(width - x, paneMin))
            let isSidebar = index == sidebarIndex
            let movesToTrailing = sidebarOnRight && isSidebar
            let insets = pane.splitPaneInsets
            let rect: NSRect
            let view = pane.splitPaneView
            if isLast {
                let occupied = Swift.max(0, fullWidth - width)
                lastTrailingOccupied = occupied
                if !trailingSuspended, let owner = trailingOwner {
                    _ = owner.splitTrailingHost(reservedWidth: trailingHostWidth(reserved: reserved, overlay: overlayActive))
                }
                lastLayoutPane = pane
                lastLayoutLeading = x
                lastLayoutOverlay = overlayActive
                lastPaneMaxX = width
                rect = NSRect(x: 0, y: insets.top, width: width + occupied, height: Swift.max(0, height - insets.top - insets.bottom))
                pane.splitPaneSetSlot(leading: x, trailing: (overlayActive ? 0 : reserved) + occupied, relayout: view.frame.size == rect.size)
            } else {
                var origin = movesToTrailing ? width - paneWidth : x
                if isSidebar, accessoryPane != nil {
                    if movesToTrailing && !accessoryOnRight {
                        accessoryX = origin
                        origin += accessoryWidth
                    } else if !movesToTrailing && accessoryOnRight {
                        origin -= accessoryWidth
                        accessoryX = origin + paneWidth
                    }
                    sidebarEdge = movesToTrailing ? width - paneWidth : x + paneWidth
                }
                let inset = movesToTrailing ? insets.right : insets.left
                rect = NSRect(x: origin + inset, y: insets.top, width: Swift.max(0, paneWidth - insets.left - insets.right), height: Swift.max(0, height - insets.top - insets.bottom))
                pane.splitPaneSetSlot(leading: 0, trailing: 0, relayout: view.frame.size == rect.size)
            }
            setFrame(view, rect)
            if movesToTrailing {
                width -= paneWidth
            } else {
                x += paneWidth
            }
        }

        if let accessoryPane {
            let insets = accessoryPane.splitPaneInsets
            let rect = NSRect(x: accessoryX + insets.left, y: insets.top, width: Swift.max(0, accessoryWidth - insets.left - insets.right), height: Swift.max(0, height - insets.top - insets.bottom))
            let view = accessoryPane.splitPaneView
            setFrame(view, rect)
        }

        layoutBackdrop(overlay: overlayActive, shown: reserved)
        layoutTrailing(reserved: reserved, overlay: overlayActive)

        if let sidebarIndex, let pane = entries[sidebarIndex].pane {
            let frame = pane.splitPaneView.frame
            let edge = sidebarEdge ?? (sidebarSide == .trailing ? frame.minX : frame.maxX)
            let rect = NSRect(x: edge - 5, y: 0, width: 10, height: height)
            if rect != handleFrame {
                handleFrame = rect
                refreshHandleTracking()
            }
        } else if !handleFrame.isEmpty {
            handleFrame = .zero
            refreshHandleTracking()
        }
        orderSubviews()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshHandleTracking()
    }

    private func refreshHandleTracking() {
        let rect = handleActive && window != nil ? handleFrame : .zero
        if let tracking = handleTracking {
            if tracking.rect == rect { return }
            removeTrackingArea(tracking)
            handleTracking = nil
        }
        guard rect.width > 0, rect.height > 0 else { return }
        let area = NSTrackingArea(rect: rect, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .assumeInside], owner: self, userInfo: nil)
        handleTracking = area
        addTrackingArea(area)
    }

    private func inHandle(_ point: NSPoint) -> Bool {
        handleActive && handleFrame.contains(point)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        if handleActive, !isHidden, let superview, inHandle(convert(point, from: superview)) {
            return self
        }
        return super.hitTest(point)
    }

    public override var mouseDownCanMoveWindow: Bool {
        if let window, inHandle(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            return false
        }
        return super.mouseDownCanMoveWindow
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let event, inHandle(convert(event.locationInWindow, from: nil)) {
            return true
        }
        return super.acceptsFirstMouse(for: event)
    }

    private var mouseInHandle: Bool {
        guard let window, let content = window.contentView else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        return inHandle(convert(point, from: nil)) && content.hitTest(point) === self
    }

    private func sidebarResizePoint(_ point: NSPoint) -> NSPoint {
        guard sidebarSide == .trailing else { return point }
        return NSPoint(x: bounds.maxX - point.x + fixedLeadingWidth - accessoryWidth(collapsed: state == .minimisize), y: point.y)
    }

    private func checkCursor() {
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        if mouseInHandle || (NSEvent.pressedMouseButtons & 1) != 0 {
            let point = sidebarResizePoint(NSPoint(x: handleFrame.midX, y: handleFrame.midY))
            if let cursor = delegate?.splitResizeCursor(at: point) {
                cursor.set()
            } else if state == .minimisize {
                (sidebarSide == .trailing ? NSCursor.resizeLeft : .resizeRight).set()
            } else {
                (sidebarSide == .trailing ? NSCursor.resizeRight : .resizeLeft).set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    private func fromHandleArea(_ event: NSEvent) -> Bool {
        guard let tracking = handleTracking else { return false }
        return event.trackingArea === tracking
    }

    public override func mouseEntered(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseEntered(with: event) }
    }

    public override func mouseExited(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseExited(with: event) }
    }

    public override func cursorUpdate(with event: NSEvent) {
        if fromHandleArea(event) {
            checkCursor()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        if handleTracking != nil, inHandle(convert(event.locationInWindow, from: nil)) {
            checkCursor()
        } else {
            super.mouseMoved(with: event)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard inHandle(convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        endHandleLiveResize()
        handleDown = true
    }

    private func beginHandleLiveResize() {
        guard handleLiveResize == nil, window?.inLiveResize != true else { return }
        var views: [WeakLiveResizeView] = []
        func collect(_ view: NSView) {
            for subview in view.subviews {
                if let loom = subview as? LoomView { views.append(WeakLiveResizeView(view: loom)) }
                collect(subview)
            }
        }
        collect(self)
        handleLiveResize = views
        for entry in views { entry.view?.viewWillStartLiveResize() }
    }

    private func endHandleLiveResize() {
        guard let views = handleLiveResize else { return }
        handleLiveResize = nil
        for entry in views { entry.view?.viewDidEndLiveResize() }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard handleDown else {
            super.mouseDragged(with: event)
            return
        }
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        checkCursor()
        let current = convert(event.locationInWindow, from: nil)
        if dragStart == .zero {
            dragStart = current
            acceptAllDrags = false
        }
        let threshold = handleFrame.width / 2
        guard acceptAllDrags || abs(dragStart.x - current.x) > threshold || abs(dragStart.y - current.y) > threshold else { return }
        acceptAllDrags = true
        beginHandleLiveResize()
        let point = sidebarResizePoint(current)
        delegate?.splitViewShouldResize(at: point)
        let expandedAccessoryWidth = accessoryWidth(collapsed: false)
        let collapsedAccessoryWidth = accessoryWidth(collapsed: true)
        let usesReleaseThreshold = sidebarSide == .leading && userInterfaceLayoutDirection == .leftToRight
            && (sidebarAccessory == nil || (sidebarAccessory?.side == .leading && expandedAccessoryWidth == collapsedAccessoryWidth))
        let transitionX = usesReleaseThreshold ? point.x : point.x - Swift.max(expandedAccessoryWidth, collapsedAccessoryWidth)
        if transitionX <= 100, state != .minimisize {
            needMinimisize()
        } else if state == .minimisize, transitionX > 100 || (usesReleaseThreshold && transitionX == 100) {
            needFullsize()
        }
    }

    public override func rightMouseUp(with event: NSEvent) {
        super.rightMouseUp(with: event)
        dragStart = .zero
        acceptAllDrags = false
    }

    public override func mouseUp(with event: NSEvent) {
        guard handleDown else {
            super.mouseUp(with: event)
            return
        }
        handleDown = false
        dragStart = .zero
        acceptAllDrags = false
        delegate?.splitViewDidEndResize()
        endHandleLiveResize()
    }

    private func setFrame(_ view: NSView, _ rect: NSRect) {
        let current = view.frame
        if current.size == rect.size {
            if current.origin != rect.origin {
                view.setFrameOrigin(rect.origin)
            }
        } else {
            view.frame = rect
        }
    }

    private func orderSubviews() {
        guard orderDirty else { return }
        orderDirty = false
        let current = subviews
        var ordered: [NSView] = []
        ordered.reserveCapacity(current.count)
        for entry in entries.reversed() {
            if let pane = entry.pane, pane.splitPaneIsLoaded {
                let view = pane.splitPaneView
                if view.superview === self { ordered.append(view) }
            }
        }
        if let backdrop, backdrop.superview === self { ordered.append(backdrop) }
        if let trailingContainer, trailingContainer.superview === self { ordered.append(trailingContainer) }
        let known = ordered.count
        for view in current where !ordered[..<known].contains(where: { $0 === view }) {
            ordered.append(view)
        }
        if ordered.count == current.count, zip(ordered, current).allSatisfy({ $0 === $1 }) { return }
        subviews = ordered
    }

    public override func accessibilityChildren() -> [Any]? {
        let panes = entries.compactMap { entry -> NSView? in
            guard let pane = entry.pane, pane.splitPaneIsLoaded else { return nil }
            let view = pane.splitPaneView
            return view.superview === self ? view : nil
        }
        let rest = subviews.filter { view in !panes.contains { $0 === view } }
        return NSAccessibility.unignoredChildren(from: panes + rest)
    }

    public func setTrailing(pane: LoomSplitPane?, width: CGFloat, minimumLeadingWidth: CGFloat, animated: Bool = false, overlayWhenNarrow: Bool = false, replacementIsPop: Bool = false, owner: LoomSplitTrailingOwner? = nil) {
        if pane == nil, trailingPane == nil, trailingHiding == nil, trailingOutgoing == nil, trailingTarget == 0, trailingShown == 0 {
            return
        }
        if trailingOutgoing != nil {
            trailingQueued = TrailingRequest(pane: pane, width: width, minimumLeadingWidth: minimumLeadingWidth, animated: animated, overlayWhenNarrow: overlayWhenNarrow, replacementIsPop: replacementIsPop, owner: owner)
            return
        }
        if pane == nil, trailingPane != nil, let current = trailingOwner, current.splitOwnerIsCovered, let host = trailingContainer?.superview, host !== self {
            if !trailingSuspended {
                trailingPane?.splitPaneWillDisappear(animated)
                trailingPane?.splitPaneDidDisappear(animated)
            }
            trailingSuspended = true
            showTween = nil
            trailingShown = 0
            trailingTarget = 0
            needsLayout = true
            return
        }
        let resuming = trailingSuspended && pane != nil
        trailingSuspended = false
        if pane != nil, trailingOwner !== owner {
            _ = trailingOwner?.splitTrailingHost(reservedWidth: nil)
            trailingOwner = owner
        }
        if let current = trailingPane, current !== pane {
            if pane != nil, animated, window != nil, !inLiveResize, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, inTrailing(current), !current.splitPaneView.visibleRect.isEmpty {
                trailingOutgoing = current
                trailingReplacementIsPop = replacementIsPop
                trailingReplacementProgress = 0
                current.splitPaneWillDisappear(true)
            } else if pane == nil, inTrailing(current) {
                if let hiding = trailingHiding, hiding !== current {
                    removeTrailing(hiding)
                }
                trailingHiding = current
                current.splitPaneWillDisappear(true)
            } else {
                removeTrailing(current)
            }
        }
        if let pane, trailingHiding === pane {
            trailingHiding = nil
            pane.splitPaneWillAppear(true)
            pane.splitPaneDidAppear(true)
        } else if let hiding = trailingHiding, pane != nil {
            removeTrailing(hiding)
        }
        trailingPane = pane
        if resuming, let pane {
            trailingShown = width
            trailingTarget = width
            pane.splitPaneWillAppear(false)
            pane.splitPaneDidAppear(false)
        }
        if pane != nil {
            trailingWidth = width
            trailingMinimumLeadingWidth = minimumLeadingWidth
            trailingOverlayWhenNarrow = overlayWhenNarrow
        }
        trailingAnimatesChange = animated && !resuming && window != nil && !inLiveResize
        needsLayout = true
    }

    public func additionalWidthForTrailing(width: CGFloat, minimumLeadingWidth: CGFloat) -> CGFloat {
        Swift.max(0, width + minimumLeadingWidth - lastPaneAvailableWidth)
    }

    public func canShowTrailing(width: CGFloat, minimumLeadingWidth: CGFloat) -> Bool {
        lastPaneAvailableWidth - width >= minimumLeadingWidth
    }

    private func trailingReservedWidth(available: CGFloat) -> CGFloat {
        if trailingPane != nil, trailingOverlayWhenNarrow {
            return trailingContentWidth(available: available, overlay: false)
        }
        guard trailingPane != nil, available - trailingWidth >= trailingMinimumLeadingWidth else { return 0 }
        return trailingWidth
    }

    private func trailingContentWidth(available: CGFloat, overlay: Bool) -> CGFloat {
        overlay ? Swift.min(trailingWidth, Swift.max(0, available - 56)) : trailingWidth
    }

    private var animationsVisible: Bool {
        if clockNow != nil { return true }
        guard let window else { return false }
        if LoomFrameClock.assumeVisible { return true }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized && !isHiddenOrHasHiddenAncestor && !bounds.isEmpty
    }

    private var now: CFTimeInterval { clockNow?() ?? CACurrentMediaTime() }

    var isAnimating: Bool { showTween != nil || replacementTween != nil }
    var tickerRegistered = false

    private func runClock() {
        LoomSplitTicker.shared.add(self)
    }

    func stepAnimations() {
        let time = now
        if let tween = showTween {
            tween.step(time)
        }
        if let tween = replacementTween {
            tween.step(time)
        }
        if !isAnimating {
            LoomSplitTicker.shared.finished(self)
        }
    }

    private func updateTrailingShown(target: CGFloat) {
        let animates = trailingAnimatesChange && !inLiveResize
        trailingAnimatesChange = false
        guard target != trailingTarget else { return }
        trailingTarget = target
        if animates, animationsVisible {
            showTween = LoomSplitTween(duration: 0.2, from: trailingShown, to: target, curve: .easeOut, start: now, update: { [weak self] value in
                guard let self else { return }
                self.trailingShown = value
                self.applyTrailingShown()
            }, completion: { [weak self] in
                guard let self else { return }
                self.showTween = nil
                self.needsLayout = true
            })
            runClock()
        } else {
            showTween = nil
            trailingShown = target
        }
    }

    private func applyTrailingShown() {
        guard !inLayout else { return }
        guard !needsLayout, let pane = lastLayoutPane else {
            needsLayout = true
            return
        }
        let reserved = trailingShown
        let overlay = lastLayoutOverlay
        if !trailingSuspended, let owner = trailingOwner {
            _ = owner.splitTrailingHost(reservedWidth: trailingHostWidth(reserved: reserved, overlay: overlay))
        }
        pane.splitPaneSetSlot(leading: lastLayoutLeading, trailing: (overlay ? 0 : reserved) + lastTrailingOccupied, relayout: true)
        layoutBackdrop(overlay: overlay, shown: reserved)
        layoutTrailing(reserved: reserved, overlay: overlay)
        orderSubviews()
    }

    private func trailingHostWidth(reserved: CGFloat, overlay: Bool) -> CGFloat? {
        guard !overlay, reserved > 0 else { return nil }
        return reserved + lastTrailingOccupied
    }

    private func layoutBackdrop(overlay: Bool, shown: CGFloat) {
        guard overlay, shown > 0 else {
            if let backdrop {
                backdrop.removeFromSuperview()
            }
            return
        }
        let view: LoomSplitBackdrop
        if let backdrop {
            view = backdrop
        } else {
            view = LoomSplitBackdrop(frame: bounds)
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
            view.onClick = { [weak self] in
                self?.trailingPane?.splitPaneDismissOverlay()
            }
            backdrop = view
        }
        setFrame(view, NSRect(x: 0, y: 0, width: lastPaneMaxX, height: bounds.height))
        let width = trailingContentWidth(available: lastPaneAvailableWidth, overlay: true)
        let opacity = Float(Swift.min(1, shown / Swift.max(1, width)))
        if let layer = view.layer, layer.opacity != opacity {
            layer.opacity = opacity
        }
        if view.superview !== self {
            if let container = trailingContainer, container.superview === self {
                addSubview(view, positioned: .below, relativeTo: container)
            } else {
                addSubview(view)
            }
            orderDirty = true
        }
    }

    private func makeTrailingContainer() -> NSView {
        if let trailingContainer { return trailingContainer }
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.cornerRadius = 20
        if #available(macOS 10.15, *) {
            container.layer?.cornerCurve = .continuous
        }
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.minXMargin, .height]
        trailingContainer = container
        return container
    }

    private func layoutTrailing(reserved: CGFloat, overlay: Bool) {
        guard !trailingSuspended, let pane = trailingPane ?? trailingHiding else { return }
        guard reserved > 0 else {
            replacementTween = nil
            if let outgoing = trailingOutgoing {
                removeTrailing(outgoing)
            }
            removeTrailing(pane)
            finishTrailingReplacement()
            return
        }
        pane.splitPaneSetOverlayMode(overlay)
        let insets = pane.splitPaneInsets
        let contentWidth = trailingContentWidth(available: lastPaneAvailableWidth, overlay: overlay)
        let host: NSView
        if !overlay, let owner = trailingOwner, let navigationHost = owner.splitTrailingHost(reservedWidth: reserved + lastTrailingOccupied) {
            host = navigationHost
        } else {
            _ = trailingOwner?.splitTrailingHost(reservedWidth: nil)
            host = self
        }
        let top = host === self ? insets.top : Swift.max(0, insets.top - (trailingOwner?.splitOwnerNavigationMinY ?? 0))
        let hostWidth = host === self ? lastPaneMaxX : host.bounds.width - lastTrailingOccupied
        let rect = NSRect(x: hostWidth - reserved + insets.left, y: top, width: Swift.max(0, contentWidth - insets.left - insets.right), height: Swift.max(0, host.bounds.height - top - insets.bottom))
        let container = makeTrailingContainer()
        setFrame(container, rect)
        if container.superview !== host {
            container.removeFromSuperview()
            host.addSubview(container)
            orderDirty = true
        }
        if !pane.splitPaneIsLoaded {
            pane.splitPanePrepare(frame: rect)
        }
        let view = pane.splitPaneView
        if view.superview !== container {
            view.frame = container.bounds
            pane.splitPaneWillAppear(false)
            container.addSubview(view)
            pane.splitPaneDidAppear(false)
        }
        layoutTrailingReplacement()
        if let outgoing = trailingOutgoing, replacementTween == nil {
            container.addSubview(trailingReplacementIsPop ? outgoing.splitPaneView : view, positioned: .above, relativeTo: nil)
            view.layoutSubtreeIfNeeded()
            if animationsVisible {
                replacementTween = LoomSplitTween(duration: 0.35, from: 0, to: 1, curve: .replacement, start: now, update: { [weak self] progress in
                    guard let self else { return }
                    self.trailingReplacementProgress = progress
                    self.layoutTrailingReplacement()
                }, completion: { [weak self] in
                    self?.finishTrailingReplacement()
                })
                runClock()
            } else {
                finishTrailingReplacement()
            }
        }
    }

    private func layoutTrailingReplacement() {
        guard let pane = trailingPane ?? trailingHiding, let container = trailingContainer else { return }
        let bounds = container.bounds
        let width = bounds.width
        let progress = trailingReplacementProgress
        if inTrailing(pane) {
            setFrame(pane.splitPaneView, bounds.offsetBy(dx: trailingOutgoing == nil ? 0 : (trailingReplacementIsPop ? -0.3 : 1) * (1 - progress) * width, dy: 0))
        }
        if let outgoing = trailingOutgoing, inTrailing(outgoing) {
            setFrame(outgoing.splitPaneView, bounds.offsetBy(dx: (trailingReplacementIsPop ? 1 : -0.3) * progress * width, dy: 0))
        }
    }

    private func finishTrailingReplacement() {
        replacementTween = nil
        trailingReplacementProgress = 1
        if let outgoing = trailingOutgoing {
            removeTrailing(outgoing)
        }
        layoutTrailingReplacement()
        if let request = trailingQueued {
            trailingQueued = nil
            setTrailing(pane: request.pane, width: request.width, minimumLeadingWidth: request.minimumLeadingWidth, animated: request.animated, overlayWhenNarrow: request.overlayWhenNarrow, replacementIsPop: request.replacementIsPop, owner: request.owner)
        }
    }

    private func removeTrailing(_ pane: LoomSplitPane) {
        let wasHiding = trailingHiding === pane
        let wasOutgoing = trailingOutgoing === pane
        if wasOutgoing { trailingOutgoing = nil }
        if wasHiding { trailingHiding = nil }
        guard inTrailing(pane), let container = trailingContainer else { return }
        if !wasHiding && !wasOutgoing {
            pane.splitPaneWillDisappear(false)
        }
        pane.splitPaneView.removeFromSuperview()
        pane.splitPaneDidDisappear(wasHiding || wasOutgoing)
        if container.subviews.isEmpty {
            container.removeFromSuperview()
        }
    }
}

#if DEBUG
extension LoomSplitSidebarSide {
    public init(document: Document?) {
        self = document?.meta["layout"]?.asString.flatMap(Self.init(rawValue:)) ?? .leading
    }
}
#endif
