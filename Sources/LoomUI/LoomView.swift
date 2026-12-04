import AppKit
import CoreText
import LoomCore

public struct LoomMetrics {
    public var lastFlush: Double = 0
    public var lastLayout: Double = 0
    public var lastRender: Double = 0
    public var elements = 0
    public var liveLayers = 0
    public var createdLayers = 0
    public var textLayouts = 0
    public var idleWork: Double = 0
    public var idleRealize: Double = 0
    public var idleLayout: Double = 0
    public var idleRender: Double = 0
    public var idlePasses = 0
    public var idlePassesOver2ms = 0
    public var idlePassesOver4ms = 0
    public var idleRenders = 0
    public var measures = 0
    public var evaluations = 0
}

public final class LoomView: NSView, LoomRuntimeDelegate, NSTextFieldDelegate {
    private var storedRuntime: LoomRuntime
    public private(set) var runtime: LoomRuntime {
        get { storedRuntime }
        set {
            storedRuntime = newValue
            renderer.pagers = runtime.hasPagers
            firstScrollGeneration = -1
            scrollsByIDGeneration = -1
            heldScrolls.removeAll()
            loadMoreGeneration = -1
            loadMoreTargets.removeAll()
            refreshTooltipDocument()
            LoomView.runtimeLock.lock()
            publishedRuntime = runtime
            LoomView.runtimeLock.unlock()
        }
    }
    private static let runtimeLock = NSLock()
    private var publishedRuntime: LoomRuntime
    public let textSystem: TextSystem
    public let layoutEngine: LayoutEngine
    let renderer: Renderer
    let content = CALayer()
    var interactionProxies: [String: LoomInteractionView] = [:]
    var interactionHidden: Set<String> = []
    var raisedView: LoomRaisedView?
    var belowView: LoomBelowView?
    var scrollRaisedViews: [ObjectIdentifier: LoomRaisedView] = [:]
    var plugins: [LoomViewPlugin] = []
    var composer: LoomTransformComposer?
    var hitTransforms = false
    weak var hoveredChart: Element?
    public var onEmit: ((String, [Value]) -> Void)?
    var storedMetrics = LoomMetrics()
    public private(set) var metrics: LoomMetrics {
        get { storedMetrics }
        set { storedMetrics = newValue }
    }
    var storedOnUpdate: ((LoomMetrics) -> Void)?
    public var onUpdate: ((LoomMetrics) -> Void)? {
        get { storedOnUpdate }
        set {
            var value = newValue
            swap(&value, &storedOnUpdate)
        }
    }
    public var onSegmentPick: ((Element, Int) -> Void)?
    public weak var segmentAccessibilityParent: NSView?
    public var structuralAnimation: Double = 0
    public var suppressesRowMotion = false
    public var keepsLayoutOnResize = false
    public var nativesFollowPaintOrder = false
    public var nativeMovesFollowCurve = false
    public var nativeAppearanceSpringPivot: ((Element, NSView) -> CGPoint?)?
    public var dragThreshold: CGFloat = 3
    public var passesThroughUnpainted = false
    private var hitTestDepthContainerID: String?
    private var textInteractionOccluderID: String?
    public var aboveNativesInScrolls = false {
        didSet {
            guard aboveNativesInScrolls != oldValue else { return }
            renderer.raisedScrollHost = aboveNativesInScrolls ? { [weak self] in self?.raisedScrollLayerHost(for: $0) } : nil
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    private var storedTrust: LoomTrust = .untrusted
    public var trust: LoomTrust {
        get { storedTrust }
        set {
            let oldValue = storedTrust
            storedTrust = newValue
            runtime.trust = trust
            renderer.trust = trust
            textSystem.hostTextTrust = trust
            let hostedTextChanged = (oldValue == .app) != (trust == .app) && invalidateHostedText()
            var detach = false
            if (oldValue == .app) != (trust == .app) {
                syncShaderLibrary()
                detach = runtime.root.style.shader != .null
                runtime.root.forEachDescendant { if !detach && $0.style.shader != .null { detach = true } }
            }
            if !detach, LoomLimits.of(oldValue) != LoomLimits.of(trust) {
                func check(_ e: Element) {
                    let s = e.style
                    if !detach, s.keyframes != nil || s.animation > 0 || s.blur > 0 || s.hasSurface || e.kind == .particles { detach = true }
                }
                check(runtime.root)
                runtime.root.forEachDescendant(check)
            }
            if detach { renderer.detach(runtime.root) }
            if detach || (hostedTextChanged && committed) { update(force: true) }
        }
    }
    var storedOnScroll: ((Element) -> Void)?
    public var onScroll: ((Element) -> Void)? {
        get { storedOnScroll }
        set {
            var value = newValue
            swap(&value, &storedOnScroll)
        }
    }
    var storedUpdatesNativeContentOnScroll: Bool = true
    public var updatesNativeContentOnScroll: Bool {
        get { storedUpdatesNativeContentOnScroll }
        set { storedUpdatesNativeContentOnScroll = newValue }
    }
    var scrollObservers: [(id: Int, strips: Bool, observer: (Element) -> Void)] = []
    var loadMoreGates: [String: LoomLoadMoreGate] = [:]
    private weak var cachedFirstScroll: Element?
    private var firstScrollGeneration = -1
    private struct CachedScroll {
        weak var element: Element?
    }
    private var scrollsByID: [String: CachedScroll] = [:]
    private var scrollsByIDGeneration = -1
    private var missingScrolls: Set<String> = []
    private struct HeldScroll {
        weak var scroll: Element?
        var position: LoomScrollPosition
        var index: Int?
    }
    private var heldScrolls: [ObjectIdentifier: HeldScroll] = [:]
    var loadMoreGeneration = -1
    var loadMoreTargets: [LoomLoadMoreTarget] = []
    var geometryTargets: [LoomGeometryTarget] = []
    var scrollRequests: [LoomScrollRequest] = []
    public var routesKeys = false
    var geometryGeneration = -1
    var storedPacesHostedStartsWhileScrolling = false
    public var pacesHostedStartsWhileScrolling: Bool {
        get { storedPacesHostedStartsWhileScrolling }
        set { storedPacesHostedStartsWhileScrolling = newValue }
    }
    var lastHostedScrollAt: CFTimeInterval = 0
    var hostedScrollOffset: CGPoint?
    var hostedScrollSpeed: CGFloat = 0
    var hostedScrollVelocity = CGPoint.zero
    var hostedStartRetryScheduled = false
    var nextScrollObserver = 0
    var layerScroll: LoomLayerScrollMotion?
    var liveScrollObservers: [(id: Int, observer: (Element, Bool) -> Void)] = []
    public var nativesFollowAncestorScale = false
    public var hostedViewsFollowScroll = true {
        didSet {
            guard hostedViewsFollowScroll != oldValue, committed else { return }
            syncFields()
        }
    }
    public var scrollElasticity: NSScrollView.Elasticity = .automatic
    public var scrollerInsets = NSEdgeInsets() {
        didSet {
            renderer.scrollerInsets = scrollerInsets
            let insets = scrollerInsets
            func inset(_ e: Element) {
                guard e.kind == .scroll, e.styleScrollerInsets == nil, let l = e.renderObject as? ScrollLayer else { return }
                l.scrollerInsets = insets
                l.apply(offset: e.scrollOffset, contentSize: e.contentSize)
            }
            inset(runtime.root)
            runtime.root.forEachDescendant(inset)
        }
    }
    public var shouldScroll: ((NSEvent) -> Bool)?
    public var onGlidePath: ((Element) -> Void)?
    public var nativeParagraphAttributedText: NSAttributedString?
    var usesNativeParagraphTextInteraction: Bool { nativeParagraphAttributedText != nil }
    public var pointerCursor: ((CGPoint) -> NSCursor?)?
    private var scrollLatched = false
    private weak var latchedStrip: Element?
    private var stripUndecided = false
    var bufferedStripEvents: [NSEvent] = []
    var releasedStripEvents: [NSEvent] = []
    private weak var stripsChecked: LoomRuntime?
    private var hasStrips = false
    var tooltipNodes: Set<Int32>?
    var hasTooltips: Bool { tooltipNodes != nil }
    var tooltipRects: [CGRect] = []
    var tooltipTexts: [NSView.ToolTipTag: String] = [:]
    var tooltipTags: [NSView.ToolTipTag] = []
    var scrollMotionStep = false
    var tooltipSyncDue: CFTimeInterval = 0
    var tooltipSyncScheduled = false
    weak var pagerTarget: Element?
    var paging = LoomPaging()

    private var scrollInsets: (top: CGFloat, bottom: CGFloat)?

    public func setScrollInsets(top: CGFloat, bottom: CGFloat) {
        scrollInsets = (top, bottom)
        if committed, applyScrollInsets() { update(force: true) }
    }

    @discardableResult
    private func applyScrollInsets() -> Bool {
        guard let insets = scrollInsets, let scroll = firstScroll(), !scroll.hasStyleContentInsets, scroll.contentInsetTop != insets.top || scroll.contentInsetBottom != insets.bottom else { return false }
        scroll.contentInsetTop = insets.top
        scroll.contentInsetBottom = insets.bottom
        scroll.invalidateLayout()
        scroll.forEachDescendant { $0.touched = true }
        return true
    }
    private var scheduled = false
    private var pendingHostTextLayout: [ObjectIdentifier: Element] = [:]
    private var handling = 0
    private var updating = false
    public var isUpdating: Bool { updating }
    var inlinePlaybackScheduled = false
    var inlinePlaybackRuns = 0
    var inlinePlaybackScheduledRuns = 0
    var pendingReveal: LoomPendingReveal? {
        didSet {
            if oldValue !== pendingReveal { oldValue?.takePlacementCompletion()?() }
        }
    }
    public internal(set) var isPlacingMinimalReveal = false
    var pendingRevealScheduled = false
    private var minimalRevealAlignment: LoomMinimalRevealAlignment?
    weak var swipeTarget: Element?
    var pointerLockState: LoomPointerLock?
    public var inputCaptureHint: String?
    var captureHintPill: LoomCaptureHintPill?
    weak var magnifyTarget: Element?
    var magnifyResolved = false
    var rotateResolved = false
    weak var pressElement: Element?
    weak var scrollTarget: Element?
    weak var scrollMomentumTarget: Element?
    var scrollMomentumClaimed = false
    var scrollPoint: CGPoint = .zero
    var scrollResolved = false
    var pressedPoint: CGPoint = .zero
    weak var rotateTarget: Element?
    var swipeDeltaX: CGFloat = 0
    var frameClock: LoomFrameClock?
    private(set) var fields: [ObjectIdentifier: NSTextField] = [:]
    private var multilineFields: Set<ObjectIdentifier> = []
    private var pressed: Element?
    public internal(set) var focused: Element?
    let focusRing: CALayer = {
        let l = CALayer()
        l.borderWidth = 2
        l.isHidden = true
        return l
    }()
    private var dragging: Element?
    private var knobGrab: CGPoint?
    private var sliderPending: (id: ObjectIdentifier, fraction: Double)?
    private var segmentsTracking: Element?
    private var chartPreviewTracking: Element?
    private var chartScrubTracking: (element: Element, dragged: Bool)?
    private var chartLegendPressed: (element: Element, index: Int, soloed: Bool)?
    private var chartLegendLongPress: DispatchWorkItem?
    private weak var hoveredNativeChart: Element?
    private var firedOnPress = false
    private weak var hovered: Element?
    private weak var hoverHandler: Element?
    private weak var scrubHover: Element?
    private var scrubHoverValue: Double?
    var dropSession: LoomDropSession?
    var dropRegistered = false
    var scheduleScrollCompletion: (Double, @escaping () -> Void) -> Void = { duration, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
    private final class WindowPointerPress {
        weak var window: NSWindow?
        let windowOrigin: CGPoint?

        init(window: NSWindow?) {
            self.window = window
            windowOrigin = window?.frame.origin
        }
    }

    private var windowPointerPress: WindowPointerPress?
    private var longPress: DispatchWorkItem?
    private var firedLongPress = false
    public private(set) weak var activeElement: Element?

    public var backgroundToken = "background" {
        didSet { content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken)) }
    }

    #if DEBUG
    private var liveTheme: ((LoomTheme) -> LoomTheme)?
    private var liveAppearance: LoomLiveRevisions.Subscription?
    private var baseLiveTheme: LoomTheme?
    #endif

    private struct PresentationUpdate {
        var theme: LoomTheme?
        var renders = false
        var force = false
    }

    private var presentationUpdate: PresentationUpdate?
    private var scrollOffsetsToPreserve: Set<ObjectIdentifier> = []

    public var preservesTextSelectionOnThemeChange = false

    public var theme: LoomTheme {
        get { presentationUpdate?.theme ?? pendingTheme ?? appliedTheme }
        set {
            if presentationUpdate != nil {
                presentationUpdate?.theme = newValue
            } else {
                setTheme(newValue)
            }
        }
    }

    public func performPresentationUpdate(_ changes: () -> Void) {
        guard presentationUpdate == nil else {
            changes()
            return
        }
        presentationUpdate = PresentationUpdate()
        changes()
        guard let pending = presentationUpdate else { return }
        presentationUpdate = nil
        let fullRenders = themeStats.full
        if let theme = pending.theme {
            setTheme(theme, force: true, defersHidden: true)
        }
        if pending.renders, !pendingThemeForced, themeStats.full == fullRenders {
            update(force: pending.force)
        }
    }

    private func setTheme(_ requested: LoomTheme, force: Bool = false, defersHidden: Bool = false) {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        #if DEBUG
        let next: LoomTheme
        if let liveTheme {
            baseLiveTheme = requested
            next = liveTheme(requested)
        } else {
            next = requested
        }
        #else
        let next = requested
        #endif
        themeStats.switches += 1
        if !force || defersHidden, (joinedWindow && window == nil) || isHiddenOrHasHiddenAncestor {
            deferTheme(next, force: force)
        } else {
            let forced = force || pendingThemeForced
            pendingTheme = nil
            pendingThemeForced = false
            applyTheme(next, force: forced)
        }
    }

    public struct ThemeStats {
        public var switches = 0
        public var skipped = 0
        public var recolored = 0
        public var full = 0
        public var boundLayers = 0
        public var boundProperties = 0
        public var reshaped = 0
        public var natives = 0
        public var contextRefreshes = 0
    }

    public private(set) var themeStats = ThemeStats()
    public var layoutMeasures: Int { layoutEngine.measureCount }
    public var textShapings: Int { textSystem.layouts }

    #if DEBUG
    @_spi(LoomDiagnostics)
    public func installedTextForLab(_ element: Element) -> (route: String, id: String?, generation: UInt64?, palette: Int?, lines: [CTLine], origins: [CGPoint], size: CGSize, text: String, submitted: Bool, output: Bool, scale: CGFloat)? {
        guard let layer = element.renderObject as? TextLayer, let box = layer.box,
              (element.textLayout as? TextBox) === box, layer.superlayer != nil else { return nil }
        let live = layer.sublayers?.compactMap { $0 as? LiveTextLayer }.first
        let identity = box.key.host
        let submitted: Bool
        if let live {
            submitted = live.box === box && live.key?.box == box.serial
        } else {
            submitted = layer.renderedKey?.box == box.serial
        }
        return (live == nil ? "raster" : "live", identity?.id, identity?.generation, identity?.paletteIdentity,
                box.lines, box.origins, box.size, box.string as String, submitted,
                live.map { $0.contents != nil } ?? (layer.image != nil), layer.contentsScale)
    }
    #endif
    public var renderPasses: Int { renderer.renders }
    public var layerDetaches: Int { renderer.detaches }
    public var themeBindingCount: Int {
        renderer.themeBindings.reduce(0) { count, layer in
            guard let layer, !layer.themeBits.isEmpty, layer.owner != nil else { return count }
            return count + 1
        }
    }
    private var appliedTheme: LoomTheme
    private var pendingTheme: LoomTheme?
    private var pendingThemeForced = false
    private var themeUpdateScheduled = false
    private var joinedWindow = false

    public func replaceTheme(_ next: LoomTheme) {
        setTheme(next, force: true)
    }

    public func update(theme context: LoomUIContext) {
        previewNative = makeNative != nil ? context.previewNativeControl : nil
        theme = context.theme
    }

    private func deferTheme(_ next: LoomTheme, force: Bool) {
        pendingTheme = next
        if force { pendingThemeForced = true }
        guard !themeUpdateScheduled else { return }
        themeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.themeUpdateScheduled = false
            self.applyPendingTheme()
        }
    }

    private func applyPendingTheme() {
        guard let next = pendingTheme else { return }
        let force = pendingThemeForced
        pendingTheme = nil
        pendingThemeForced = false
        applyTheme(next, force: force)
    }

    private func refreshAfterReveal(_ refresh: () -> Void) {
        guard pendingTheme != nil, !isHiddenOrHasHiddenAncestor else {
            refresh()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyPendingTheme()
        if scheduled, committed, !updating { update(force: false) }
        refresh()
        CATransaction.commit()
    }

    private func applyTheme(_ next: LoomTheme, force: Bool = false) {
        let old = appliedTheme
        if !force {
            let sameWallpaper = next.wallpaper == old.wallpaper && next.wallpaperPhase == old.wallpaperPhase && (!renderer.readsThemeWallpaper || (next.wallpaperProvider == nil && old.wallpaperProvider == nil))
            if next.samePalette(old), next.hostTextContentFilter?.id == old.hostTextContentFilter?.id, sameWallpaper, renderer.screenWallpapers.count == 0 {
                themeStats.skipped += 1
                return
            }
        }
        appliedTheme = next
        defer {
            if preservesTextSelectionOnThemeChange { refreshSelectionColor() }
        }
        if !force, next.sameFonts(old), next.imageScale == old.imageScale {
            recolor()
            return
        }
        themeStats.full += 1
        textSystem.theme = next
        textSystem.reset()
        forgetWarmRanges()
        renderer.theme = next
        renderer.detach(runtime.root)
        if next.nativeFonts == old.nativeFonts {
            invalidateLayout(runtime.root)
        } else {
            runtime.invalidateAllLayout()
        }
        invalidateThemedText(runtime.root, identity: next.identity)
        content.backgroundColor = next.colorOrNil(.token(backgroundToken))
        update(force: true)
    }

    func forceFullRender() {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        themeStats.switches += 1
        let next = theme
        pendingTheme = nil
        pendingThemeForced = false
        applyTheme(next, force: true)
    }

    private func recolor() {
        themeStats.recolored += 1
        textSystem.theme = appliedTheme
        renderer.theme = appliedTheme
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken))
        let result = renderer.recolor()
        recolorNatives()
        CATransaction.commit()
        themeStats.boundLayers += result.layers
        themeStats.boundProperties += result.properties
        themeStats.reshaped += result.reshaped
        if result.reshaped > 0 { update(force: true) }
    }

    private func recolorNatives() {
        for (id, n) in natives {
            guard let e = renderer.controls[id] else { continue }
            n.update(e, theme: appliedTheme, animated: false)
            themeStats.natives += 1
        }
        for (id, field) in fields {
            guard let e = renderer.controls[id] else { continue }
            let font = appliedTheme.font(e.effectiveFont)
            field.placeholderAttributedString = NSAttributedString(string: e.style.placeholder, attributes: [.font: font, .foregroundColor: NSColor(cgColor: appliedTheme.color(nil, default: "secondary")) ?? .gray])
            field.textColor = NSColor(cgColor: appliedTheme.color(e.effectiveForeground, default: "text"))
            themeStats.natives += 1
        }
        for (id, e) in renderer.controls where e.kind == .textField && natives[id] == nil && fields[id] == nil {
            if renderer.nativeKinds.contains(e.kind), let l = e.renderObject as? FieldLayer, l.previewKey != nil {
                l.previewKey = nil
                _ = showPreview(e)
            }
        }
        if !spriteViews.isEmpty { syncSprites() }
    }

    public convenience init(document: Document, context: LoomUIContext, initialState: [String: Value] = [:], frame: NSRect = .zero, images: LoomImageSource? = nil, models: LoomModelAssetSource? = nil, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        self.init(document: document, theme: context.theme, environment: ContextEnvironment(context), initialState: initialState, frame: frame, native: context, images: images, models: models, media: media, layers: layers, trust: trust, startsSources: startsSources, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    public let models: LoomModelAssetSource?
    public var sounds: LoomAudioAssetSource?

    public var images: LoomImageSource? {
        didSet {
            guard images !== oldValue else { return }
            renderer.images = images
            textSystem.images = images
            guard committed else { return }
            renderer.detach(runtime.root)
            invalidateLayout(runtime.root)
            update(force: true)
        }
    }

    private var makeNative: LoomNativeControlFactory?
    private var previewNative: LoomNativeControlPreview?
    struct NativeStamp: Equatable {
        let style: UInt32
        let theme: Int
        let size: CGSize
        var listRow: ObjectIdentifier? = nil
    }
    private(set) var natives: [ObjectIdentifier: LoomNativeControl] = [:]
    private var retiredControls: [AnyObject] = []
    var clipOwners: [ObjectIdentifier: [ObjectIdentifier]] = [:]
    var secretFields: [String: LoomSecretField] = [:]
    var fallbackSecrets: [ObjectIdentifier: LoomFieldSecretInput] = [:]
    let followedOpacity = NSMapTable<NSView, NSNumber>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    let followedTargets = NSHashTable<CALayer>.weakObjects()
    var followSuppressed: [ObjectIdentifier: CFTimeInterval] = [:]
    private(set) var nativeStamps: [ObjectIdentifier: NativeStamp] = [:]
    private(set) var followFast: [ObjectIdentifier: ObjectIdentifier] = [:]
    private var spareWalkedControls = Set<ObjectIdentifier>()
    private var nativeExits: [ObjectIdentifier: LoomNativeMotion] = [:]
    private var hostSlots: [ObjectIdentifier: CGRect] = [:]
    private var lastLiveNatives = Set<ObjectIdentifier>()
    private var nativeAppearSuppressed = false
    private var eventPassed = false
    private var reusableMedia: [String: [LoomNativeControl]] = [:]
    private var nativeOrder: [ObjectIdentifier: Int]?
    var spriteViews: [ObjectIdentifier: LoomSpriteView] = [:]

    public var media: LoomNativeControlFactory? {
        didSet {
            if media != nil { renderer.nativeKinds.insert(.media) } else { renderer.nativeKinds.remove(.media) }
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            nativeAppearSuppressed = true
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var hostedLayers: LoomHostedLayerFactory? {
        get { renderer.hostedLayers }
        set {
            renderer.hostedLayers = newValue
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var hostedLayerFilter: LoomHostedLayerFilter? {
        get { renderer.hostedLayerFilter }
        set {
            renderer.hostedLayerFilter = newValue
            guard renderer.hostedLayers != nil else { return }
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var mediaMeasure: LoomNativeControlMeasure? {
        get { textSystem.measureMedia }
        set {
            textSystem.measureMedia = newValue
            invalidateMedia { _ in true }
        }
    }

    public func invalidateMedia(_ matching: (String) -> Bool) {
        var found = false
        runtime.root.forEachDescendant { e in
            guard e.kind == .media, matching(e.style.image) else { return }
            e.invalidateLayout()
            found = true
        }
        if found, committed { update(force: true) }
    }

    private func makeControl(_ e: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        if e.kind == .searchField { return makeNative?(e, changed) ?? LoomSearchFieldControl(e, theme: appliedTheme, changed: changed) }
        if e.kind == .tokenField { return makeNative?(e, changed) ?? LoomTokenFieldControl(e, theme: appliedTheme, changed: changed) }
        if e.kind == .timePicker { return LoomTimePickerControl(e, theme: appliedTheme, names: timePickerNames, changed: changed) }
        if e.kind == .colorPicker { return LoomColorPickerControl(e, changed: changed) }
        if e.kind == .codeField { return LoomCodeFieldControl(e, theme: appliedTheme, digitName: codeFieldDigitName, changed: changed) }
        guard e.kind == .media else { return makeNative?(e, changed) }
        if var list = reusableMedia[e.style.image], let reused = list.popLast() {
            reusableMedia[e.style.image] = list.isEmpty ? nil : list
            return reused
        }
        return media?(e, changed)
    }
    public var fractionalLayerFrameIDs: Set<String> {
        get { renderer.fractionalLayerFrameIDs }
        set {
            let changed = renderer.fractionalLayerFrameIDs.symmetricDifference(newValue)
            guard !changed.isEmpty else { return }
            renderer.fractionalLayerFrameIDs = newValue
            guard committed else { return }
            var affected = false
            runtime.root.forEachDescendant { element in
                guard changed.contains(element.style.id) else { return }
                element.invalidateLayout()
                element.dirty.insert(.layout)
                affected = true
            }
            if affected { update(force: true) }
        }
    }

    public var usesAccessibilityRowProxy: ((Element) -> Bool)?
    var storedAccessibilityRowProxyPolicy: (() -> (id: String, includes: Bool, model: AnyObject?))?
    public var accessibilityRowProxyPolicy: (() -> (id: String, includes: Bool, model: AnyObject?))? {
        get { storedAccessibilityRowProxyPolicy }
        set {
            var value = newValue
            swap(&value, &storedAccessibilityRowProxyPolicy)
        }
    }
    weak var heldVirtualAccessibilityRowProxy: LoomAccessibilityElement?
    weak var heldVisibleAccessibilityRowProxy: LoomAccessibilityElement?
    var accessibilityElements: [ObjectIdentifier: LoomAccessibilityElement] = [:]
    var dragGesture: LoomDragGesture?
    var reorder: LoomReorder?
    var revealSession: LoomSwipeSession? {
        didSet { noteRevealChange() }
    }
    var closingReveals: [LoomSwipeSession] = [] {
        didSet { noteRevealChange() }
    }
    public var onRevealChange: ((String?) -> Void)?
    private var revealedId: String?

    private func noteRevealChange() {
        guard let onRevealChange else { return }
        let id = (revealSession ?? closingReveals.last)?.element?.style.id
        guard id != revealedId else { return }
        revealedId = id
        onRevealChange(id)
    }
    var revealWheelGesture = LoomRevealWheelGesture.idle
    weak var revealWheelCandidate: Element?
    public var allowsRevealDirection: ((CGFloat) -> Bool)?
    public var requiresHorizontalRevealStart = false
    public var onClaimedRevealScroll: ((NSEvent) -> Void)?
    public var revealScrollInverted: (() -> Bool)?
    var revealSampleClock: () -> CFTimeInterval = { CACurrentMediaTime() }
    public var makeRevealIcon: LoomRevealIconFactory?

    private func flushingNow(_ body: () -> Void) {
        guard handling == 0, !updating, committed else { return body() }
        handling += 1
        body()
        handling -= 1
        if scheduled { update(force: false, offMainShaping: shapesOffMain) }
    }

    private func nativeChanged(_ e: Element, _ value: Value) {
        if e.kind == .searchField {
            flushingNow { applyNative(e, value) }
        } else {
            applyNative(e, value)
        }
    }

    private func applyNative(_ e: Element, _ value: Value) {
        if !e.style.secretField.isEmpty {
            performSecretEdit(e, value)
            return
        }
        if e.kind == .tokenField, case let .record(fields) = value, let removed = fields["removed"] {
            if let a = e.style.onRemove { runtime.perform(action: a, on: e, arguments: [removed]) }
            return
        }
        if e.kind == .codeField, case let .record(fields) = value, let code = fields["code"] {
            if e.style.binding != nil {
                runtime.writeBinding(e, code, newValue: value)
            } else if let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [value])
            }
            return
        }
        if e.kind == .textField, case let .record(fields) = value, let text = fields["text"] {
            if e.style.binding != nil {
                runtime.writeBinding(e, text, newValue: value)
            } else if let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [value])
            }
            return
        }
        if e.style.binding != nil {
            runtime.writeBinding(e, value)
            return
        }
        if let a = e.style.onChange {
            runtime.perform(action: a, on: e, arguments: [value])
            return
        }
        if e.kind == .toggle, let a = e.style.onTap {
            runtime.perform(action: a, on: e, arguments: tapPointArguments(e, nil))
            return
        }
        var p = e.parent
        while let x = p {
            if let a = x.style.onTap {
                runtime.perform(action: a, on: x, arguments: tapPointArguments(x, nil))
                return
            }
            p = x.parent
        }
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = []) -> Bool {
        handling += 1
        let handled = runtime.handle(name, arguments)
        handling -= 1
        if handled { updateNow() }
        return handled
    }

    private var retiringLazyRuntime = false
    private var lazyRowRetirementDepth = 0
    private var requiresMainThreadHostText = false
    private var deferredContextUpdates: [(context: LoomUIContext, document: Document?, binder: ((LoomView) -> Void)?)] = []
    private var drainingContextUpdates = false

    private func finishLazyRowRemovals(_ removed: [Element]) -> Bool {
        guard requiresMainThreadHostText else { return true }
        let runtime = runtime
        lazyRowRetirementDepth += 1
        runtime.finishLazyRowRemovals(removed)
        lazyRowRetirementDepth -= 1
        syncLazyRowHostTextPolicy()
        drainDeferredContextUpdates()
        return self.runtime === runtime
    }

    private func drainDeferredContextUpdates() {
        guard lazyRowRetirementDepth == 0, !drainingContextUpdates, !deferredContextUpdates.isEmpty else { return }
        drainingContextUpdates = true
        defer { drainingContextUpdates = false }
        while !deferredContextUpdates.isEmpty {
            let updates = deferredContextUpdates
            deferredContextUpdates = []
            for request in updates {
                update(context: request.context, document: request.document, bindLazyRowResources: request.binder)
            }
        }
    }

    private func syncLazyRowHostTextPolicy() {
        let required = runtime.hasLazyRowResources || retiringLazyRuntime || lazyRowRetirementDepth > 0
        guard requiresMainThreadHostText != required else { return }
        requiresMainThreadHostText = required
        textSystem.setRequiresMainThreadHostText(required)
        forgetWarmRanges()
    }

    private func canShapeInBackground(_ key: TextKey) -> Bool {
        !requiresMainThreadHostText || (key.host == nil && LoomHostText.id(key.spans) == nil)
    }

    @discardableResult
    public func bindLazyRowResources(to list: Element, prepare: @escaping (LoomLazyRowLifetime, Value) -> Void,
                                     retire: @escaping (LoomLazyRowLifetime) -> Void) -> Bool {
        guard !retiringLazyRuntime, trust == .app,
              runtime.bindLazyRowResources(to: list, prepare: prepare, retire: retire) else { return false }
        syncLazyRowHostTextPolicy()
        return true
    }

    #if DEBUG
    public func reload(context: LoomUIContext, document: Document, bindLazyRowResources: ((LoomView) -> Void)? = nil) {
        guard runtime.document != document else { return }
        let position = scrollPosition()
        let offset = firstScroll()?.scrollOffset
        update(context: context, document: document, bindLazyRowResources: bindLazyRowResources)
        if let position { setScrollPosition(position) }
        updateNow()
        if position != nil {
            setScrollPosition(nil)
        } else if let offset, let scroll = firstScroll() {
            self.scroll(scroll, byX: offset.x - scroll.scrollOffset.x)
            self.scroll(scroll, by: offset.y - scroll.scrollOffset.y)
        }
    }
    #endif

    public func update(context: LoomUIContext, document: Document? = nil) {
        update(context: context, document: document, bindLazyRowResources: nil)
    }

    public func update(context: LoomUIContext, document: Document?, bindLazyRowResources: ((LoomView) -> Void)?) {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        if lazyRowRetirementDepth > 0 {
            deferredContextUpdates.append((context, document, bindLazyRowResources))
            return
        }
        if document == nil || document == runtime.document {
            if document != nil { runtime.cancelScheduledActions() }
            refresh(context: context)
            return
        }
        cancelReorder(revert: false)
        var state: [String: Value] = [:]
        let secrets = runtime.secretSlotNames
        for s in runtime.document.state where !secrets.contains(s.name) { if let v = runtime.value(of: s.name) { state[s.name] = v } }
        for (id, n) in natives {
            if n.view.superview === self, let e = renderer.controls[id], e.kind == .media {
                reusableMedia[e.style.image, default: []].append(n)
            } else {
                n.view.removeFromSuperview()
                retire(n)
            }
        }
        natives = [:]
        clipOwners = [:]
        nativeStamps = [:]
        hostSlots = [:]
        followFast.removeAll()
        nativeAppearSuppressed = true
        let retired = runtime
        if retired.hasLazyRowResources {
            retiringLazyRuntime = true
            retired.delegate = nil
            retired.endLazyRowResources(detach: { renderer.detach($0) })
            retired.stopSources()
            retiringLazyRuntime = false
            heldUpdate = nil
            heldPins = nil
            pendingHostTextLayout.removeAll()
        } else {
            retired.stopSources()
            renderer.detach(retired.root)
        }
        focus(nil)
        if let document, document != runtime.document { pendingReveal = nil }
        textMenu = context.textMenu
        copyText = context.copyText
        copyAttributedText = context.copyAttributedText
        renderer.nativeKinds = (context.makeNativeControl != nil ? context.nativeControls : []).union(media != nil ? [.media, .searchField, .tokenField, .timePicker, .colorPicker, .codeField] : [.searchField, .tokenField, .timePicker, .colorPicker, .codeField])
        renderer.glassFactory = context.makeGlass
        renderer.glassGroupFactory = context.makeGlassGroup
        makeNative = context.makeNativeControl
        previewNative = context.makeNativeControl != nil ? context.previewNativeControl : nil
        textSystem.measureNativeControl = context.makeNativeControl != nil ? context.measureNativeControl : nil
        retired.cancelPendingAwaits()
        runtime = LoomRuntime(document: document ?? retired.document, environment: ContextEnvironment(context), initialState: state, lazy: context.virtualizesLists, libraries: context.libraries, trust: trust, maximumElements: context.maximumElements)
        hitTestDepthContainerID = runtime.document.meta["hitTestDepthContainer"]?.asString
        textInteractionOccluderID = runtime.document.meta["textInteractionOccluder"]?.asString
        retired.replacement = runtime
        forgetWarmRanges()
        runtime.delegate = self
        if trust == .app { bindLazyRowResources?(self) }
        syncLazyRowHostTextPolicy()
        runtime.actionTimerClock = retired.actionTimerClock
        if playbackActive { runtime.activateSources() }
        syncShaderLibrary()
        if !plugins.isEmpty || !LoomPlugins.factories.isEmpty { attachPlugins() }
        setTheme(context.theme, force: true)
    }

    public func install(libraries: LoomLibraries) {
        runtime.libraries = libraries
        updateNow()
    }

    private func refresh(context: LoomUIContext) {
        cancelReorder(revert: false)
        for (id, n) in natives {
            if n.view.superview === self, let e = renderer.controls[id], e.kind == .media {
                reusableMedia[e.style.image, default: []].append(n)
            } else {
                n.view.removeFromSuperview()
                retire(n)
            }
        }
        natives = [:]
        clipOwners = [:]
        nativeStamps = [:]
        hostSlots = [:]
        followFast.removeAll()
        renderer.nativeKinds = (context.makeNativeControl != nil ? context.nativeControls : []).union(media != nil ? [.media, .searchField, .tokenField, .timePicker, .colorPicker, .codeField] : [.searchField, .tokenField, .timePicker, .colorPicker, .codeField])
        renderer.glassFactory = context.makeGlass
        renderer.glassGroupFactory = context.makeGlassGroup
        makeNative = context.makeNativeControl
        previewNative = context.makeNativeControl != nil ? context.previewNativeControl : nil
        textSystem.measureNativeControl = context.makeNativeControl != nil ? context.measureNativeControl : nil
        textMenu = context.textMenu
        copyText = context.copyText
        copyAttributedText = context.copyAttributedText
        runtime.environment = ContextEnvironment(context)
        runtime.adopt(libraries: context.libraries)
        runtime.refreshEnvironment()
        runtime.invalidateAllLayout()
        syncShaderLibrary()
        themeStats.contextRefreshes += 1
        setTheme(context.theme, force: true)
        if let e = focused { focus(e) }
    }

    func syncShaderLibrary() {
        let shaders = LoomShaderCode.shaders(in: runtime.document.meta)
        if shaders.isEmpty || trust != .app || !LoomShaders.isAvailable {
            renderer.shaderLibrary = nil
        } else {
            renderer.shaderLibrary = LoomShaders.library(for: runtime.document.meta, shaders: shaders) { [weak self] in
                guard let self else { return }
                self.renderer.detach(self.runtime.root)
                self.update(force: true)
            }
        }
    }

    public init(document: Document, theme: LoomTheme = .light, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:], frame: NSRect = .zero, native: LoomUIContext? = nil, images: LoomImageSource? = nil, models: LoomModelAssetSource? = nil, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        #if DEBUG
        _ = LoomMainStall.installed
        if let appearance = native?.liveAppearance {
            liveTheme = appearance.theme
            baseLiveTheme = theme
        }
        let theme = liveTheme?(theme) ?? theme
        #endif
        _ = LoomView.installScrollLibrary
        self.appliedTheme = theme
        self.images = images
        self.models = models
        storedTrust = trust
        let initialRuntime = LoomRuntime(document: document, environment: environment, initialState: initialState, lazy: native?.virtualizesLists ?? true, libraries: native?.libraries ?? .standard, trust: trust, maximumElements: native?.maximumElements ?? LoomRuntimeLimits.elements)
        storedRuntime = initialRuntime
        self.hitTestDepthContainerID = document.meta["hitTestDepthContainer"]?.asString
        self.textInteractionOccluderID = document.meta["textInteractionOccluder"]?.asString
        self.publishedRuntime = initialRuntime
        self.textSystem = TextSystem(theme: theme, hostTextRegistry: hostTextRegistry)
        textSystem.hostTextTrust = trust
        textSystem.images = images
        self.layoutEngine = LayoutEngine(measurer: textSystem)
        self.renderer = Renderer(theme: theme, root: content)
        textSystem.scale = renderer.scale
        renderer.textSystem = textSystem
        renderer.pagers = initialRuntime.hasPagers
        super.init(frame: frame)
        refreshTooltipDocument()
        renderer.trust = trust
        renderer.images = images
        renderer.hostedLayers = layers
        renderer.hostView = self
        textSystem.onHostLayoutInvalidated = { [weak self] e in
            guard let self else { return }
            self.pendingHostTextLayout[ObjectIdentifier(e)] = e
            self.loomRuntimeNeedsFlush(self.runtime)
        }
        renderer.glassFactory = native?.makeGlass
        renderer.glassGroupFactory = native?.makeGlassGroup
        renderer.onInlineMedia = { [weak self] in self?.scheduleInlinePlayback() }
        renderer.onPagerSettled = { [weak self] e in self?.pagerSettled(e) }
        renderer.raisedHost = { [weak self] in self?.raisedLayerHost() }
        renderer.loweredHost = { [weak self] in self?.belowLayerHost() }
        renderer.scrollRaisedHost = { [weak self] in self?.scrollRaisedLayerHost($0) }
        textMenu = native?.textMenu
        copyText = native?.copyText
        copyAttributedText = native?.copyAttributedText
        if let native = native, native.makeNativeControl != nil {
            renderer.nativeKinds = native.nativeControls.union([.searchField, .tokenField, .timePicker, .colorPicker, .codeField])
            makeNative = native.makeNativeControl
            previewNative = native.previewNativeControl
            textSystem.measureNativeControl = native.measureNativeControl
        }
        if let media {
            self.media = media
            renderer.nativeKinds.insert(.media)
        }
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layerContentsRedrawPolicy = .never
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken))
        layer?.addSublayer(content)
        runtime.delegate = self
        if let margin = document.meta["lazyMargin"]?.asDouble, margin.isFinite, margin >= 0 { lazyMargin = CGFloat(margin) }
        if let margin = document.meta["lazyGridMargin"]?.asDouble, margin.isFinite, margin >= 0 { lazyGridMargin = CGFloat(margin) }
        syncShaderLibrary()
        if !LoomPlugins.factories.isEmpty { attachPlugins() }
        if native?.usesFrameTimers == true {
            runtime.actionTimerClock = { [weak self] _, interval, fire in
                var elapsed = 0.0
                return self?.loomFrames(maxFps: min(30, max(1, 1 / interval))) { dt in
                    elapsed += dt
                    if elapsed + 0.001 >= interval {
                        elapsed = elapsed < interval ? 0 : elapsed.truncatingRemainder(dividingBy: interval)
                        fire()
                    }
                }
            }
        }
        if startsSources { runtime.activateSources() }
        #if DEBUG
        liveAppearance = native?.liveAppearance?.observe { [weak self] in
            guard let self, let base = self.baseLiveTheme else { return }
            self.runtime.refreshEnvironment()
            self.theme = base
        }
        #endif
        if rendersInitially { update(force: true) }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        DispatchQueue.main.async { TextRasterizer.shared.removeOrphans() }
        if let placed = pendingReveal?.takePlacementCompletion() {
            if Thread.isMainThread { placed() } else { DispatchQueue.main.async(execute: placed) }
        }
        guard textSystem.requiresMainThreadHostText else { return }
        let runtime = runtime
        let renderer = renderer
        let teardown = {
            if runtime.endLazyRowResources(detach: { renderer.detach($0) }) {
                runtime.delegate = nil
                runtime.stopSources()
            }
        }
        if Thread.isMainThread {
            teardown()
        } else {
            DispatchQueue.main.async(execute: teardown)
        }
    }

    public func startSources() {
        runtime.activateSources()
    }

    public func cancelPendingAwaits() {
        runtime.cancelPendingAwaits()
    }

    public func publish(_ name: String, _ value: Value) {
        if Thread.isMainThread {
            runtime.set(name, value)
        } else {
            LoomView.runtimeLock.lock()
            let current = publishedRuntime
            LoomView.runtimeLock.unlock()
            current.publish(name, value)
        }
    }

    public override var isFlipped: Bool { true }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if raisedView != nil, subview !== raisedView, !(subview is LoomLiftView), !(subview is LoomGlassHostView) { raiseAboveNatives() }
    }

    public override func makeBackingLayer() -> CALayer { LoomRootLayer() }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        let space = LoomRasterSpace.of(window)
        if s != renderer.scale {
            renderer.scale = s
            renderer.space = space
            layoutEngine.scale = s
            textSystem.scale = s
            runtime.root.invalidateSubtreeLayout()
            renderer.detach(runtime.root)
            update(force: true)
        } else if space !== renderer.space {
            renderer.space = space
            renderer.respace(runtime.root)
        }
    }

    @_spi(LoomTools) public func setDeveloperRasterScale(_ factor: CGFloat?) {
        let scale = factor ?? window?.backingScaleFactor ?? 2
        guard renderer.scale != scale else { return }
        renderer.scale = scale
        layoutEngine.scale = scale
        textSystem.scale = scale
        runtime.root.invalidateSubtreeLayout()
        renderer.detach(runtime.root)
        update(force: true)
    }

    @_spi(LoomTools) public func renderDeveloperFrame() {
        update(force: true)
    }

    public func adoptBacking(of window: NSWindow?) {
        guard !committed, let window else { return }
        renderer.scale = window.backingScaleFactor
        renderer.space = LoomRasterSpace.of(window)
        layoutEngine.scale = renderer.scale
        textSystem.scale = renderer.scale
    }

    private var liveResizing = false
    private var resizedWidthDuringLiveResize = false
    public var isLiveResizing: Bool { liveResizing || inLiveResize }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        liveResizing = true
        resizedWidthDuringLiveResize = false
        layoutEngine.visibleResizeOnly = true
        layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        textSystem.setLiveResizing(true)
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        endLiveResizeState(relayout: true)
    }

    private func endLiveResizeState(relayout: Bool) {
        liveResizing = false
        layoutEngine.visibleResizeOnly = false
        textSystem.setLiveResizing(false)
        let hadDeferred = layoutEngine.takeDeferredResize()
        if resizedWidthDuringLiveResize {
            resizedWidthDuringLiveResize = false
            textSystem.forgetWidths()
            textSystem.dropSizedBoxes()
            forgetWarmRanges()
        }
        guard relayout else { return }
        if hadDeferred, committed {
            update(force: true)
        } else {
            if hasTooltips { syncTooltips() }
            schedulePrefetch()
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        if isLiveResizing {
            layoutEngine.visibleResizeOnly = true
            layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        }
        if newSize.width != frame.width {
            if isLiveResizing {
                if !resizedWidthDuringLiveResize {
                    resizedWidthDuringLiveResize = true
                    textSystem.setLiveResizing(true)
                }
            } else if !keepsLayoutOnResize {
                textSystem.forgetWidths()
                textSystem.dropSizedBoxes()
                forgetWarmRanges()
            }
        }
        super.setFrameSize(newSize)
        if changed {
            if renderer.screenWallpapers.count > 0 {
                for e in renderer.screenWallpapers.allObjects {
                    e.dirty.insert(.paint)
                    var p: Element? = e
                    while let x = p { x.touched = true; p = x.parent }
                }
            }
            let meta = runtime.document.meta
            if let slot = meta["widthState"]?.asString {
                runtime.set(slot, .int(Int(newSize.width)))
            }
            if let slot = meta["heightState"]?.asString {
                runtime.set(slot, .int(Int(newSize.height)))
            }
            update(force: !keepsLayoutOnResize || !committed)
            frameClock?.refresh()
        }
    }

    private func invalidateThemedText(_ root: Element, identity: Int) {
        root.forEachDescendant { e in
            guard let b = e.textLayout as? TextBox, b.themed, b.key.host == nil, b.paletteIdentity != identity else { return }
            e.invalidateLayout()
            e.dirty.insert(.layout)
        }
    }

    private func invalidateLayout(_ e: Element) {
        e.forEachDescendant { $0.touched = true }
        e.touched = true
    }

    private func invalidateHostedText() -> Bool {
        var changed = false
        func invalidate(_ e: Element) {
            guard e.kind == .text, e.style.counter.isEmpty, LoomHostText.id(e.style.spans) != nil else { return }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            changed = true
        }
        invalidate(runtime.root)
        runtime.root.forEachDescendant(invalidate)
        return changed
    }

    public func setSecretText(_ text: String?, for name: String) {
        guard !name.isEmpty, textSystem.setSecretText(text, for: name) else { return }
        var found = false
        func mark(_ e: Element) {
            guard e.kind == .text, e.style.secretText == name else { return }
            e.textStamp = .max
            pendingHostTextLayout[ObjectIdentifier(e)] = e
            found = true
        }
        mark(runtime.root)
        runtime.root.forEachDescendant(mark)
        if found { loomRuntimeNeedsFlush(runtime) }
    }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        onEmit?(name, args)
    }

    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {
        let center = NotificationCenter.default
        let name = NSWindow.willCloseNotification
        center.removeObserver(self, name: name, object: nil)
        center.addObserver(self, selector: #selector(timerWindowWillClose(_:)), name: name, object: nil)
    }

    @objc private func timerWindowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            runtime.cancelScheduledActions()
        }
    }

    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {
        guard !scheduled else { return }
        scheduled = true
        guard committed else { return }
        guard handling == 0 else { return }
        scheduleFlush()
    }

    private func scheduleFlush() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.scheduled else { return }
            self.update(force: false, offMainShaping: self.shapesOffMain)
        }
    }

    public var shapesOffMain = true
    private var shapingInFlight = false
    private var heldUpdate: UpdateResult?
    private var heldPins: [ScrollPin]?
    private var committed = false
    private static let shapingQueue = DispatchQueue(label: "loom.text.shape", qos: .userInitiated)

    public var hasPendingUpdate: Bool {
        scheduled || shapingInFlight || heldUpdate != nil || runtime.hasPendingChanges || runtime.hasPendingLazyRowRemovals
    }

    private func completeHeldUpdate() {
        if heldUpdate != nil || (committed && runtime.hasPendingChanges) { update(force: false) }
    }

    private struct RasterGuess {
        let key: TextKey
        let width: CGFloat
        let color: CGColor
        let size: CGSize
        let padW: CGFloat?
        let padH: CGFloat?
        let scale: CGFloat
        let inset: Insets
        let align: Align
        let space: CGColorSpace
    }

    private func shapeOffMain(_ result: UpdateResult) -> Bool {
        guard committed, window != nil else { return false }
        if shapingInFlight {
            heldUpdate = result
            return true
        }
        var jobs: [(key: TextKey, widths: [CGFloat])] = []
        var guesses: [RasterGuess] = []
        func collect(_ e: Element) {
            guard e.touched, !e.style.hidden else { return }
            if e.kind == .text, e.style.counter.isEmpty, let k = textSystem.needsShaping(e), canShapeInBackground(k) {
                let old = e.textLayout as? TextBox
                var widths = textSystem.learnedWidths(e.node)
                if let w = old?.width, w < .greatestFiniteMagnitude, !widths.contains(w) { widths.append(w) }
                if !textSystem.isCached(k, width: old?.width ?? .greatestFiniteMagnitude) { jobs.append((k, widths)) }
                if let old, let layer = e.renderObject as? TextLayer, let spec = layer.speculation() {
                    let inset = e.style.padding
                    let b = spec.size
                    guesses.append(RasterGuess(key: k, width: old.width, color: appliedTheme.color(e.effectiveForeground, default: "text"), size: b,
                                               padW: abs(b.width - old.size.width - inset.horizontal) < 0.001 ? inset.horizontal : nil,
                                               padH: abs(b.height - old.size.height - inset.vertical) < 0.001 ? inset.vertical : nil,
                                               scale: spec.scale, inset: inset, align: e.style.textAlign, space: spec.space))
                }
            }
            e.children.forEach(collect)
        }
        collect(runtime.root)
        guard !jobs.isEmpty else { return false }
        heldUpdate = result
        shapingInFlight = true
        let text = textSystem
        let generation = text.currentGeneration
        LoomView.shapingQueue.async { [weak self] in
            text.warm(jobs, generation: generation)
            var images: [(key: TextRasterizer.Key, image: CGImage, box: TextBox)] = []
            for g in guesses {
                guard let box = text.cachedBox(g.key, width: g.width, generation: generation), box.spoilers.isEmpty, box.emojis.isEmpty, !box.rastersOnMain, !TextLayer.drawsLive(box, color: g.color, space: g.space) else { continue }
                let size = CGSize(width: g.padW.map { box.size.width + $0 } ?? g.size.width, height: g.padH.map { box.size.height + $0 } ?? g.size.height)
                let plan = TextRasterizer.plan(box, color: g.color, size: size, scale: g.scale, inset: g.inset, align: g.align, space: g.space)
                guard let image = TextRasterizer.raster(plan, box: box, color: g.color, scale: g.scale) else { continue }
                images.append((plan.key, image, box))
            }
            DispatchQueue.main.async {
                for i in images { TextRasterizer.shared.store(i.key, i.image, box: i.box) }
                guard let self else { return }
                self.shapingInFlight = false
                if self.heldUpdate != nil || self.runtime.hasPendingChanges { self.update(force: false) }
            }
        }
        return true
    }

    public func updateNow() { update(force: !committed) }

    public func updateNow(preservingScrollOffsetOf scroll: Element) {
        scrollOffsetsToPreserve.insert(ObjectIdentifier(scroll))
        updateNow()
    }

    func updateForMinimalReveal() {
        if !committed || hasPendingUpdate { updateNow() }
    }

    func updateForReorder(animation: Double, curve: LoomCurve?) { update(force: false, animation: animation, curve: curve) }

    private func update(force: Bool, animation reorderAnimation: Double? = nil, curve: LoomCurve? = nil, offMainShaping: Bool = false) {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        if presentationUpdate != nil {
            presentationUpdate?.renders = true
            if force { presentationUpdate?.force = true }
            return
        }
        listScrollWindow = nil
        scheduled = false
        let first = !committed
        let wasUpdating = updating
        defer { if !wasUpdating, !scrollRequests.isEmpty { performScrollRequests() } }
        updating = true
        defer {
            updating = wasUpdating
            if renderer.tracksHostedGlass { renderer.hostedGlassChecked = nil }
            if renderer.hasPlayableMedia || renderer.parkedHostedGlass.count > 0 { scheduleInlinePlayback() }
        }
        let t0 = CACurrentMediaTime()
        let preservedOffsets = scrollOffsetsToPreserve
        scrollOffsetsToPreserve.removeAll(keepingCapacity: true)
        traceGlideUpdate("begin")
        let resumes = suspendNavigations()
        let pins = heldPins?.compactMap { heldPin in
            guard !preservedOffsets.contains(ObjectIdentifier(heldPin.scroll)) else { return nil }
            var pin = heldPin
            pin.offset = pin.scroll.scrollOffset.y
            return pin
        } ?? capturePins(excluding: preservedOffsets)
        heldPins = nil
        let counts = pins.isEmpty ? [] : runtime.lazyForEaches.map { ($0, $0.rowCount) }
        let revealLists: [(Element, UInt32)]?
        if case .minimal? = pendingReveal?.mode {
            revealLists = runtime.lazyForEaches.map { ($0, $0.styleStamp) }
        } else {
            revealLists = nil
        }
        let listGeneration = runtime.lazyListGeneration
        var result = runtime.flush()
        if let revealLists, reorderAnimation != nil || runtime.lazyListGeneration != listGeneration || revealLists.contains(where: { $0.0.styleStamp != $0.1 }) {
            recheckPendingMinimalReveal()
        }
        if let held = heldUpdate {
            heldUpdate = nil
            var merged = held
            merged.changed += result.changed
            merged.removed += result.removed
            merged.lazyRowMoves += result.lazyRowMoves
            merged.needsLayout = merged.needsLayout || result.needsLayout
            merged.animation = max(merged.animation, result.animation)
            merged.animationCurve = result.animationCurve ?? merged.animationCurve
            result = merged
        }
        if runtime.mergeLazyRowRemovals(into: &result.removed) { result.needsLayout = true }
        if !pendingHostTextLayout.isEmpty {
            for e in pendingHostTextLayout.values {
                e.invalidateLayout()
                e.dirty.insert(.layout)
            }
            pendingHostTextLayout.removeAll(keepingCapacity: true)
            result.needsLayout = true
        }
        if offMainShaping, !force, result.needsLayout, shapeOffMain(result) {
            heldPins = pins
            scrollOffsetsToPreserve.formUnion(preservedOffsets)
            return
        }
        let insetsChanged = applyScrollInsets()
        let t1 = CACurrentMediaTime()
        let size = bounds.size
        let contentFrame = CGRect(origin: .zero, size: size)
        let contentResized = content.frame != contentFrame
        var removed = result.removed
        let movedRows = Set(result.lazyRowMoves.compactMap { $0.row.map(ObjectIdentifier.init) })
        let listMoves = captureListMoves(result.lazyRowMoves)
        layoutEngine.rowsResized = false
        if result.needsLayout || force || insetsChanged || contentResized {
            realizeRevealedRows()
            layoutShapingInParallel(CGSize(width: size.width, height: size.height))
            applyPins(pins, keep: true, excluding: movedRows)
            applyHeldPosition()
            removed += settleLazyRows(excludingAnchors: preservedOffsets)
            settleAnchors.removeAll()
            runtime.endInsertions()
            if heldPosition != nil { rebaseHeldPosition() }
            if !heldScrolls.isEmpty { rebaseHeldScrolls() }
        }
        runtime.mergeLazyRowRemovals(into: &removed)
        if runtime.hasGeometryBindings {
            var passes = 0
            while passes < 2, publishGeometry(guardsOscillation: true) {
                passes += 1
                let again = runtime.flush()
                scheduled = false
                result.changed += again.changed
                result.removed += again.removed
                removed += again.removed
                result.lazyRowMoves += again.lazyRowMoves
                result.needsLayout = result.needsLayout || again.needsLayout
                result.animation = max(result.animation, again.animation)
                result.animationCurve = again.animationCurve ?? result.animationCurve
                if again.needsLayout {
                    layoutShapingInParallel(CGSize(width: size.width, height: size.height))
                    applyPins(pins, keep: true, excluding: movedRows)
                    applyHeldPosition()
                    removed += settleLazyRows(excludingAnchors: preservedOffsets)
                    settleAnchors.removeAll()
                    runtime.endInsertions()
                    if heldPosition != nil { rebaseHeldPosition() }
                    if !heldScrolls.isEmpty { rebaseHeldScrolls() }
                }
                runtime.mergeLazyRowRemovals(into: &removed)
            }
        }
        recordShifts(pins)
        defer {
            renderer.clearRowShifts()
            renderer.contentResiduals.removeAll(keepingCapacity: true)
        }
        let t2 = CACurrentMediaTime()
        let recounted = counts.contains { $0.0.rowCount != $0.1 }
        let structural = !force && (!result.removed.isEmpty || layoutEngine.rowsResized || recounted || result.changed.contains { $0.dirty.contains(.children) })
        let grew = fieldHeightsChanged() && !force
        let animation = reorderAnimation ?? (result.animation > 0 ? result.animation : (structural || grew ? structuralAnimation : 0))
        let crossfades = animation > 0 && tracksListMoveRows && reorder == nil ? listMoveCrossfades(listMoves) : []
        retireListMoveNatives(crossfades)
        let liftsMoves = animation > 0 && !crossfadesListMoves && listMoveBackdrop != nil && !result.lazyRowMoves.isEmpty
        if liftsMoves { CATransaction.begin() }
        renderer.slideCurve = curve
        for r in resumes { renderer.setPinOffset(ObjectIdentifier(r.scroll), resumeTarget(r)) }
        if force || contentResized || result.needsLayout || insetsChanged || !removed.isEmpty || structural || grew || animation > 0 || curve != nil || !renderer.renderMotion(result.changed, root: runtime.root) {
            #if DEBUG || LOOM_DIAGNOSTICS
            if let trace = runtime.diagnostics?.onRender {
                if force { trace("initial or forced") }
                if contentResized || insetsChanged { trace("viewport") }
                if result.needsLayout { trace("layout invalidation") }
                if structural || !removed.isEmpty || grew { trace("structure") }
                if animation > 0 || curve != nil { trace("animation") }
                if !result.changed.isEmpty { trace("element changes") }
            }
            #endif
            renderer.holdsRowPlacement = heldPositionMoved || suppressesRowMotion
            renderer.render(runtime.root, removed: removed, animation: animation, explicit: reorderAnimation == nil && result.animation > 0, flushCurve: reorderAnimation == nil ? result.animationCurve : nil,
                            rootFrame: contentResized ? contentFrame : nil, crossfades: crossfades)
            renderer.holdsRowPlacement = false
            heldPositionMoved = false
        }
        if runtime.dropTargets, !dropRegistered { registerDropTypesIfNeeded() }
        if !interactionHidden.isEmpty { applyInteractionHidden() }
        renderer.slideCurve = nil
        if !resumes.isEmpty { renderer.clearPinOffsets() }
        if !plugins.isEmpty { for p in plugins { p.didRender(self) } }
        if hasTooltips, !isLiveResizing { syncTooltips() }
        if raisedView != nil || !renderer.raised.isEmpty || !scrollRaisedViews.isEmpty { syncRaisedView(animation: animation) }
        if belowView != nil || !renderer.lowered.isEmpty { syncBelowView(animation: animation) }
        if inactivePaused { syncInactivePause() }
        syncFields(animation: animation, resizeOnly: result.changed.isEmpty && isLiveResizing)
        if animation > 0 {
            if tracksListMoveRows { fadeInListMoves(crossfades, duration: animation) }
            if !crossfadesListMoves {
                if !fadesOffscreenListMoves { animateEnteringListMoves(listMoves, duration: animation) }
                if liftsMoves { liftListMoves(result.lazyRowMoves) }
            }
        }
        if liftsMoves { CATransaction.commit() }
        if reorder != nil { syncReorder() }
        if revealSession != nil || !closingReveals.isEmpty { syncReveal() }
        schedulePrefetch()
        if structural && !accessibilityElements.isEmpty { NSAccessibility.post(element: self, notification: .layoutChanged) }
        let t3 = CACurrentMediaTime()
        metrics.lastFlush = (t1 - t0) * 1000
        metrics.lastLayout = (t2 - t1) * 1000
        metrics.lastRender = (t3 - t2) * 1000
        metrics.elements = runtime.liveElements
        metrics.evaluations = runtime.stats.evaluations
        metrics.liveLayers = renderer.liveLayers
        metrics.createdLayers = renderer.createdLayers
        metrics.textLayouts = textSystem.layouts
        metrics.measures = layoutEngine.measureCount
        if !resumes.isEmpty {
            renderer.clearRowShifts()
            renderer.contentResiduals.removeAll(keepingCapacity: true)
            resumeNavigations(resumes)
        }
        if pendingReveal != nil { schedulePendingReveal() }
        traceGlideUpdate("end resumed=\(resumes.count)")
        committed = true
        if first, scheduled { scheduleFlush() }
        guard finishLazyRowRemovals(removed) else { return }
        onUpdate?(metrics)
        checkLoadMore()
    }

    private func realizeRevealedRows() {
        for fe in runtime.lazyForEaches where fe.layoutParentKind == .hlist {
            var p = fe.layoutParent?.layoutParent
            while let x = p, x.kind != .hscroll { p = x.layoutParent }
            if let strip = p, let id = strip.unrealisedRevealId { _ = runtime.realizeRow(withId: id, in: fe) }
        }
    }

    private func layoutShapingInParallel(_ size: CGSize) {
        var jobs: [(key: TextKey, widths: [CGFloat])] = []
        var owners: [Element] = []
        func collect(_ e: Element) {
            guard e.touched, !e.style.hidden else { return }
            if e.kind == .text, let k = textSystem.needsShaping(e), canShapeInBackground(k) {
                jobs.append((k, textSystem.learnedWidths(e.node)))
                owners.append(e)
            }
            e.children.forEach(collect)
        }
        collect(runtime.root)
        guard jobs.count >= TextSystem.parallelMinimum else {
            layoutEngine.layout(runtime.root, in: size)
            return
        }
        textSystem.prepare(jobs, attach: owners)
        textSystem.deferring = true
        layoutEngine.layout(runtime.root, in: size)
        textSystem.deferring = false
        let misses = textSystem.takeDeferred()
        guard !misses.isEmpty else { return }
        textSystem.prepare(misses.map { ($0.key, [$0.width]) })
        for m in misses { m.element.invalidateLayout() }
        layoutEngine.layout(runtime.root, in: size)
    }

    func syncNativesAfterPluginMove() {
        guard !natives.isEmpty || !fields.isEmpty else { return }
        syncFields(resizeOnly: true)
    }

    private func hasStableFollowedMediaGeometry(_ e: Element, id: ObjectIdentifier) -> Bool {
        if e.renderObject == nil { return renderer.contentFrame(e) != nil }
        guard let layer = e.renderObject as? LoomLayer, layer.hosted == nil,
              CATransform3DIsIdentity(layer.transform), layer.pressTransform == nil,
              composer?.hasTween(for: id) != true, revealSession?.row !== layer,
              !closingReveals.contains(where: { $0.row === layer }) else { return false }
        return layer.animation(forKey: LoomGlassTouch.key) == nil
    }

    private func syncFields(animation: Double = 0, resizeOnly: Bool = false, allowFollowedMediaSkip: Bool = false) {
        var walked = Set<ObjectIdentifier>()
        swap(&walked, &spareWalkedControls)
        swap(&walked, &renderer.walkedControls)
        defer {
            walked.removeAll(keepingCapacity: true)
            swap(&walked, &spareWalkedControls)
        }
        syncSprites()
        guard !renderer.controls.isEmpty || !natives.isEmpty || !fields.isEmpty || !mediaContainers.isEmpty || !reusableMedia.isEmpty || !lastLiveNatives.isEmpty else {
            renderer.followHub.deactivate()
            nativeAppearSuppressed = false
            return
        }
        let skipFollowedMedia = allowFollowedMediaSkip && !isLiveResizing
        var live = Set<ObjectIdentifier>()
        var liveNative = Set<ObjectIdentifier>()
        var placedContainers = Set<ObjectIdentifier>()
        if nativesFollowPaintOrder {
            let order = nativePaintOrder()
            orderNatives(order)
            nativeOrder = order
        }
        defer { nativeOrder = nil }
        var representatives: [ObjectIdentifier: Element] = [:]
        if !renderer.scrollRaised.isEmpty || mediaContainers.values.contains(where: { $0.document.raised != nil }) { syncScrollRaised(animation: animation) }
        if !pressedGlass.isEmpty { dropReleasedGlass() }
        for (id, e) in renderer.controls where renderer.nativeKinds.contains(e.kind) {
            if renderer.lifted != nil, renderer.isLifted(e) {
                liveNative.insert(id)
                continue
            }
            let presentationHost = renderer.presentationHost(for: e)
            if presentationHost == nil, skipFollowedMedia, mediaFollowsScroll, raisedView == nil, scrollRaisedViews.isEmpty, e.kind == .media, let control = natives[id],
               !walked.contains(id), let scrollId = followFast[id], let container = mediaContainers[scrollId],
               control.view.superview === container.document, hasStableFollowedMediaGeometry(e, id: id) {
                liveNative.insert(id)
                if representatives[scrollId] == nil { representatives[scrollId] = e }
                continue
            }
            let raisedParent = (presentationHost as NSView?) ?? (raisedView == nil && scrollRaisedViews.isEmpty ? nil : raisedParent(for: e))
            let container = (mediaFollowsScroll || hostedViewsFollowScroll) && raisedParent == nil ? mediaContainer(for: e, placed: &placedContainers) : nil
            let raisedSpace = presentationHost?.layer ?? (raisedParent as? LoomRaisedView)?.space
            guard e.kind == .media || e.kind.isFieldInput || e.kind == .colorPicker || makeNative != nil else { continue }
            let layerlessFrame = if let container {
                renderer.contentFrame(e, in: container.content)
            } else if let raisedSpace {
                renderer.contentFrame(e, convertedTo: raisedSpace)
            } else {
                renderer.contentFrameInRoot(e)
            }
            guard let measured = layerlessFrame ?? container.flatMap({ renderer.layerFrame(e, in: $0.content) }) ?? raisedSpace.flatMap({ renderer.layerFrame(e, in: $0) }) ?? renderer.layerFrameInRoot(e) else { continue }
            let pressedBy = pressedGlass.isEmpty ? nil : pressedGlass(over: e)
            var rect = pressedBy.map { unpressedFrame(measured, by: $0, in: container?.content) } ?? measured
            let scalesNative = nativesFollowAncestorScale && container == nil && raisedSpace == nil && raisedParent == nil && e.kind == .media && hasStaticScale(from: e)
            if scalesNative { rect = unposedFrameInRoot(e) }
            if natives[id] == nil, showPreview(e) { continue }
            liveNative.insert(id)
            let control: LoomNativeControl
            let created: Bool
            if let n = natives[id] {
                control = n
                created = false
            } else {
                guard trust == .app || natives.count < LoomRuntimeLimits.nativeViews else { continue }
                guard let n = attachNative(e, id: id, into: container?.view.document ?? raisedParent) else { continue }
                control = n
                created = true
                noteFollowCandidate(id, control)
            }
            if let container, control.view.superview !== container.view.document {
                noteFollowCandidate(id, control)
                container.view.document.addMedia(control.view)
            } else if let raisedParent, control.view.superview !== raisedParent {
                raisedParent.addSubview(control.view)
            } else if container == nil, raisedParent == nil, control.view.superview is LoomPresentationHost {
                addSubview(control.view)
            } else if container == nil, raisedParent == nil, raisedView != nil, control.view.superview === raisedView {
                addSubview(control.view, positioned: .below, relativeTo: raisedView)
            } else if container == nil, raisedParent == nil, !scrollRaisedViews.isEmpty, let from = control.view.superview as? LoomRaisedView, from !== raisedView {
                if let raisedView { addSubview(control.view, positioned: .below, relativeTo: raisedView) } else { addSubview(control.view) }
            } else if container == nil, raisedParent == nil, control.view.superview is LoomMediaScrollContainer.Document {
                if let raisedView { addSubview(control.view, positioned: .below, relativeTo: raisedView) } else { addSubview(control.view) }
            }
            let stampSize = layerlessFrame?.size ?? (e.kind == .media ? e.frame.size : .zero)
            let stamp = NativeStamp(style: e.styleStamp, theme: appliedTheme.identity, size: stampSize,
                                    listRow: tracksListMoveRows ? listMoveRowOwner(e) : nil)
            if created || !resizeOnly || nativeStamps[id] != stamp {
                nativeStamps[id] = stamp
                control.update(e, theme: appliedTheme, animated: !created)
            }
            let frame = control.frame(for: rect)
            if let framed = control as? LoomHostFramedControl {
                if !nativeExits.isEmpty { nativeExits[id] = nil }
                if created || hostSlots[id] != frame {
                    hostSlots[id] = frame
                    framed.slotChanged(frame)
                }
                continue
            }
            let motion = e.kind == .media && (container == nil || control.followsAncestorOpacity) ? LoomNativeMotion.owner(e) : nil
            let moveMotion = container == nil ? motion : nil
            let appears = container == nil || LoomView.drawsAppear(e)
            if let motion, motion.exit != nil {
                nativeExits[id] = motion
            } else if !nativeExits.isEmpty {
                nativeExits[id] = nil
            }
            if created {
                if control.followsAncestorOpacity { followStaticOpacity(control, e, container?.view) } else { resetFollowedOpacity(control.view) }
                if !control.followsAncestorMotion, let layer = control.view.layer { LoomNativeFollow.apply([:], to: layer, tracked: followedTargets) }
            }
            if created, committed, !nativeAppearSuppressed, let motion, appears, !lastLiveNatives.contains(id) {
                control.view.frame = frame
                motion.appear(control, springPivot: nativeAppearanceSpringPivot?(e, control.view))
            } else if control.view.frame != frame {
                if e.kind == .media, container == nil, nativeMovesFollowCurve || control is LoomNativeMotionControl {
                    let curve: LoomCurve? = created || renderer.tracking ? nil : animation > 0 ? renderer.flushCurve ?? LoomCurve(kind: .timing("easeOut"), duration: animation, delay: 0) : moveMotion?.curve
                    if let curve { suppressFollow(id, for: curve.duration + curve.delay) }
                    LoomNativeMotion.move(control, to: frame, curve: curve)
                } else if animation == 0, !created, let moveMotion {
                    suppressFollow(id, for: moveMotion.duration)
                    moveMotion.move(control.view, to: frame)
                } else if animation > 0, !created, let curve = renderer.flushCurve {
                    suppressFollow(id, for: curve.duration + curve.delay)
                    LoomNativeMotion.move(control, to: frame, curve: curve)
                } else if animation > 0 && !created {
                    suppressFollow(id, for: animation)
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = animation
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        ctx.allowsImplicitAnimation = true
                        control.view.animator().frame = frame
                    }
                } else {
                    control.view.frame = frame
                }
            }
            if nativesFollowAncestorScale, container == nil, raisedSpace == nil, raisedParent == nil, e.kind == .media, let layer = control.view.layer ?? { control.view.wantsLayer = true; return control.view.layer }() {
                setStaticScale(scalesNative ? staticScale(from: e, target: layer) : CATransform3DIdentity, on: layer)
            }
            if let pressedBy {
                pressedBy.views.add(control.view)
                followPress(control.view, pressedBy, spring: nil)
            }
            if e.kind == .media || e.kind == .colorPicker, container == nil || !mediaFollowsScroll { clipToRoundedAncestor(control.view, e, frame, in: presentationHost?.layer ?? container?.content, followsScroll: container != nil) }
            if e.kind == .media, mediaFollowsScroll, raisedView == nil, scrollRaisedViews.isEmpty, let container,
               control.view.superview === container.view.document, hasStableFollowedMediaGeometry(e, id: id) {
                var ancestor = e.parent
                while let parent = ancestor, parent.kind != .scroll, parent.renderObject == nil { ancestor = parent.parent }
                if let scroll = ancestor, scroll.kind == .scroll, mediaContainers[ObjectIdentifier(scroll)] === container.view {
                    followFast[id] = ObjectIdentifier(scroll)
                    continue
                }
            }
            followFast[id] = nil
        }
        for (scrollId, e) in representatives where !placedContainers.contains(scrollId) {
            if mediaContainer(for: e, placed: &placedContainers) == nil {
                followFast = followFast.filter { $0.value != scrollId }
                syncFields(animation: 0)
                return
            }
        }
        for (id, n) in natives where !liveNative.contains(id) {
            let exit = nativeExits.removeValue(forKey: id)
            if retainsFollowedMedia, n.view.superview is LoomMediaScrollContainer.Document, retainsFollowedMediaControl?(n) ?? true {
                resetFollowedOpacity(n.view)
                n.view.isHidden = true
            } else if let exit, committed, leavesVisibly(n.view), !natives.contains(where: { liveNative.contains($0.key) && $0.value.view === n.view }) {
                exit.leave(n.view, live: { [weak self] view in self?.natives.values.contains { $0.view === view } ?? false })
            } else {
                resetFollowedOpacity(n.view)
                n.view.removeFromSuperview()
            }
            retire(natives.removeValue(forKey: id))
            clipOwners[id] = nil
            followSuppressed[id] = nil
            nativeStamps[id] = nil
            if !hostSlots.isEmpty { hostSlots[id] = nil }
            followFast[id] = nil
        }
        lastLiveNatives = liveNative
        nativeAppearSuppressed = false
        if !scrollRaisedViews.isEmpty { placeScrollRaisedViews(&placedContainers) }
        syncNativeMotion()
        if !mediaContainers.isEmpty {
            for (id, c) in mediaContainers where !placedContainers.contains(id) && c.document.subviews.isEmpty {
                c.removeFromSuperview()
                mediaContainers[id] = nil
            }
        }
        if !reusableMedia.isEmpty {
            for (_, list) in reusableMedia {
                for control in list {
                    control.view.removeFromSuperview()
                    retire(control)
                }
            }
            reusableMedia = [:]
        }
        for (id, e) in renderer.controls where e.kind == .textField && !renderer.nativeKinds.contains(e.kind) {
            let raisedParent = raisedView == nil && scrollRaisedViews.isEmpty ? nil : raisedParent(for: e)
            let raisedSpace = (raisedParent as? LoomRaisedView)?.space
            let container = hostedViewsFollowScroll && raisedParent == nil ? mediaContainer(for: e, placed: &placedContainers) : nil
            guard let rect = container.flatMap({ renderer.layerFrame(e, in: $0.content) }) ?? raisedSpace.flatMap({ renderer.layerFrame(e, in: $0) }) ?? renderer.layerFrameInRoot(e) else { continue }
            live.insert(id)
            let field: NSTextField
            let created: Bool
            if let f = fields[id] {
                field = f
                created = false
            } else {
                guard trust == .app || fields.count < LoomRuntimeLimits.nativeViews else { continue }
                field = NSTextField()
                field.isBordered = false
                field.drawsBackground = false
                field.focusRingType = .none
                field.delegate = self
                field.cell?.usesSingleLineMode = true
                field.cell?.isScrollable = true
                retire(fields.updateValue(field, forKey: id))
                created = true
                attachFallbackSecret(e, field, id: id)
            }
            let multiline = LoomMultilineField.applies(e)
            if multiline != multilineFields.contains(id) {
                LoomMultilineField.configure(field, multiline: multiline)
                if multiline { multilineFields.insert(id) } else { multilineFields.remove(id) }
            }
            let parent: NSView = raisedParent ?? container?.view.document ?? self
            if field.superview !== parent {
                if parent === self, let raisedView { addSubview(field, positioned: .below, relativeTo: raisedView) } else { parent.addSubview(field) }
            }
            let stamp = NativeStamp(style: e.styleStamp, theme: appliedTheme.identity, size: .zero)
            let updatedField = created || !resizeOnly || nativeStamps[id] != stamp
            if updatedField {
                nativeStamps[id] = stamp
                field.identifier = NSUserInterfaceItemIdentifier(String(UInt(bitPattern: id.hashValue)))
                let font = appliedTheme.font(e.effectiveFont)
                if field.placeholderAttributedString?.string != e.style.placeholder {
                    field.placeholderAttributedString = NSAttributedString(string: e.style.placeholder, attributes: [.font: font, .foregroundColor: NSColor(cgColor: appliedTheme.color(nil, default: "secondary")) ?? .gray])
                }
                field.font = font
                field.textColor = NSColor(cgColor: appliedTheme.color(e.effectiveForeground, default: "text"))
                if e.style.secretField.isEmpty && field.stringValue != e.style.text && field.currentEditor() == nil { field.stringValue = e.style.text }
            }
            let r: CGRect
            if multiline {
                r = LoomMultilineField.frame(in: rect)
            } else {
                let h = !updatedField && field.frame.height > 0 ? field.frame.height : ceil(field.intrinsicContentSize.height)
                r = CGRect(x: rect.minX + 8, y: rect.minY + (rect.height - h) / 2, width: max(0, rect.width - 16), height: h)
            }
            if field.frame != r { field.frame = r }
        }
        for (id, f) in fields where !live.contains(id) {
            f.removeFromSuperview()
            retire(fields.removeValue(forKey: id))
            fallbackSecrets[id] = nil
            nativeStamps[id] = nil
            multilineFields.remove(id)
        }
    }

    func textField(for e: Element) -> NSTextField? { fields[ObjectIdentifier(e)] }

    private func clipToRoundedAncestor(_ view: NSView, _ e: Element, _ frame: CGRect, in content: CALayer? = nil, followsScroll: Bool = false) {
        var paths: [CGPath] = []
        var owners: [ObjectIdentifier] = []
        var ancestor = e.parent
        let flipsY = view.isFlipped != isFlipped
        while let candidate = ancestor {
            if followsScroll, candidate.kind == .scroll { break }
            ancestor = candidate.parent
            guard candidate.style.clip else { continue }
            var corners = LoomCornerRadii(candidate.style.corners, fallback: candidate.style.cornerRadius)
            let maximum = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) } ?? candidate.style.cornerRadius
            guard maximum > 0,
                  let rect = content.flatMap({ renderer.layerFrame(candidate, in: $0) }) ?? renderer.layerFrameInRoot(candidate) else { continue }
            let radius = corners?.masked == true ? maximum : min(maximum, min(rect.width, rect.height) / 2)
            guard !rect.insetBy(dx: radius, dy: 0).contains(frame), !rect.insetBy(dx: 0, dy: radius).contains(frame) else { continue }

            var local = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
            if flipsY {
                local.origin.y = frame.height - local.maxY
                if var flipped = corners {
                    (flipped.topLeading, flipped.bottomLeading) = (flipped.bottomLeading, flipped.topLeading)
                    (flipped.topTrailing, flipped.bottomTrailing) = (flipped.bottomTrailing, flipped.topTrailing)
                    corners = flipped
                }
            }
            paths.append(corners?.path(local) ?? CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil))
            owners.append(ObjectIdentifier(candidate))
        }
        clipOwners[ObjectIdentifier(e)] = owners.isEmpty ? nil : owners

        let maskName = LoomNativeFollow.clipMaskName
        guard !paths.isEmpty else {
            if view.layer?.mask?.name == maskName { view.layer?.mask = nil }
            return
        }
        view.wantsLayer = true
        guard let layer = view.layer, layer.mask == nil || layer.mask?.name == maskName else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var parent = layer
        for path in paths {
            let mask = (parent.mask as? CAShapeLayer) ?? CAShapeLayer()
            if parent.mask !== mask {
                mask.name = maskName
                parent.mask = mask
            }
            mask.frame = CGRect(origin: .zero, size: frame.size)
            if mask.path != path { mask.path = path }
            parent = mask
        }
        if parent.mask?.name == maskName { parent.mask = nil }
        CATransaction.commit()
    }

    private func retire(_ control: AnyObject?) {
        guard let control else { return }
        if retiredControls.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.releaseRetiredControls() }
        }
        retiredControls.append(control)
    }

    private func releaseRetiredControls() {
        let released = retiredControls
        retiredControls = []
        withExtendedLifetime(released) {}
    }

    private func attachNative(_ e: Element, id: ObjectIdentifier, into container: NSView? = nil) -> LoomNativeControl? {
        guard let n = makeControl(e, { [weak self, weak e] value in
            guard let self = self, let e = e else { return }
            self.nativeChanged(e, value)
        }) else { return nil }
        retire(natives.updateValue(n, forKey: id))
        if let playback = n as? LoomNativePlaybackControl, renderer.nativePlayback[ObjectIdentifier(playback)] == nil {
            renderer.nativePlayback[ObjectIdentifier(playback)] = NativePlayback(playback)
            renderer.inlineMediaAdded()
        }
        if let input = n as? LoomNativeTextInput {
            input.onSubmit = { [weak self, weak e] text in
                guard let self = self, let e = e else { return }
                if !e.style.secretField.isEmpty {
                    self.performSecretSubmit(e, text)
                    return
                }
                guard let a = e.style.onTap else { return }
                self.runtime.perform(action: a, on: e, arguments: [.string(text)])
            }
            attachSecretField(e, n)
        }
        if let search = n as? LoomSearchFieldControl {
            search.onFocus = { [weak self, weak e] focused, responder, animated in
                guard let self = self, let e = e, let a = e.style.onFocus else { return }
                self.flushingNow { self.runtime.perform(action: a, on: e, arguments: [.bool(focused), .bool(responder), .bool(animated)]) }
            }
        }
        let parent = container ?? self
        if n.view.superview !== parent {
            if let document = parent as? LoomMediaScrollContainer.Document {
                document.addMedia(n.view)
            } else if parent === self, let order = nativeOrder, let index = order[id], let (neighbour, above) = paintNeighbour(index, order: order, excluding: n.view) {
                addSubview(n.view, positioned: above ? .above : .below, relativeTo: neighbour)
            } else {
                parent.addSubview(n.view)
            }
        }
        return n
    }

    private func nativePaintOrder() -> [ObjectIdentifier: Int] {
        var order: [ObjectIdentifier: Int] = [:]
        func walk(_ e: Element) {
            if renderer.nativeKinds.contains(e.kind) { order[ObjectIdentifier(e)] = order.count }
            let children = e.children
            if children.contains(where: { $0.style.zIndex != 0 }) {
                for c in children.enumerated().sorted(by: { ($0.element.style.zIndex, $0.offset) < ($1.element.style.zIndex, $1.offset) }) { walk(c.element) }
            } else {
                for c in children { walk(c) }
            }
        }
        walk(runtime.root)
        return order
    }

    private func forEachPlacedNative(_ order: [ObjectIdentifier: Int], excluding: NSView? = nil, _ visit: (Int, NSView) -> Void) {
        var seen = Set<ObjectIdentifier>()
        for (id, native) in natives where native.view.superview === self && native.view !== excluding {
            guard let index = order[id], seen.insert(ObjectIdentifier(native.view)).inserted else { continue }
            visit(index, native.view)
        }
    }

    private func paintNeighbour(_ index: Int, order: [ObjectIdentifier: Int], excluding: NSView) -> (NSView, Bool)? {
        var after: (index: Int, view: NSView)?
        var before: (index: Int, view: NSView)?
        forEachPlacedNative(order, excluding: excluding) { rank, view in
            if rank > index {
                if rank < (after?.index ?? Int.max) { after = (rank, view) }
            } else if rank > (before?.index ?? -1) {
                before = (rank, view)
            }
        }
        if let after { return (after.view, false) }
        return before.map { ($0.view, true) }
    }

    private func orderNatives(_ order: [ObjectIdentifier: Int]) {
        var wanted: [(index: Int, view: NSView)] = []
        forEachPlacedNative(order) { wanted.append(($0, $1)) }
        wanted.sort { $0.index < $1.index }
        guard wanted.count > 1 else { return }
        let current = subviews
        let members = Set(wanted.map { ObjectIdentifier($0.view) })
        let slots = current.indices.filter { members.contains(ObjectIdentifier(current[$0])) }
        guard zip(slots, wanted).contains(where: { current[$0.0] !== $0.1.view }) else { return }
        var ranks: [ObjectIdentifier: Int] = [:]
        for (i, v) in current.enumerated() { ranks[ObjectIdentifier(v)] = i }
        for (slot, item) in zip(slots, wanted) { ranks[ObjectIdentifier(item.view)] = slot }
        withUnsafeMutablePointer(to: &ranks) { pointer in
            sortSubviews({ a, b, context in
                guard let ranks = context?.assumingMemoryBound(to: [ObjectIdentifier: Int].self).pointee else { return .orderedSame }
                let x = ranks[ObjectIdentifier(a)] ?? 0, y = ranks[ObjectIdentifier(b)] ?? 0
                return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
            }, context: pointer)
        }
    }

    private func showPreview(_ e: Element) -> Bool {
        guard e.kind == .textField, let preview = previewNative, let layer = e.renderObject as? FieldLayer else { return false }
        let key = FieldLayer.Key(text: e.style.text, placeholder: e.style.placeholder, secure: e.style.secure, foreground: appliedTheme.color(e.effectiveForeground, default: "text"), size: layer.bounds.size, scale: renderer.scale)
        if layer.previewKey == key { return true }
        guard let p = preview(e, layer.bounds.size, renderer.scale) else {
            if layer.previewKey != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.clearPreview()
                CATransaction.commit()
            }
            return false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.show(p, key: key)
        CATransaction.commit()
        return true
    }

    @discardableResult
    func materialize(_ e: Element) -> LoomNativeControl? {
        let id = ObjectIdentifier(e)
        if let n = natives[id] { return n }
        guard renderer.nativeKinds.contains(e.kind), makeNative != nil || e.kind.isFieldInput, renderer.controls[id] != nil, let rect = renderer.layerFrameInRoot(e), let n = attachNative(e, id: id) else { return nil }
        n.update(e, theme: appliedTheme, animated: false)
        if let framed = n as? LoomHostFramedControl {
            let frame = n.frame(for: rect)
            hostSlots[id] = frame
            framed.slotChanged(frame)
        } else {
            n.view.frame = n.frame(for: rect)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (e.renderObject as? FieldLayer)?.clearPreview()
        CATransaction.commit()
        return n
    }

    func materializedInput(_ e: Element) -> LoomNativeTextInput? { materialize(e) as? LoomNativeTextInput }

    func lazyField(at p: CGPoint) -> Element? {
        for (_, e) in renderer.controls where e.kind == .textField {
            guard let layer = e.renderObject as? FieldLayer, let frame = layer.previewFrame else { continue }
            if layer.convert(frame, to: content).contains(p) { return e }
        }
        return nil
    }

    public var hasTextInput: Bool {
        if scheduled { update(force: false) }
        return !fields.isEmpty || renderer.controls.values.contains { ($0.kind == .textField && renderer.nativeKinds.contains(.textField)) || $0.kind.isFieldInput }
    }

    public var hasEnteredText: Bool {
        if scheduled { update(force: false) }
        if fields.values.contains(where: { !$0.stringValue.isEmpty }) { return true }
        return renderer.controls.values.contains { $0.kind == .textField && !$0.style.text.isEmpty }
    }

    private var fieldHeights: [ObjectIdentifier: CGFloat] = [:]

    private func fieldHeightsChanged() -> Bool {
        var changed = false
        for (id, e) in renderer.controls where e.kind == .textField {
            let h = e.frame.height
            if let old = fieldHeights[id], old != h { changed = true }
            fieldHeights[id] = h
        }
        if fieldHeights.count > renderer.controls.count { fieldHeights = fieldHeights.filter { renderer.controls[$0.key] != nil } }
        return changed
    }

    func nativeInput(for e: Element) -> LoomNativeTextInput? { natives[ObjectIdentifier(e)] as? LoomNativeTextInput }

    public func element(id: String) -> Element? {
        element(id: id, within: runtime.root)
    }

    public func element(id: String, within root: Element) -> Element? {
        func visit(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let found = visit(child) { return found }
            }
            return nil
        }
        return visit(root)
    }

    private func textInputElement(id: String) -> Element? {
        guard let e = element(id: id) else { return nil }
        if e.kind == .textField || e.kind.isFieldInput { return e }
        var found: Element?
        e.forEachDescendant { d in if found == nil, d.kind == .textField || d.kind == .searchField { found = d } }
        return found
    }

    @discardableResult
    public func focusField(id: String) -> Bool {
        if scheduled { update(force: false) }
        guard let e = textInputElement(id: id) else { return false }
        if let input = materializedInput(e), let responder = input.responder {
            return window?.makeFirstResponder(responder) ?? false
        }
        if let field = textField(for: e) { return window?.makeFirstResponder(field) ?? false }
        return false
    }

    public func textInputResponder(id: String) -> NSResponder? {
        if scheduled { update(force: false) }
        if let e = element(id: id), let responder = (nativeInput(for: e) ?? materializedInput(e))?.responder { return responder }
        guard let e = textInputElement(id: id) else { return nil }
        return materializedInput(e)?.responder ?? textField(for: e)
    }

    public var focusedFieldId: String? {
        focusedFieldElement.flatMap { fieldId($0) }
    }

    private var focusedFieldElement: Element? {
        guard let first = window?.firstResponder else { return nil }
        let firstView = first as? NSView
        for (id, n) in natives {
            guard let input = n as? LoomNativeTextInput, let e = renderer.controls[id], e.kind == .textField || e.kind == .searchField else { continue }
            if input.responder === first || firstView?.isDescendant(of: input.view) == true { return e }
        }
        for (id, field) in fields where field === first || field.currentEditor() === first {
            if let e = renderer.controls[id] { return e }
        }
        return nil
    }

    private func fieldId(_ e: Element) -> String? {
        var x: Element? = e
        while let c = x {
            if !c.style.id.isEmpty { return c.style.id }
            x = c.parent
        }
        return nil
    }

    public func passEvent() {
        eventPassed = true
    }

    @discardableResult
    public func handleTaking(_ name: String, _ arguments: [Value] = []) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == name }) else { return false }
        let outer = eventPassed
        eventPassed = false
        let taken = handle(name, arguments) && !eventPassed
        eventPassed = outer
        return taken
    }

    public func fieldKey(_ name: String, send: Bool) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == "fieldKey" }), let id = focusedFieldId else { return false }
        return handleTaking("fieldKey", [.string(name), .string(id), .bool(send)])
    }

    public func paste(_ text: String) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == "paste" }), let id = focusedFieldId else { return false }
        return handleTaking("paste", [.string(id), .string(focusedFieldIsSecret ? "" : text)])
    }

    private var focusedFieldIsSecret: Bool {
        focusedFieldElement.map { !$0.style.secretField.isEmpty } ?? false
    }

    public func firstTextInputResponder() -> NSResponder? {
        if scheduled { update(force: false) }
        guard hasTextInput else { return nil }
        var found: NSResponder?
        func visit(_ e: Element) {
            if found != nil { return }
            if e.kind == .textField || e.kind.isFieldInput {
                found = materializedInput(e)?.responder ?? textField(for: e)
                if found != nil { return }
            }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return found
    }

    public func shake(id: String, silent: Bool = false) {
        if scheduled { update(force: false) }
        guard let e = textInputElement(id: id) else {
            shakeElement(id: id)
            return
        }
        if let input = materializedInput(e) {
            if e.kind == .timePicker, let layer = e.renderObject as? CALayer { LoomView.addShake(to: layer) }
            if silent { input.shake(silent: true) } else { input.shake() }
        } else if !silent {
            NSSound.beep()
        }
    }

    private func shakeElement(id: String) {
        guard let layer = element(id: id)?.renderObject as? CALayer else {
            NSSound.beep()
            return
        }
        LoomView.addShake(to: layer)
        NSSound.beep()
    }

    public func shakeWhole(id: String) {
        if scheduled { update(force: false) }
        guard let container = element(id: id) else {
            NSSound.beep()
            return
        }
        func shakeLayers(_ e: Element) {
            if let layer = e.renderObject as? CALayer {
                LoomView.addShake(to: layer)
            } else {
                e.children.forEach(shakeLayers)
            }
        }
        shakeLayers(container)
        for (key, control) in natives {
            guard let e = renderer.controls[key] else { continue }
            var p: Element? = e
            while let x = p, x !== container { p = x.parent }
            guard p != nil else { continue }
            if control.view.layer == nil { control.view.wantsLayer = true }
            if let viewLayer = control.view.layer { LoomView.addShake(to: viewLayer) }
        }
        NSSound.beep()
    }

    static func addShake(to layer: CALayer) {
        let a: CGFloat = 3
        let animation = CABasicAnimation(keyPath: "position")
        animation.duration = 0.04
        animation.repeatCount = 4
        animation.autoreverses = true
        animation.isRemovedOnCompletion = true
        animation.fromValue = NSValue(point: NSPoint(x: layer.position.x - a, y: layer.position.y))
        animation.toValue = NSValue(point: NSPoint(x: layer.position.x + a, y: layer.position.y))
        layer.add(animation, forKey: "position")
    }

    private func focusTextInput(near e: Element) -> Bool {
        func find(_ x: Element, depth: Int) -> Element? {
            if x.kind == .textField || (x.kind.isFieldInput && x.kind != .timePicker && x.kind != .codeField) { return x }
            guard depth > 0 else { return nil }
            for c in x.children { if let f = find(c, depth: depth - 1) { return f } }
            return nil
        }
        var candidate: Element? = e
        for _ in 0..<2 {
            guard let x = candidate else { break }
            if let f = find(x, depth: 2), let input = materializedInput(f), let responder = input.responder {
                if window?.firstResponder !== responder { window?.makeFirstResponder(responder) }
                return true
            }
            candidate = x.parent
        }
        return false
    }

    public static func renderLayerWithoutMask(_ layer: CALayer, in context: CGContext) {
        guard let mask = layer.mask else {
            layer.render(in: context)
            return
        }
        if let layer = layer as? LoomLayer {
            layer.renderWithoutMask(in: context)
        } else {
            layer.mask = nil
            layer.render(in: context)
            layer.mask = mask
        }
    }

    public func nativeView(for e: Element) -> NSView? { natives[ObjectIdentifier(e)]?.view }

    func nativeControl(for e: Element) -> LoomNativeControl? { natives[ObjectIdentifier(e)] }

    public func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, let (id, _) = fields.first(where: { $0.value === f }), let e = renderer.controls[id] else { return }
        if !e.style.secretField.isEmpty {
            performSecretEdit(e, .string(f.stringValue))
            return
        }
        runtime.writeBinding(e, .string(f.stringValue))
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if !multilineFields.isEmpty, let (id, _) = fields.first(where: { $0.value === control }), multilineFields.contains(id),
           LoomMultilineField.insertsNewline(selector, modifiers: NSApp.currentEvent?.modifierFlags ?? []) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        guard selector == #selector(NSResponder.insertNewline(_:)), let (id, _) = fields.first(where: { $0.value === control }), let e = renderer.controls[id] else { return false }
        if !e.style.secretField.isEmpty {
            performSecretSubmit(e, (control as? NSTextField)?.stringValue ?? "")
            return true
        }
        if let a = e.style.onTap { runtime.perform(action: a, on: e, arguments: [.string((control as? NSTextField)?.stringValue ?? "")]) }
        return true
    }

    func isInteractive(_ e: Element) -> Bool {
        if e.style.disabled && e.style.onTap == nil { return false }
        switch e.kind {
        case .toggle: return e.style.binding != nil || e.style.onTap != nil || (e.style.onChange != nil && !renderer.nativeKinds.contains(.toggle))
        case .slider: return e.style.binding != nil || e.style.onChange != nil
        case .segments: return !e.style.disabled && !renderer.nativeKinds.contains(.segments)
        case .pieChart: return true
        case .chart, .chartPreview, .chartLegend: return !e.style.disabled
        case .button: return !e.style.disabled
        default: return e.style.onTap != nil || e.style.onLongPress != nil
        }
    }

    func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)? {
        if let pointer = pointerHits, e === runtime.root, pointer.point == p {
            for h in pointer.hits where match(h.0) { return h }
            return nil
        }
        if hitTransforms { return walkHitMapped(e, p) { x, _ in match(x) } }
        if hitPosing { return walkPosingHit(e, p, true) { x, _ in match(x) } }
        return walkHit(e, p) { x, _ in match(x) }
    }

    private func walkHitMapped(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        var p = p
        if let t = composer?.hitTransform(e) {
            p = LoomView.untransform(p, t, e.frame)
        } else if e.hitFlags & LoomView.hitPosed != 0, !e.kind.isTransparent {
            guard let q = LoomView.unpose(e, p) else { return nil }
            p = q
        }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walkHitMapped(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), match) { return r }
            if e.isLazy, let window = LoomView.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walkHitMapped(c, p, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walkHitMapped(c, p, match) { return r } }
            return nil
        }
        let inside = e.frame.contains(p)
        guard inside || LoomView.escapesFrame(e) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        if let m = composer?.contentTransform(e) { local = local.applying(m) }
        for c in hitChildren(e).reversed() { if let r = walkHitMapped(c, local, match) { return r } }
        return inside && match(e, own) ? (e, own) : nil
    }

    @inline(__always) func ordersHitsByDepth(_ element: Element) -> Bool {
        guard let hitTestDepthContainerID, trust == .app else { return false }
        return element.style.id == hitTestDepthContainerID
    }

    @inline(__always) func hitChildren(_ e: Element) -> [Element] {
        let children = renderer.pagers && e.isPager ? e.layoutChildren.filter { e.pageAttached($0) } : e.kind == .fits ? e.children.filter { e.hostsChosenAlternative($0) } : e.children
        guard ordersHitsByDepth(e),
              !zip(children, children.dropFirst()).allSatisfy({ $0.style.zIndex <= $1.style.zIndex }) else { return children }
        return children.enumerated().sorted { lhs, rhs in
            let left = lhs.element.style.zIndex
            let right = rhs.element.style.zIndex
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    private func walkHit(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walkHit(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), match) { return r }
            if e.isLazy, let window = LoomView.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walkHit(c, p, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walkHit(c, p, match) { return r } }
            return nil
        }
        guard e.frame.contains(p) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        for c in hitChildren(e).reversed() { if let r = walkHit(c, local, match) { return r } }
        return match(e, own) ? (e, own) : nil
    }

    private func walkPosingHit(_ e: Element, _ p: CGPoint, _ careful: Bool, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walkPosingHit(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), careful, match) { return r }
            if e.isLazy, let window = LoomView.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walkPosingHit(c, p, careful, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walkPosingHit(c, p, careful, match) { return r } }
            return nil
        }
        var p = p
        let flags = careful ? e.hitFlags : 0
        if flags & LoomView.hitPosed != 0 {
            guard let q = LoomView.unpose(e, p) else { return nil }
            p = q
        }
        let inside = e.frame.contains(p)
        guard inside || (flags & LoomView.hitEscapes != 0 && LoomView.escapesFrame(e)) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        let kids = (careful ? flags : e.hitFlags) & LoomView.hitMovedChild != 0
        for c in hitChildren(e).reversed() { if let r = walkPosingHit(c, local, kids, match) { return r } }
        return inside && match(e, own) ? (e, own) : nil
    }

    private var hitPosing: Bool { runtime.root.hitFlags & LoomView.hitPosedBelow != 0 }

    private func activeTextInteractionOccluder() -> String? {
        guard let id = textInteractionOccluderID, !id.isEmpty, trust == .app else { return nil }
        return id
    }

    private func hitTextInteraction(at point: CGPoint, occluder id: String, matching match: (Element) -> Bool) -> (Element, CGPoint)? {
        hit(runtime.root, point) { $0.style.id == id || match($0) }
    }

    func hitTextInteraction(at point: CGPoint, matching match: (Element) -> Bool,
                            whenOccluded fallback: ((Element) -> Bool)? = nil) -> (Element, CGPoint)? {
        guard let occluder = activeTextInteractionOccluder() else { return hit(runtime.root, point, match) }
        guard let target = hitTextInteraction(at: point, occluder: occluder, matching: match) else { return nil }
        if match(target.0) { return target }
        return fallback.flatMap { hit(runtime.root, point, $0) }
    }

    func isTextInteractionOccluded(at point: CGPoint, matching match: (Element) -> Bool) -> Bool {
        guard let occluder = activeTextInteractionOccluder(),
              let target = hitTextInteraction(at: point, occluder: occluder, matching: match) else { return false }
        return !match(target.0)
    }

    private var pointerHits: (point: CGPoint, hits: [(Element, CGPoint)])?

    func withPointerHits(at p: CGPoint, _ body: () -> Void) {
        var hits: [(Element, CGPoint)] = []
        if hitTransforms {
            _ = walkHitMapped(runtime.root, p) { e, local in
                hits.append((e, local))
                return false
            }
        } else if hitPosing {
            _ = walkPosingHit(runtime.root, p, true) { e, local in
                hits.append((e, local))
                return false
            }
        } else {
            _ = walkHit(runtime.root, p) { e, local in
                hits.append((e, local))
                return false
            }
        }
        pointerHits = (p, hits)
        body()
        pointerHits = nil
    }

    static func lazyHitWindow(_ e: Element, _ p: CGPoint) -> Range<Int>? {
        let offsets = e.rowOffsets
        guard e.children.count > 8, offsets.count == e.rowCount, !offsets.isEmpty else { return nil }
        let horizontal = e.layoutParentKind == .hlist
        let pad = (horizontal ? e.layoutParent?.style.padding.leading : e.layoutParent?.style.padding.top) ?? 0
        let y = (horizontal ? p.x : p.y) - pad
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] <= y { a = m + 1 } else { b = m }
        }
        if e.isLazyGrid {
            let row = e.gridRowStart(max(0, a - 1))
            return (row > 0 ? e.gridRowStart(row - 1) : 0)..<min(offsets.count, a + 1)
        }
        return max(0, a - 2)..<min(offsets.count, a + 1)
    }

    private func pressTarget(_ e: Element) -> (CALayer, Float)? {
        if let l = e.renderObject as? CALayer { return (l, Float(e.style.opacity)) }
        return nil
    }

    struct ToggleDrag {
        weak var element: Element?
        let start: CGPoint
        let initial: Bool
        var dragged = false
    }

    private func liftToggle(at p: CGPoint) {
        guard let (t, _) = hit(runtime.root, p, { $0.kind == .toggle && !$0.style.disabled }), let l = t.renderObject as? ToggleLayer else { return }
        l.setLifted(true)
        liftedToggle = l
        toggleDrag = ToggleDrag(element: t, start: p, initial: l.isOn)
        installToggleEscape()
    }

    private func dropToggle() {
        liftedToggle?.setDragOffset(0, animated: true)
        liftedToggle?.setLifted(false)
        liftedToggle = nil
        toggleDrag = nil
        removeToggleEscape()
    }

    private func dragToggle(to p: CGPoint) -> Bool {
        guard var d = toggleDrag, let l = liftedToggle else { return false }
        let dx = p.x - d.start.x
        d.dragged = d.dragged || hypot(dx, p.y - d.start.y) >= 3
        toggleDrag = d
        guard d.dragged else { return true }
        let travel = max(l.travel, 0.001)
        let position = (d.initial ? 1 : 0) + dx / travel
        let snapped = position == 0.5 ? d.initial : position > 0.5
        let displacement = (position - (snapped ? 1 : 0)) * travel
        let limit = 3 * l.unit
        l.setDragOffset(limit > 0 ? displacement / (abs(displacement) + limit) * limit : 0)
        if snapped != l.isOn { l.move(to: snapped, animated: true) }
        return true
    }

    @discardableResult
    func cancelToggleDrag() -> Bool {
        guard let d = toggleDrag, let l = liftedToggle else { return false }
        l.setDragOffset(0)
        if let e = d.element { l.move(to: e.style.value != 0, animated: false) }
        l.setLifted(false, animated: false)
        liftedToggle = nil
        toggleDrag = nil
        removeToggleEscape()
        longPress?.cancel()
        longPress = nil
        if let e = pressed {
            pressed = nil
            firedOnPress = false
            setPressed(e, false)
        }
        return true
    }

    private func installToggleEscape() {
        guard toggleEscape == nil, window != nil else { return }
        toggleEscape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53, self.cancelToggleDrag() else { return event }
            return nil
        }
    }

    private func removeToggleEscape() {
        if let m = toggleEscape {
            NSEvent.removeMonitor(m)
            toggleEscape = nil
        }
    }

    private func applyStateBackground(_ e: Element, pressed on: Bool) {
        guard let l = e.renderObject as? CALayer else { return }
        let color = renderer.stateBackground(e, pressed: on, hovered: hovered === e)
        guard l.backgroundColor != color else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.backgroundColor = color
        if e.style.animation > 0 {
            let a = CABasicAnimation(keyPath: "backgroundColor")
            a.duration = e.style.animation
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(a, forKey: "backgroundColor")
        }
        CATransaction.commit()
    }

    private func setHovered(_ e: Element?) {
        guard hovered !== e else { return }
        let old = hovered
        hovered = e
        renderer.hoverBackground = e
        if let old = old, old.renderObject != nil { applyStateBackground(old, pressed: pressed === old) }
        if let e = e { applyStateBackground(e, pressed: pressed === e) }
    }

    private func updateHover(_ p: CGPoint?) {
        if runtime.hoverHandlers { updateHoverHandler(p) }
        if runtime.scrubHandlers { updateScrubHover(p) }
        updateStateHover(p)
        guard let p = p, let (e, _) = hit(runtime.root, p, { $0.style.hoverColor != nil && !$0.style.disabled }) else {
            setHovered(nil)
            return
        }
        setHovered(e)
    }

    private func updateHoverHandler(_ p: CGPoint?) {
        let e = p.flatMap { hit(runtime.root, $0, { $0.style.onHover != nil && !$0.style.disabled })?.0 }
        guard hoverHandler !== e else { return }
        let old = hoverHandler
        hoverHandler = e
        if let old = old, let action = old.style.onHover { runtime.perform(action: action, on: old, arguments: [.bool(false)]) }
        if let e = e, let action = e.style.onHover { runtime.perform(action: action, on: e, arguments: [.bool(true)]) }
    }

    private func updateStateHover(_ p: CGPoint?) {
        let targets = renderer.statefulTargets
        var target: Element? = nil
        if let p = p, targets.count > 0, let (e, _) = hit(runtime.root, p, { targets.contains($0) && !$0.style.disabled }) { target = e }
        guard renderer.hoverTarget !== target else { return }
        let old = renderer.hoverTarget
        renderer.hoverTarget = target
        renderer.applyStateContent(old)
        renderer.applyStateContent(target)
    }

    private func setPressed(_ e: Element?, _ on: Bool) {
        guard let e = e, e.kind != .toggle, e.kind != .slider else { return }
        if (renderer.pressTarget === e) != on {
            renderer.pressTarget = on ? e : nil
            if renderer.statefulTargets.contains(e) { renderer.applyStateContent(e) }
        }
        let colored = e.style.pressColor != nil || e.style.hoverColor != nil
        if colored { applyStateBackground(e, pressed: on) }
        if LoomGlassTouch.target(e) != nil { return }
        if e.style.pressScale != 1 {
            if scalesHostLayerOnPress, let layer {
                LoomView.pressScale(layer, e.style.pressScale, on, hostBackingScale: renderer.scale)
                return
            }
            if let l = e.renderObject as? CALayer {
                LoomView.pressScale(l, e.style.pressScale, on)
                if !renderer.liveGlassGroups.isEmpty { renderer.pressGlassGroups(l, scale: e.style.pressScale, on: on) }
                return
            }
        }
        if colored || e.style.pressOpacity >= 1 { return }
        let dim = Float(e.style.pressOpacity)
        guard let (l, base) = pressTarget(e) else {
            for c in e.children { setPressedChildren(c, on) }
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(on ? 0.05 : 0.2)
        l.opacity = on ? base * dim : base
        CATransaction.commit()
    }

    private func beginGlassPress(_ e: Element, _ p: CGPoint) {
        endGlassPress(animated: false)
        guard !e.style.disabled else { return }
        guard let g = LoomGlassTouch.target(e) else {
            guard let externalGlassPress else { return }
            let touch = LoomGlassTouch(element: e, start: p, external: externalGlassPress)
            if touch.update(p, tracking: true, animated: true) { glassPress = touch }
            return
        }
        guard !g.style.disabled else { return }
        let touch = LoomGlassTouch(element: g, start: p)
        touch.view = self
        glassPress = touch
        touch.update(p, tracking: true, animated: true)
    }

    func endGlassPress(animated: Bool) {
        guard let g = glassPress else { return }
        glassPress = nil
        g.update(g.start, tracking: false, animated: animated)
        if let e = g.element { pressedGlass[ObjectIdentifier(e)] = nil }
    }

    private func windowPointerHit(_ target: Element, in press: WindowPointerPress) -> (cursor: CGPoint, local: CGPoint)? {
        guard let pressWindow = press.window, window === pressWindow, !isHiddenOrHasHiddenAncestor,
              !target.style.disabled, let contentView = pressWindow.contentView else { return nil }
        let cursor = pressWindow.mouseLocationOutsideOfEventStream
        let point = convert(cursor, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let contentPoint = contentView.superview?.convert(cursor, from: nil) ?? cursor
        guard contentView.hitTest(contentPoint) === self, let local = pressedHit(target, at: point) else { return nil }
        return (cursor, local)
    }

    private func scheduleLongPress(_ e: Element, at p: CGPoint, windowPoint: CGPoint) {
        longPress?.cancel()
        firedLongPress = false
        guard e.style.onLongPress != nil, !e.style.disabled else { longPress = nil; return }
        pressPoint = p
        pointer = p
        let windowPress = windowPointerPress
        let item = DispatchWorkItem { [weak self, weak e] in
            guard let self = self, let e = e, self.pressed === e, let action = e.style.onLongPress else { return }
            if let windowPress {
                guard self.windowPointerPress === windowPress,
                      let hit = self.windowPointerHit(e, in: windowPress) else { return }
                let tolerance = CGRect(x: hit.cursor.x - 2, y: hit.cursor.y - 2, width: 4, height: 4)
                guard NSPointInRect(windowPoint, tolerance) else { return }
            } else {
                guard abs(self.pointer.x - self.pressPoint.x) <= 2, abs(self.pointer.y - self.pressPoint.y) <= 2 else { return }
            }
            self.firedLongPress = true
            self.runtime.perform(action: action, on: e)
        }
        longPress = item
        LoomView.scheduleLongPressWork(LoomView.longPressDelay, item)
    }

    public static var longPressDelay: Double = 0.35
    static var scheduleLongPressWork: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancelPressForReorder() {
        longPress?.cancel()
        longPress = nil
        guard let e = pressed else { return }
        pressed = nil
        firedOnPress = false
        setPressed(e, false)
    }
    private var glassPress: LoomGlassTouch?
    public var externalGlassPress: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    private var pressPoint: CGPoint = .zero
    private var pointer: CGPoint = .zero

    static let pressScaleKey = "loom.pressScale"

    static func pressScale(_ l: CALayer, _ scale: CGFloat, _ on: Bool, hostBackingScale: CGFloat? = nil) {
        let current = l.animation(forKey: pressScaleKey)
        let down = current.map { !$0.isRemovedOnCompletion } ?? false
        if on == down || (!on && current == nil) { return }
        if l.edgeAntialiasingMask != [] { l.edgeAntialiasingMask = [] }
        let a = CASpringAnimation(keyPath: hostBackingScale == nil ? "transform.scale" : "transform")
        a.mass = 5
        a.stiffness = 900
        a.damping = 88
        a.duration = a.settlingDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.speed = Float(a.duration / 0.3)
        let from = on ? 1 : scale
        let to = on ? scale : 1
        if let hostBackingScale {
            let center = CGPoint(
                x: floor(l.bounds.width * hostBackingScale / 2) / hostBackingScale - l.bounds.width * l.anchorPoint.x,
                y: floor(l.bounds.height * hostBackingScale / 2) / hostBackingScale - l.bounds.height * l.anchorPoint.y
            )
            func transform(_ scale: CGFloat) -> NSValue {
                NSValue(caTransform3D: CATransform3DMakeAffineTransform(CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale, tx: center.x * (1 - scale), ty: center.y * (1 - scale)
                )))
            }
            a.fromValue = transform(from)
            a.toValue = transform(to)
        } else {
            a.fromValue = from
            a.toValue = to
        }
        a.isRemovedOnCompletion = !on
        a.fillMode = .forwards
        l.add(a, forKey: pressScaleKey)
    }

    private func setPressedChildren(_ e: Element, _ on: Bool) {
        if let l = e.renderObject as? CALayer {
            CATransaction.begin()
            CATransaction.setAnimationDuration(on ? 0.05 : 0.2)
            l.opacity = on ? Float(e.style.opacity) * 0.6 : Float(e.style.opacity)
            CATransaction.commit()
            return
        }
        for c in e.children { setPressedChildren(c, on) }
    }

    public internal(set) var menuEvent: NSEvent?
    public var textMenu: LoomTextMenuPresenter?
    public var selectionOnlyTextMenu: ((Element) -> Bool)?
    public var textSelectionColor: ((Element) -> CGColor?)?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?
    public var originalTextForCopy: ((Element) -> NSAttributedString?)?
    public var preservesTextSelectionOnPress: ((Element, Element) -> Bool)?
    private weak var liftedToggle: ToggleLayer?
    private var toggleDrag: ToggleDrag?
    private var toggleEscape: Any?

    func menuTarget(_ e: Element) -> Element? {
        var p: Element? = e
        while let x = p {
            if x.style.onMenu != nil { return x }
            p = x.parent
        }
        return nil
    }

    func frameInRoot(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.parent
        while let x = p {
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
            }
            p = x.parent
        }
        return r
    }

    @discardableResult
    func openMenu(_ e: Element, event: NSEvent) -> Bool {
        guard let a = e.style.onMenu else { return false }
        menuEvent = event
        defer { menuEvent = nil }
        runtime.perform(action: a, on: e, arguments: e.style.menuPoint ? menuPointArguments(e, event) : [])
        return true
    }

    func openMenuForAccessibility(_ e: Element) -> Bool {
        guard let initialTarget = menuTarget(e), let window = window else { return false }
        let target: Element
        if wantsAccessibilityRowProxy(e) {
            guard prepareAccessibilityRowAction(e), let liveTarget = menuTarget(e) else { return false }
            target = liveTarget
        } else {
            target = initialTarget
        }
        let rect = rect(of: target)
        let point = convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        return openMenu(target, event: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        releasePointerLock()
        if !openContextMenu(event, at: convert(event.locationInWindow, from: nil)) {
            super.rightMouseDown(with: event)
        }
    }

    private var pressedLink: (Element, String)?
    private weak var pressedSpoiler: TextLayer?
    private var linkCursor = false
    let textSelection = LoomTextSelection()
    var renderedTextState: LoomRenderedTextState?
    var activeTextSearches = 0
    var textVisibilityGeneration: UInt64 = 0
    public var onRenderedTextInvalidated: (() -> Void)?

    func link(at p: CGPoint) -> (Element, String)? {
        if usesNativeParagraphTextInteraction, let hit = nativeParagraphLinkHit(at: p) {
            return (hit.element, hit.target)
        }
        guard !usesNativeParagraphTextInteraction else { return nil }
        guard let (e, local) = hitTextInteraction(at: p, matching: { $0.kind == .text && !$0.style.disabled && TextSystem.hasMarkup($0) }), let box = e.textLayout as? TextBox, !box.links.isEmpty else { return nil }
        let inset = e.style.padding
        let content = CGRect(x: inset.leading, y: inset.top, width: e.frame.width - inset.horizontal, height: e.frame.height - inset.vertical)
        let dx: CGFloat
        switch e.style.textAlign {
        case .center: dx = ((content.width - box.size.width) / 2).rounded()
        case .end: dx = content.width - box.size.width
        default: dx = 0
        }
        let dy = max(0, ((content.height - box.size.height) / 2).rounded())
        guard let target = box.link(at: CGPoint(x: local.x - content.minX - max(0, dx), y: local.y - content.minY - dy)) else { return nil }
        return (e, target)
    }

    public func nativeParagraphLink(at point: CGPoint) -> (target: String, frame: CGRect)? {
        guard usesNativeParagraphTextInteraction, let hit = nativeParagraphLinkHit(at: point) else { return nil }
        return (hit.target, hit.frame)
    }

    private func nativeParagraphLinkHit(at point: CGPoint) -> (element: Element, target: String, frame: CGRect)? {
        guard let (element, _) = hitTextInteraction(at: point, matching: { $0.kind == .text && !$0.style.disabled && TextSystem.hasMarkup($0) }),
              let box = textBox(element),
              let link = box.nativeParagraphLink(at: textPoint(element, box, root: point)) else { return nil }
        let offset = textPoint(element, box, root: .zero)
        return (element, link.target, link.frame.offsetBy(dx: -offset.x, dy: -offset.y))
    }

    func openLink(_ e: Element, _ target: String) {
        var p: Element? = e
        while let x = p {
            if let a = x.style.onLink {
                runtime.perform(action: a, on: x, arguments: [.string(target)])
                return
            }
            p = x.parent
        }
        runtime.handle("link", [.string(target)])
    }

    private func resolvedCursor(at p: CGPoint) -> NSCursor? {
        if let pointerCursor { return pointerCursor(p) }
        return textCursor(at: p) ?? elementCursor(at: p)
    }

    private func updateLinkCursor(_ p: CGPoint?) {
        if let cursor = p.flatMap({ resolvedCursor(at: $0) }) {
            cursor.set()
            linkCursor = true
        } else if linkCursor {
            NSCursor.arrow.set()
            linkCursor = false
        }
    }

    private var usesTableRowPointerActivation: Bool {
        runtime.document.meta["tableRowPointerActivation"]?.isTruthy == true
    }

    public override func mouseDown(with event: NSEvent) {
        windowPointerPress = nil
        if onKeyboardFocus != nil, window?.firstResponder !== self { window?.makeFirstResponder(self) }
        let p = convert(event.locationInWindow, from: nil)
        if let stale = pressed {
            pressed = nil
            setPressed(stale, false)
        }
        dropToggle()
        firedOnPress = false
        if pointerLockState == nil, runtime.lookHandlers {
            pointerLockMouseDown(event, at: p)
            if pointerLockState != nil { return }
        }
        if event.modifierFlags.contains(.control),
           hit(runtime.root, p, isInteractive).map({ $0.0.kind == .segments && $0.0.style.overlapping }) != true {
            if !usesNativeParagraphTextInteraction, !preservesResponderForSelectionOnlyMenu(at: p) { takeFocus(at: p) }
            if event.clickCount == 1 { openContextMenu(event, at: p) }
            return
        }
        pressBegin(at: p)
        if event.clickCount != 1, usesTableRowPointerActivation { return }
        if preservesResponderForSelectionOnlyMenu(at: p, passiveOnly: true) {
            if let concealed = spoiler(at: p) {
                clearTextSelection()
                pressedSpoiler = concealed
            } else {
                pressedLink = link(at: p)
            }
            return
        }
        if revealMouseDown(p) { return }
        if layerScrollMotion.scrollerMouseDown(at: p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDown(self, at: p, event: event) }) { return }
        if lazyFieldMouseDown(event, p) { return }
        if let s = spoiler(at: p) {
            clearTextSelection()
            takeFocus(at: p)
            pressedSpoiler = s
            return
        }
        let keepsSelection = preservesTextSelectionOnPress != nil && textSelection.hasSelection
            && hit(runtime.root, p, isInteractive).map { preservesSelection(on: $0.0) } == true
        let onText = !keepsSelection && selectionMouseDown(event, p)
        if usesNativeParagraphTextInteraction, !onText, !event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(nil)
        }
        if let l = link(at: p) {
            if !usesNativeParagraphTextInteraction { takeFocus(at: p) }
            pressedLink = l
            return
        }
        if onText || usesNativeParagraphTextInteraction { return }
        gestureMouseDown(p)
        reorderMouseDown(p)
        guard let (e, local) = hit(runtime.root, p, isInteractive) else {
            if let (target, _) = hit(runtime.root, p, { _ in true }), focusTextInput(near: target) { return }
            takeFocus(at: p)
            return
        }
        takeFocus(at: p)
        if e.kind == .slider {
            if e.style.knob != nil, e.style.lineWidth == nil, !e.style.vertical {
                if event.clickCount == 2 {
                    setSlider(e, e.style.origin ?? e.style.minValue)
                    return
                }
                dragging = e
                scrub(e, "start", nil)
                slide(e, local)
                return
            }
            dragging = e
            if e.style.vertical {
                knobGrab = verticalKnobHit(e, local) ? p : nil
                return
            }
            if e.style.lineWidth != nil { scrub(e, "start", nil) }
            if e.style.lineWidth == nil {
                slide(e, local)
            } else if let l = e.renderObject as? BarLayer, let bar = l.linear, !bar.live {
                bar.scrub(bar.fraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale), bounds: l.bounds, scale: l.contentsScale)
                scrub(e, "move", nil)
            }
            return
        }
        if e.kind == .segments, let l = e.renderObject as? SegmentsLayer {
            segmentsTracking = e
            l.press(at: l.convert(p, from: content))
            return
        }
        if e.kind == .chartPreview, let l = e.renderObject as? ChartPreviewLayer {
            chartPreviewTracking = e
            let localPt = l.convert(p, from: content)
            if let nextRange = l.beginDrag(at: localPt, clickCount: event.clickCount) {
                applyChartRange(e, nextRange)
            }
            return
        }
        if e.kind == .chart, let l = e.renderObject as? ChartLayer {
            chartScrubTracking = (e, false)
            l.hover(at: l.convert(p, from: content))
            return
        }
        if e.kind == .chartLegend, let l = e.renderObject as? ChartLegendLayer {
            let localPt = l.convert(p, from: content)
            if let idx = l.hitChip(at: localPt) {
                chartLegendLongPress?.cancel()
                chartLegendPressed = (e, idx, false)
                let work = DispatchWorkItem { [weak self, weak e] in
                    guard let self, let e, let pressed = self.chartLegendPressed, pressed.element === e, pressed.index == idx, !pressed.soloed else { return }
                    self.chartLegendPressed?.soloed = true
                    if let layer = e.renderObject as? ChartLegendLayer, let ids = layer.solo(index: idx) {
                        self.applyChartVisible(e, ids)
                    }
                }
                chartLegendLongPress = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
            return
        }
        pressed = e
        if usesWindowPointerForPressTarget?(e) == true {
            windowPointerPress = WindowPointerPress(window: window)
        }
        setPressed(e, true)
        beginGlassPress(e, p)
        liftToggle(at: p)
        scheduleLongPress(e, at: p, windowPoint: event.locationInWindow)
        if e.style.tapOnPress {
            firedOnPress = true
            LoomOpeningPress.dispatch(event, from: self) {
                activate(e, at: hit(runtime.root, p, { $0 === e })?.1)
            }
        }
    }

    func openingPressDidPresent() {
        longPress?.cancel()
        longPress = nil
        cancelReorder(revert: true)
    }

    func openingPressDidFinish(at screenPoint: NSPoint?) {
        let point = screenPoint.flatMap { point in
            window.map { convert($0.convertPoint(fromScreen: point), from: nil) }
        }
        windowPointerPress = nil
        dragGesture = nil
        dropToggle()
        endGlassPress(animated: true)
        cancelPressForReorder()
        pressEnd(at: point)
    }

    private func lazyFieldMouseDown(_ event: NSEvent, _ p: CGPoint) -> Bool {
        guard let e = lazyField(at: p), let control = materialize(e) else { return false }
        guard let target = control.view.hitTest(p) else { return true }
        if target.acceptsFirstResponder { window?.makeFirstResponder(target) }
        target.mouseDown(with: event)
        return true
    }

    public override func mouseDragged(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if LoomOpeningPress.consume(event, from: self) { return }
        if pressElement != nil { pressedPoint = convert(event.locationInWindow, from: nil) }
        if selectionMouseDragged(event) {
            if textSelection.hasSelection { pressedLink = nil }
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if layerScroll?.scrollerMouseDragged(at: p) == true { return }
        if revealMouseDragged(p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDragged(self, at: p) }) { return }
        if let e = dragging, e.style.vertical {
            if let last = knobGrab {
                knobGrab = p
                nudgeVertical(e, by: last.y - p.y)
            }
            return
        }
        if let e = dragging, let l = e.renderObject as? CALayer {
            let local = l.convert(CGPoint(x: p.x, y: p.y), from: content)
            slide(e, local)
            return
        }
        if let e = segmentsTracking {
            if let l = e.renderObject as? SegmentsLayer { l.drag(to: l.convert(p, from: content)) }
            return
        }
        if let e = chartPreviewTracking {
            if let l = e.renderObject as? ChartPreviewLayer, let nextRange = l.continueDrag(to: l.convert(p, from: content)) {
                applyChartRange(e, nextRange, dragging: true)
            }
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking?.dragged = true
            if let l = tracking.element.renderObject as? ChartLayer { l.hover(at: l.convert(p, from: content)) }
            return
        }
        if let legend = chartLegendPressed {
            if let l = legend.element.renderObject as? ChartLegendLayer, l.hitChip(at: l.convert(p, from: content)) != legend.index {
                chartLegendLongPress?.cancel()
                chartLegendLongPress = nil
            }
            return
        }
        if dragToggle(to: p) { return }
        if gestureMouseDragged(p) {
            dropToggle()
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        if reorderMouseDragged(p) {
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        glassPress?.update(p, tracking: true, animated: false)
        if let e = pressed {
            pointer = p
            let inside = pressedHit(e, at: p) != nil
            updateHover(p)
            setPressed(e, inside)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if LoomOpeningPress.consume(event, from: self) { return }
        pressEnd(at: convert(event.locationInWindow, from: nil))
        if layerScroll?.scrollerMouseUp(at: convert(event.locationInWindow, from: nil)) == true { return }
        let windowPress = windowPointerPress
        windowPointerPress = nil
        endGlassPress(animated: true)
        if let e = segmentsTracking {
            segmentsTracking = nil
            if let l = e.renderObject as? SegmentsLayer, let pick = l.release(at: l.convert(convert(event.locationInWindow, from: nil), from: content)) {
                pickSegment(e, pick.index, changed: pick.changed)
            }
            return
        }
        if let e = chartPreviewTracking {
            chartPreviewTracking = nil
            (e.renderObject as? ChartPreviewLayer)?.endDrag()
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking = nil
            let e = tracking.element
            if !tracking.dragged, let l = e.renderObject as? ChartLayer {
                let pt = l.convert(convert(event.locationInWindow, from: nil), from: content)
                switch l.click(at: pt) {
                case let .zoom(x, index):
                    runtime.performChartZoom(e, x: x, index: index)
                case .zoomOut:
                    runtime.performChartZoomOut(e)
                case .internalHandled, .none:
                    break
                }
            }
            return
        }
        if let legend = chartLegendPressed {
            chartLegendLongPress?.cancel()
            chartLegendLongPress = nil
            chartLegendPressed = nil
            if !legend.soloed, let l = legend.element.renderObject as? ChartLegendLayer {
                let pt = l.convert(convert(event.locationInWindow, from: nil), from: content)
                if l.hitChip(at: pt) == legend.index, let ids = l.toggle(index: legend.index) {
                    applyChartVisible(legend.element, ids)
                }
            }
            return
        }
        if let e = dragging, e.style.vertical {
            let grabbed = knobGrab != nil
            knobGrab = nil
            if !grabbed, let l = e.renderObject as? CALayer {
                let local = l.convert(convert(event.locationInWindow, from: nil), from: content)
                if l.bounds.contains(local) { clickVertical(e, local) }
            }
        } else if let e = dragging, e.style.lineWidth != nil, let l = e.renderObject as? CALayer {
            let local = l.convert(convert(event.locationInWindow, from: nil), from: content)
            scrub(e, "end", nil)
            if let b = l as? BarLayer, let bar = b.linear {
                let f = bar.fraction(atX: local.x, bounds: b.bounds, scale: b.contentsScale)
                if bar.scrubbing != nil { bar.scrub(nil, bounds: b.bounds, scale: b.contentsScale) }
                setSlider(e, e.style.minValue + Double(Float(f)) * (e.style.maxValue - e.style.minValue))
                scrub(e, "move", nil)
            } else {
                slide(e, local)
            }
        } else if let e = dragging, e.style.knob != nil, let l = e.renderObject as? CALayer {
            slide(e, l.convert(convert(event.locationInWindow, from: nil), from: content))
            scrub(e, "end", nil)
        }
        dragging = nil
        let toggleDragged = toggleDrag?.dragged == true ? liftedToggle : nil
        dropToggle()
        if let s = pressedSpoiler {
            pressedSpoiler = nil
            if spoiler(at: convert(event.locationInWindow, from: nil)) === s { s.reveal() }
            return
        }
        let selecting = pressed.map { preservesSelection(on: $0) } != true && selectionMouseUp(event)
        if let (e, target) = pressedLink {
            pressedLink = nil
            let p = convert(event.locationInWindow, from: nil)
            if event.clickCount == 1, !textSelection.hasSelection, let (now, again) = link(at: p), now === e,
               usesNativeParagraphTextInteraction || again == target { openLink(e, again) }
            return
        }
        if usesNativeParagraphTextInteraction, event.clickCount == 1, !event.modifierFlags.contains(.control),
           !textSelection.hasSelection, let (element, target) = link(at: convert(event.locationInWindow, from: nil)) {
            openLink(element, target)
            return
        }
        if selecting { return }
        if revealMouseUp(convert(event.locationInWindow, from: nil)) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseUp(self, at: convert(event.locationInWindow, from: nil)) }) { return }
        if reorderMouseUp() { return }
        let release = convert(event.locationInWindow, from: nil)
        let dragged = gestureMouseUp(release)
        if !dragged {
            doubleTapMouseUp(release, clicks: event.clickCount)
        }
        longPress?.cancel()
        longPress = nil
        guard let e = pressed else { return }
        pressed = nil
        let releasesAfterActivation = scalesHostLayerOnPress && e.style.pressScale != 1
        if !releasesAfterActivation { setPressed(e, false) }
        defer { if releasesAfterActivation { setPressed(e, false) } }
        if dragged {
            firedOnPress = false
            firedLongPress = false
            return
        }
        if firedLongPress {
            firedLongPress = false
            return
        }
        let activatesOnRelease = usesTableRowPointerActivation ? !e.style.tapOnPress : !firedOnPress
        firedOnPress = false
        guard activatesOnRelease else { return }
        if let l = toggleDragged, e.renderObject === l {
            if l.isOn != (e.style.value != 0) {
                activate(e, directInput: true)
                updateNow()
            }
            if l.isOn != (e.style.value != 0) { l.move(to: e.style.value != 0, animated: true) }
            return
        }
        let point: CGPoint?
        if let windowPress {
            guard !event.modifierFlags.contains(.control),
                  windowPress.window?.frame.origin == windowPress.windowOrigin else { return }
            point = windowPointerHit(e, in: windowPress)?.local
        } else {
            let release = convert(event.locationInWindow, from: nil)
            point = pressedHit(e, at: release)
        }
        guard let local = point else { return }
        if e.kind == .pieChart {
            if let id = (e.renderObject as? PieChartLayer)?.click(at: local), let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [.string(id)]) }
            return
        }
        activate(e, directInput: true, at: local)
    }

    public func rect(of e: Element) -> CGRect {
        renderer.contentFrameInRoot(e) ?? renderer.layerFrameInRoot(e) ?? drawnFrameInRoot(e)
    }

    func pickSegment(_ e: Element, _ index: Int, changed: Bool) {
        activeElement = e
        if e.style.overlapping, let layer = e.renderObject as? SegmentsLayer {
            let options = LoomSegmentOption.read(e.style.steps)
            if options.indices.contains(index) {
                layer.markAccessibilitySelection(options[index].id)
            }
        }
        if changed { nativeChanged(e, .int(index)) }
        if let a = e.style.onTap { runtime.perform(action: a, on: e, arguments: [.int(index)]) }
        onSegmentPick?(e, index)
    }

    public func segmentFrames(id: String) -> [CGRect] {
        guard let e = element(id: id), e.kind == .segments else { return [] }
        if e.style.overlapping, let box = e.textLayout as? SegmentsBox {
            return box.overlappingFrames
        }
        return (e.renderObject as? SegmentsLayer)?.slotFrames ?? []
    }

    func activate(_ e: Element, directInput: Bool = false, action: Int32? = nil, at local: CGPoint? = nil) {
        activeElement = e
        if e.kind == .toggle, !e.style.disabled {
            let newValue = Value.bool(e.style.value == 0)
            if e.style.binding != nil {
                runtime.writeBinding(e, newValue)
            } else if action == nil, let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [newValue], directInput: directInput)
                return
            }
        }
        if let a = action ?? e.style.onTap { runtime.perform(action: a, on: e, arguments: action == nil ? tapPointArguments(e, local) : [], directInput: directInput) }
    }

    private func scrub(_ e: Element, _ phase: String, _ value: Double?) {
        guard let a = e.style.onScrub, !e.style.disabled else { return }
        runtime.perform(action: a, on: e, arguments: [.string(phase), value.map { .double($0) } ?? .null])
    }

    private func scrubValue(_ e: Element, _ local: CGPoint) -> Double {
        let fraction: Double
        if let l = e.renderObject as? BarLayer, let bar = l.linear {
            fraction = bar.scrubFraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale)
        } else if let l = e.renderObject as? BarLayer, l.knobSize != nil {
            fraction = Double(Float(l.knobFraction(atX: local.x)))
        } else {
            fraction = Double(Float(max(0, min(1, local.x / max(1, e.frame.width)))))
        }
        return e.style.minValue + fraction * (e.style.maxValue - e.style.minValue)
    }

    private func updateScrubHover(_ p: CGPoint?) {
        let target = p.flatMap { hit(runtime.root, $0, { $0.style.onScrub != nil && $0.kind == .slider && !$0.style.disabled }) }
        if let old = scrubHover, old !== target?.0 {
            scrubHover = nil
            scrubHoverValue = nil
            scrub(old, "hover", nil)
        }
        guard let (e, local) = target else { return }
        let v = scrubValue(e, local)
        if scrubHover === e, scrubHoverValue == v { return }
        scrubHover = e
        scrubHoverValue = v
        scrub(e, "hover", v)
    }

    private func slide(_ e: Element, _ local: CGPoint) {
        if let l = e.renderObject as? BarLayer, let bar = l.linear {
            let f = bar.fraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale)
            if e.style.onScrub != nil, dragging === e {
                let v = scrubValue(e, local)
                if scrubHover === e, scrubHoverValue != v {
                    scrubHoverValue = v
                    scrub(e, "hover", v)
                }
                if !bar.live { scrub(e, "move", v) }
            }
            if !bar.live, dragging === e {
                bar.scrub(f, bounds: l.bounds, scale: l.contentsScale)
                return
            }
            setSlider(e, e.style.minValue + Double(Float(f)) * (e.style.maxValue - e.style.minValue))
            return
        }
        if e.style.knob != nil, let l = e.renderObject as? BarLayer, l.knobSize != nil {
            setSlider(e, e.style.minValue + Double(l.knobFraction(atX: local.x)) * (e.style.maxValue - e.style.minValue))
            return
        }
        let w = max(1, e.frame.width)
        var f = Double(max(0, min(1, local.x / w)))
        if e.style.lineWidth != nil { f = Double(Float(f)) }
        setSlider(e, e.style.minValue + f * (e.style.maxValue - e.style.minValue))
    }

    private func verticalKnobHit(_ e: Element, _ local: CGPoint) -> Bool {
        guard let l = e.renderObject as? BarLayer else { return false }
        return l.knob.frame.contains(local)
    }

    private func nudgeVertical(_ e: Element, by points: CGFloat) {
        guard points != 0, let g = (e.renderObject as? BarLayer)?.verticalGeometry(), g.length > 0 else { return }
        let span = e.style.maxValue - e.style.minValue
        guard span > 0 else { return }
        let id = ObjectIdentifier(e)
        let current = sliderPending.flatMap { $0.id == id && runtime.hasPendingChanges ? $0.fraction : nil } ?? (e.style.value - e.style.minValue) / span
        let f = max(0, min(1, current + Double(points / g.length)))
        sliderPending = (id, f)
        setSlider(e, e.style.minValue + f * span)
    }

    private func clickVertical(_ e: Element, _ local: CGPoint) {
        guard let g = (e.renderObject as? BarLayer)?.verticalGeometry(), g.length > 0 else { return }
        let span = e.style.maxValue - e.style.minValue
        var fromTop = Double((local.y - g.top) / g.length)
        if let step = e.style.step, step > 0, span > 0 {
            let unit = step / span
            fromTop = (fromTop / unit).rounded() * unit
        }
        setSlider(e, e.style.minValue + max(0, min(1, 1 - fromTop)) * span)
    }

    private func verticalSliderWheel(_ event: NSEvent, at p: CGPoint) -> Bool {
        guard renderer.hasVerticalSlider, let (e, _) = hit(runtime.root, p, { $0.kind == .slider && $0.style.vertical && self.isInteractive($0) }) else { return false }
        if !e.style.disabled { nudgeVertical(e, by: event.scrollingDeltaY) }
        return true
    }

    func setSlider(_ e: Element, _ value: Double) {
        if e.style.binding != nil {
            runtime.writeBinding(e, .double(value))
        } else if let a = e.style.onChange {
            runtime.perform(action: a, on: e, arguments: [.double(value)])
        }
    }

    func sliderStep(_ e: Element) -> Double {
        e.style.step ?? (e.style.maxValue - e.style.minValue) / 20
    }

    public override func scrollWheel(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        scrollWheel(with: event, at: convert(event.locationInWindow, from: nil))
    }

    public override func magnify(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureMagnify(at: convert(event.locationInWindow, from: nil), phase: event.phase, magnification: event.magnification) { super.magnify(with: event) }
    }

    public override func rotate(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureRotate(at: convert(event.locationInWindow, from: nil), phase: event.phase, degrees: CGFloat(event.rotation)) { super.rotate(with: event) }
    }

    public func scrollWheel(with event: NSEvent, scrolling e: Element) {
        if e.rendered, shouldScroll?(event) ?? true, layerScrollMotion.wheel(event, at: .zero, scrolling: e) { return }
        scrollWheel(with: event)
    }

    public func scrollWheel(with event: NSEvent, at p: CGPoint) {
        pendingReveal = nil
        if runtime.hasSwallowsScroll, !paging.isPaging, topmostHit(at: p, hasGuard: { $0.style.swallowsScroll }) { return }
        if runtime.scrollHandlers, gestureScroll(at: p, phase: event.phase, momentum: event.momentumPhase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, timestamp: event.timestamp, precise: event.hasPreciseScrollingDeltas, modifiers: event.modifierFlags) { return }
        if handleRevealScrollWheel(event, at: p) { return }
        scrollWheelAfterReveal(event, at: p)
    }

    func scrollWheelAfterReveal(_ event: NSEvent, at p: CGPoint) {
        if !plugins.isEmpty, plugins.contains(where: { $0.scrollWheel(self, at: p, event: event) }) { return }
        if verticalSliderWheel(event, at: p) { return }
        if swipeScrollWheel(event, at: p) { return }
        if pagerScrollWheel(event, at: p) { return }
        if renderer.segmentsCount > 0, let (e, _) = hit(runtime.root, p, { $0.kind == .segments }), let l = e.renderObject as? SegmentsLayer, l.scrollWheel(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, shift: event.modifierFlags.contains(.shift)) { return }
        if let strip = horizontalTarget(event, at: p) {
            guard shouldScroll?(event) ?? true else { return }
            let delta = strip.style.stripWheel || event.scrollingDeltaY == 0 ? event.scrollingDeltaX : event.scrollingDeltaY
            scroll(strip, byX: -(event.hasPreciseScrollingDeltas ? delta : delta * 12))
            return
        }
        if !releasedStripEvents.isEmpty {
            let events = releasedStripEvents
            releasedStripEvents.removeAll()
            for earlier in events where shouldScroll?(earlier) ?? true { _ = layerScrollMotion.wheel(earlier, at: p, scrolling: nil) }
        }
        guard shouldScroll?(event) ?? true else { return }
        if layerScrollMotion.wheel(event, at: p, scrolling: nil) { return }
        super.scrollWheel(with: event)
    }

    func swipeScrollWheel(_ event: NSEvent, at p: CGPoint) -> Bool {
        switch event.phase {
        case .began:
            swipeDeltaX = 0
            swipeTarget = hit(runtime.root, p, { $0.style.onSwipe != nil })?.0
            return swipeTarget != nil && event.scrollingDeltaY == 0
        case .changed:
            guard swipeTarget != nil else { return false }
            swipeDeltaX += event.scrollingDeltaX
            return swipeDeltaX != 0
        case .ended:
            guard let e = swipeTarget else { return false }
            swipeTarget = nil
            let dx = swipeDeltaX
            swipeDeltaX = 0
            guard abs(dx) > 50, !e.style.disabled, let action = e.style.onSwipe else { return true }
            runtime.perform(action: action, on: e, arguments: [.int(dx > 0 ? -1 : 1)])
            return true
        case .cancelled:
            swipeTarget = nil
            swipeDeltaX = 0
            return false
        default:
            return false
        }
    }

    private let warmQueue = DispatchQueue(label: "loom.text.warm", qos: .userInitiated)
    private struct WarmState {
        var upTo: [ObjectIdentifier: Int] = [:]
        var downTo: [ObjectIdentifier: Int] = [:]
        var widths: [ObjectIdentifier: [CGFloat]] = [:]
        var inputs: [ObjectIdentifier: (row: ObjectIdentifier, version: Int)] = [:]
        var templates: [ObjectIdentifier: [(Expr, TextKey, [CGFloat])]] = [:]
    }
    private var warm = WarmState()

    func waitForTextWarming() { warmQueue.sync {} }

    public func waitForBackgroundWork() {
        warmQueue.sync {}
        LoomView.shapingQueue.sync {}
        FlatRasterizer.shared.waitForPending()
        TextRasterizer.shared.waitForPending()
    }

    private func forgetWarmRanges() {
        var fresh = WarmState()
        swap(&fresh, &warm)
    }

    private func warmTexts(_ fe: Element, around index: Int, viewportRows: Int) {
        guard let row = fe.children.first else { return }
        let id = ObjectIdentifier(fe)
        var w = WarmState()
        swap(&w, &warm)
        defer { swap(&w, &warm) }
        let slack = viewportRows / 2
        let sameInputs = w.inputs[id].map { $0.row == ObjectIdentifier(row) && $0.version == textSystem.learnedVersion } ?? false
        if sameInputs, let up = w.upTo[id], let down = w.downTo[id], up >= index + viewportRows * 4 - slack, down <= max(0, index - viewportRows * 3 + slack) { return }
        let templates: [(Expr, TextKey, [CGFloat])]
        if sameInputs, let cached = w.templates[id] {
            templates = cached
        } else {
            w.inputs[id] = (ObjectIdentifier(row), textSystem.learnedVersion)
            var found: [(Expr, TextKey, [CGFloat])] = []
            row.forEachDescendant { d in
                guard d.locals.count == row.locals.count, let x = runtime.textExpr(of: d) else { return }
                let key = TextSystem.key(text: "", like: d)
                guard canShapeInBackground(key) else { return }
                found.append((x, key, textSystem.learnedWidths(d.node)))
            }
            w.templates[id] = found
            templates = found
        }
        guard !templates.isEmpty else { return }
        var signature: [CGFloat] = []
        for t in templates {
            signature += t.2
            signature.append(-1)
        }
        if w.widths[id] != signature {
            w.widths[id] = signature
            w.upTo[id] = nil
            w.downTo[id] = nil
        }
        let ahead = index + viewportRows * 4
        let behind = max(0, index - viewportRows * 3)
        let up = w.upTo[id] ?? index
        let down = w.downTo[id] ?? index
        var ranges: [Range<Int>] = []
        if ahead > up { ranges.append(max(up, index)..<ahead) }
        if behind < down { ranges.append(behind..<min(down, index)) }
        guard !ranges.isEmpty else { return }
        w.upTo[id] = max(up, ahead)
        w.downTo[id] = min(down, behind)
        var jobs: [([Value], [[Value]])] = []
        for r in ranges { if let src = runtime.rowTextSources(fe, range: r) { jobs.append((src.slots, src.rows)) } }
        let env = runtime.environment
        let program = runtime.document.exprs
        let text = textSystem
        let generation = text.currentGeneration
        warmQueue.async {
            var keys: [(key: TextKey, widths: [CGFloat])] = []
            for (slots, rows) in jobs {
                for locals in rows {
                    for (x, k, widths) in templates {
                        var key = k
                        key.text = VM.eval(x, slots: slots, locals: locals, env: env, program: program).text
                        keys.append((key, widths))
                    }
                }
            }
            text.warm(keys, generation: generation)
        }
    }

    private var lazyGridMargin: CGFloat?
    var storedLazyMargin: CGFloat = 1.5
    public var lazyMargin: CGFloat {
        get { storedLazyMargin }
        set { storedLazyMargin = newValue }
    }
    var storedPrewarmsListText: Bool = true
    public var prewarmsListText: Bool {
        get { storedPrewarmsListText }
        set { storedPrewarmsListText = newValue }
    }
    public var prefersSharedTextRasters: Bool {
        get { renderer.prefersSharedTextRasters }
        set { renderer.prefersSharedTextRasters = newValue }
    }
    public func preferLayerBackedListRendering() {
        renderer.flattenRows = false
        renderer.flattenDrawnBoxes = false
        renderer.prefersSharedTextRasters = false
    }
    var storedLazyViewportPadding: CGFloat = 0.25
    public var lazyViewportPadding: CGFloat {
        get { storedLazyViewportPadding }
        set { storedLazyViewportPadding = newValue.isFinite ? min(max(0, newValue), 0.25) : 0.25 }
    }
    public var mediaFollowsScroll = false {
        didSet {
            guard oldValue != mediaFollowsScroll else { return }
            renderer.followsMedia = mediaFollowsScroll
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    public var retainsFollowedMedia = false
    public var retainsFollowedMediaControl: ((LoomNativeControl) -> Bool)?
    public var liftsContentOverMedia = false {
        didSet {
            guard oldValue != liftsContentOverMedia else { return }
            renderer.liftsOverMedia = liftsContentOverMedia && LoomOverMediaMark.enabled
            renderer.overMedia.removeAll()
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    public var pausesWhenInactive = false {
        didSet {
            guard oldValue != pausesWhenInactive else { return }
            syncInactivePause()
        }
    }
    public var inactivePauseRootId: String? {
        didSet {
            guard oldValue != inactivePauseRootId else { return }
            resetInactivePause()
            syncInactivePause()
        }
    }
    var inactivePaused = false
    var pressedGlass: [ObjectIdentifier: LoomPressedGlass] = [:]
    var inactivePausedLayers: NSHashTable<CALayer> { renderer.pausedLayers }
    public var mediaScrollOverlay: NSView? {
        didSet {
            guard oldValue !== mediaScrollOverlay else { return }
            oldValue?.removeFromSuperview()
            installMediaScrollOverlay()
        }
    }
    var mediaContainers: [ObjectIdentifier: LoomMediaScrollContainer] = [:]
    public var renderMargins: (create: CGFloat, keep: CGFloat) {
        get { (renderer.createMargin, renderer.keepMargin) }
        set {
            renderer.createMargin = newValue.create
            renderer.keepMargin = max(newValue.create, newValue.keep)
            renderer.prefetchSlack = min(Renderer.defaultPrefetchSlack, max(0, renderer.keepMargin - newValue.create))
        }
    }
    var storedLazyRefill: CGFloat = 1
    public var lazyRefill: CGFloat {
        get { storedLazyRefill }
        set { storedLazyRefill = newValue }
    }
    var storedLazyKeep: CGFloat = 4
    public var lazyKeep: CGFloat {
        get { storedLazyKeep }
        set { storedLazyKeep = newValue }
    }
    var storedLazyGridKeep: CGFloat = 1.5
    public var lazyGridKeep: CGFloat {
        get { storedLazyGridKeep }
        set { storedLazyGridKeep = newValue }
    }
    var storedPrefetchBudget: Int = 6
    public var prefetchBudget: Int {
        get { storedPrefetchBudget }
        set { storedPrefetchBudget = newValue }
    }
    public var prefetchSlice: Double = 0.001
    var storedCoalescesListScrollUpdates = true
    public var coalescesListScrollUpdates: Bool {
        get { storedCoalescesListScrollUpdates }
        set {
            storedCoalescesListScrollUpdates = newValue
            listScrollWindow = nil
        }
    }
    public var animatesEnteringListMoves = false
    public var crossfadesListMoves = false
    public var fadesOffscreenListMoves = false
    private var tracksListMoveRows: Bool { crossfadesListMoves || fadesOffscreenListMoves }
    public var listMoveBackdrop: String?

    public var rigidListRows: Bool {
        get { renderer.rigidListRows }
        set { renderer.rigidListRows = newValue }
    }

    private var prefetchScheduled = false
    private var prefetchPending = false
    var hasPendingPrefetch: Bool { prefetchPending || prefetchScheduled }
    private var listScrollWindow: (scroll: ObjectIdentifier, offsets: Range<CGFloat>)?

    private func schedulePrefetch() {
        guard prefetchPending, !prefetchScheduled, !isLiveResizing else { return }
        prefetchScheduled = true
        let pass: () -> Void = { [weak self] in self?.prefetchPass() }
        if LoomFrameCommit.deferWork(pass) { return }
        RunLoop.main.perform(inModes: [.common], block: pass)
    }

    private func prefetchPass() {
        prefetchScheduled = false
        completeHeldUpdate()
        let t0 = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - t0) * 1000
            metrics.idleWork += ms
            if ms > 2 { metrics.idlePassesOver2ms += 1 }
            if ms > 4 { metrics.idlePassesOver4ms += 1 }
        }
        metrics.idlePasses += 1
        let offsets = scrollOffsetsBeforeSettle()
        let glide = glideScrollPath()
        var removed = settleLazyRows(prefetch: true)
        let compensated = compensateSettle(offsets, removed: &removed, prefetch: true)
        runtime.mergeLazyRowRemovals(into: &removed)
        defer { if compensated { renderer.clearRowShifts() }; renderer.compensateShifts = false }
        if let glide, !compensated, !runtime.hasPendingChanges, prefetchNear || layersPending || removed.contains(where: hasRowProjection),
           renderer.detachesInPlace(removed),
           let layer = glide.scroll.renderObject as? ScrollLayer, layer.glideTrack != nil,
           onlyScrollTouched(glide.scroll, glide.path), let host = renderer.scopedScrollHost(glide.scroll) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let r0 = CACurrentMediaTime()
            renderGlideScroll(glide.scroll, layer, host: host, path: glide.path, removed: removed, asyncText: true)
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            if coalescesListScrollUpdates, listWindowEligible, let offsets = listScrollOffsets(glide.scroll) {
                listScrollWindow = (ObjectIdentifier(glide.scroll), offsets)
            }
        } else if !compensated, !runtime.hasPendingChanges, prefetchNear || layersPending || removed.contains(where: hasRowProjection),
                  let plain = glideScrollPath(requiresGlide: false), renderer.detachesInPlace(removed),
                  let layer = plain.scroll.renderObject as? ScrollLayer,
                  onlyScrollTouched(plain.scroll, plain.path), let host = renderer.scopedScrollHost(plain.scroll) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let r0 = CACurrentMediaTime()
            renderGlideScroll(plain.scroll, layer, host: host, path: plain.path, removed: removed, asyncText: true)
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            if coalescesListScrollUpdates, listWindowEligible, let offsets = listScrollOffsets(plain.scroll) {
                listScrollWindow = (ObjectIdentifier(plain.scroll), offsets)
            }
        } else if compensated || prefetchNear || runtime.hasPendingChanges || layersPending || removed.contains(where: hasRowProjection) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let scroll = firstScroll()
            if let scroll { var p: Element? = scroll; while let x = p { x.touched = true; p = x.parent } }
            let r0 = CACurrentMediaTime()
            renderer.render(runtime.root, removed: removed, animation: 0, asyncText: true)
            if !interactionHidden.isEmpty { applyInteractionHidden() }
            if inactivePaused { syncInactivePause() }
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
            if coalescesListScrollUpdates, listWindowEligible, let scroll, let offsets = listScrollOffsets(scroll) {
                listScrollWindow = (ObjectIdentifier(scroll), offsets)
            }
        }
        guard finishLazyRowRemovals(removed) else { return }
        schedulePrefetch()
    }

    private func hasRowProjection(_ root: Element) -> Bool {
        root.rendered || root.renderObject != nil || root.children.contains(where: hasRowProjection)
    }

    private var prefetchNear = false
    private var layersPending = false

    public struct LoomScrollPosition: Equatable {
        public var key: Value
        public var offset: CGFloat
        public init(key: Value, offset: CGFloat) {
            self.key = key
            self.offset = offset
        }
    }

    private var heldPosition: LoomScrollPosition?
    private var heldIndex: Int?
    private var heldPositionMoved = false

    public func scrollPosition() -> LoomScrollPosition? {
        guard let s = firstScroll() else { return nil }
        return scrollPosition(of: s)
    }

    public func scrollPosition(of s: Element) -> LoomScrollPosition? {
        for fe in runtime.lazyForEaches {
            guard let (sc, top) = verticalListTop(fe), sc === s, let rows = fe.lazyRows, fe.rowOffsets.count == rows.count else { continue }
            let heights = fe.rowHeightList
            let lo = s.scrollOffset.y - top
            var a = 0, b = fe.rowOffsets.count
            while a < b {
                let m = (a + b) / 2
                if fe.rowOffsets[m] < lo { a = m + 1 } else { b = m }
            }
            var i = max(0, a - 1)
            while i < rows.count && fe.rowOffsets[i] < lo + s.frame.height {
                if let row = rows[i], i < heights.count, heights[i] > 0.5, fe.rowOffsets[i] + heights[i] > lo + 0.5, let key = runtime.rowKey(of: row) {
                    return LoomScrollPosition(key: key, offset: top + fe.rowOffsets[i] - s.scrollOffset.y)
                }
                i += 1
            }
        }
        return nil
    }

    public func scrollPosition(id: String) -> LoomScrollPosition? {
        scrollElement(id: id).flatMap { scrollPosition(of: $0) }
    }

    public func setScrollPosition(_ position: LoomScrollPosition?) {
        setScrollPosition(position, updateImmediately: true)
    }

    public func setScrollPosition(_ position: LoomScrollPosition?, updateImmediately: Bool) {
        #if DEBUG
        if LoomView.anchorLog { NSLog("loom.anchor hold %@ offset %.1f", position.map { "\($0)" } ?? "release", firstScroll()?.scrollOffset.y ?? -1) }
        #endif
        heldPosition = position
        heldIndex = nil
        guard updateImmediately, position != nil, committed else { return }
        update(force: false)
    }

    public func setScrollPosition(_ position: LoomScrollPosition?, in scroll: Element, updateImmediately: Bool = true) {
        let key = ObjectIdentifier(scroll)
        if let position {
            heldScrolls[key] = HeldScroll(scroll: scroll, position: position, index: nil)
        } else {
            heldScrolls[key] = nil
        }
        guard updateImmediately, position != nil, committed else { return }
        update(force: false)
    }

    @discardableResult
    public func setScrollPosition(_ position: LoomScrollPosition?, inScrollWithID id: String, updateImmediately: Bool = true) -> Bool {
        guard let scroll = scrollElement(id: id) else { return false }
        setScrollPosition(position, in: scroll, updateImmediately: updateImmediately)
        return true
    }

    @inline(__always) func heldBlocksFastPath(_ scroll: Element) -> Bool {
        heldPosition != nil || (!heldScrolls.isEmpty && heldScrolls[ObjectIdentifier(scroll)] != nil)
    }

    func releaseHeldPositionForNavigation(_ scroll: Element? = nil) {
        releaseHeldPosition()
        guard !heldScrolls.isEmpty else { return }
        if let scroll { heldScrolls[ObjectIdentifier(scroll)] = nil } else { heldScrolls.removeAll() }
    }

    private func releaseHeldPosition() {
        heldPosition = nil
        heldIndex = nil
    }

    private func rebaseHeldPosition() {
        guard let p = heldPosition, let s = firstScroll() else { return }
        for fe in runtime.lazyForEaches {
            guard let (sc, top) = verticalListTop(fe), sc === s, let i = heldIndex, i < fe.rowOffsets.count, let r = fe.lazyRows?[i], runtime.rowKey(of: r) == p.key else { continue }
            let y = top + fe.rowOffsets[i]
            if abs(y - s.scrollOffset.y - p.offset) > 0.01 {
                var held: LoomScrollPosition? = LoomScrollPosition(key: p.key, offset: y - s.scrollOffset.y)
                swap(&held, &heldPosition)
            }
            return
        }
    }

    private func rebaseHeldScrolls() {
        for (key, held) in heldScrolls {
            guard let s = held.scroll else {
                heldScrolls[key] = nil
                continue
            }
            for fe in runtime.lazyForEaches {
                guard let (sc, top) = verticalListTop(fe), sc === s, let i = held.index, i < fe.rowOffsets.count, let r = fe.lazyRows?[i], runtime.rowKey(of: r) == held.position.key else { continue }
                let y = top + fe.rowOffsets[i]
                if abs(y - s.scrollOffset.y - held.position.offset) > 0.01 {
                    heldScrolls[key]?.position = LoomScrollPosition(key: held.position.key, offset: y - s.scrollOffset.y)
                }
                break
            }
        }
    }

    @discardableResult
    private func applyHeldPosition() -> Bool {
        var applied = false
        if let p = heldPosition, let s = firstScroll() {
            for fe in runtime.lazyForEaches {
                guard let (sc, top) = verticalListTop(fe), sc === s, let i = runtime.lazyIndex(of: p.key, in: fe, hint: heldIndex), i < fe.rowOffsets.count else { continue }
                heldIndex = i
                let y = top + fe.rowOffsets[i]
                let target = min(max(0, y - p.offset), s.maxScrollOffset)
                if target != s.scrollOffset.y {
                    setAnchoredOffset(s, target)
                    applied = true
                }
                break
            }
        }
        if !heldScrolls.isEmpty, applyHeldScrolls() { applied = true }
        if applied { heldPositionMoved = true }
        return applied
    }

    private func applyHeldScrolls() -> Bool {
        var applied = false
        for (key, held) in heldScrolls {
            guard let s = held.scroll else {
                heldScrolls[key] = nil
                continue
            }
            for fe in runtime.lazyForEaches {
                guard let (sc, top) = verticalListTop(fe), sc === s, let i = runtime.lazyIndex(of: held.position.key, in: fe, hint: held.index), i < fe.rowOffsets.count else { continue }
                heldScrolls[key]?.index = i
                let y = top + fe.rowOffsets[i]
                let target = min(max(0, y - held.position.offset), s.maxScrollOffset)
                if target != s.scrollOffset.y {
                    setAnchoredOffset(s, target)
                    applied = true
                }
                break
            }
        }
        return applied
    }

    struct ScrollPin {
        let scroll: Element
        var offset: CGFloat
        let edge: Bool
        var rows: [(row: Element, fe: Element, y: CGFloat)]
        var held = false
        var populated = true
        var maxBefore: CGFloat = 0
    }

    static let pinRowLimit = 160
    private var settleAnchors: [ObjectIdentifier: Element] = [:]

    func verticalListTop(_ fe: Element) -> (scroll: Element, top: CGFloat)? {
        guard let list = fe.layoutParent, list.kind != .hlist else { return nil }
        var y = list.style.padding.top
        var node = list
        while true {
            y += node.frame.minY
            guard let parent = node.layoutParent else { return nil }
            if parent.kind == .scroll { return (parent, y) }
            if parent.kind == .hscroll { return nil }
            node = parent
        }
    }

    private var scrollListsCache: (generation: Int, scroll: ObjectIdentifier, lists: [Element])?

    private func lazyLists(in s: Element) -> [Element] {
        let generation = runtime.lazyListGeneration
        if let c = scrollListsCache, c.generation == generation, c.scroll == ObjectIdentifier(s) { return c.lists }
        let lists = runtime.lazyForEaches.filter { verticalListTop($0)?.scroll === s }
        scrollListsCache = (runtime.lazyListGeneration, ObjectIdentifier(s), lists)
        return lists
    }

    func capturePins(limit: Int = LoomView.pinRowLimit, only: Element? = nil, excluding: Set<ObjectIdentifier> = []) -> [ScrollPin] {
        guard !renderer.scrolls.isEmpty else { return [] }
        var pins: [ScrollPin] = []
        for s in only.map({ [$0] }) ?? Array(renderer.scrolls.values) where s.kind == .scroll && s.rendered && !excluding.contains(ObjectIdentifier(s)) {
            let off = s.scrollOffset.y
            let held = (heldPosition != nil && s === firstScroll()) || (!heldScrolls.isEmpty && heldScrolls[ObjectIdentifier(s)] != nil)
            pins.append(ScrollPin(scroll: s, offset: off, edge: !held && (s.anchorsBottom ? s.sticksToBottom : off <= 0.5), rows: [], held: held, populated: s.contentSize.height - s.contentLead > s.contentInsetTop + s.contentInsetBottom + s.style.padding.vertical + 0.5, maxBefore: s.maxScrollOffset))
        }
        guard !pins.isEmpty else { return pins }
        for fe in only.map({ lazyLists(in: $0) }) ?? runtime.lazyForEaches {
            guard fe.rowCount > 0, fe.offsetsLaidOut, fe.rowOffsets.count == fe.rowCount, fe.rowHeightList.count == fe.rowCount, let rows = fe.lazyRows, let (s, top) = verticalListTop(fe), let k = pins.firstIndex(where: { $0.scroll === s }), !pins[k].edge, !pins[k].held else { continue }
            var view = pins[k].offset
            if let l = s.renderObject as? ScrollLayer, l.hasResiduals { view += l.residualOffsetY() }
            let lo = view - top, hi = lo + s.frame.height
            let offsets = fe.rowOffsets, heights = fe.rowHeightList
            var a = 0, b = offsets.count
            while a < b {
                let m = (a + b) / 2
                if offsets[m] < lo { a = m + 1 } else { b = m }
            }
            let pinned = fe.pinnedRow?.row
            if !settleAnchors.isEmpty, let anchor = settleAnchors[ObjectIdentifier(s)], anchor.parent === fe, let j = anchor.locals.last?.asInt, j >= 0, j < offsets.count, rows[j] === anchor, anchor !== pinned {
                pins[k].rows = [(anchor, fe, top + offsets[j])]
                continue
            }
            var i = max(0, a - 1)
            while i < offsets.count && offsets[i] < hi && pins[k].rows.count < limit {
                let h = heights[i]
                if let row = rows[i], row !== pinned, h > 0.5, offsets[i] + h > lo + 0.5 {
                    pins[k].rows.append((row, fe, top + offsets[i]))
                }
                i += 1
            }
        }
        for k in pins.indices where pins[k].rows.count > 1 { pins[k].rows.sort { $0.y < $1.y } }
        return pins
    }

    #if DEBUG
    static let anchorLog = ProcessInfo.processInfo.environment["TG_LOOM_ANCHOR_LOG"] == "1"

    private func logAnchor(_ phase: String, _ p: ScrollPin, row: Element?, old: CGFloat?, new: CGFloat?, target: CGFloat?) {
        let key = row.flatMap { runtime.rowKey(of: $0)?.text } ?? "-"
        let index = row?.locals.last?.asInt.map(String.init) ?? "-"
        func f(_ v: CGFloat?) -> String { v.map { String(format: "%.1f", $0) } ?? "-" }
        let delta = old.flatMap { o in new.map { $0 - o } }
        NSLog("loom.anchor %@ layer row %@ #%@ y %@ -> %@ pin delta %@ offset %@ -> %@ (correction %@) content %@ edge %d held %d", phase, key, index, f(old), f(new), f(delta), f(p.offset), f(target ?? p.scroll.scrollOffset.y), f(target.map { $0 - p.scroll.scrollOffset.y }), f(p.scroll.contentSize.height), p.edge ? 1 : 0, p.held ? 1 : 0)
    }

    #endif

    @discardableResult
    func applyPins(_ pins: [ScrollPin], keep: Bool = false, excluding movedRows: Set<ObjectIdentifier> = []) -> Bool {
        var moved = false
        #if DEBUG
        if LoomView.anchorLog { for p in pins where p.edge || p.rows.isEmpty { logAnchor(keep ? "update" : "layout", p, row: nil, old: nil, new: nil, target: nil) } }
        #endif
        for p in pins where !p.edge && !p.rows.isEmpty {
            let s = p.scroll
            func position(of pin: (row: Element, fe: Element, y: CGFloat)) -> CGFloat? {
                guard !movedRows.contains(ObjectIdentifier(pin.row)), pin.row.parent === pin.fe,
                      let i = pin.row.locals.last?.asInt, i >= 0, i < pin.fe.rowOffsets.count,
                      pin.fe.lazyRows?[i] === pin.row, let (scroll, top) = verticalListTop(pin.fe), scroll === s else { return nil }
                return top + pin.fe.rowOffsets[i]
            }
            let match: (index: Int, position: CGFloat)?
            if p.rows.count == 1 {
                match = position(of: p.rows[0]).map { (0, $0) }
            } else {
                let now = p.rows.map(position(of:))
                let order = now.indices.filter { now[$0] != nil }.sorted { (now[$0]!, $0) < (now[$1]!, $1) }
                var ranks = [Int?](repeating: nil, count: now.count)
                for (rank, index) in order.enumerated() { ranks[index] = rank }
                match = LoomListAnchor.stable(ranks).flatMap { index in now[index].map { (index, $0) } }
            }
            guard let (index, y) = match else {
                #if DEBUG
                if LoomView.anchorLog { logAnchor(keep ? "update-lost" : "layout-lost", p, row: p.rows.first?.row, old: p.rows.first?.y, new: nil, target: nil) }
                #endif
                continue
            }
            let anchor = p.rows[index]
            if keep { settleAnchors[ObjectIdentifier(s)] = anchor.row }
            let overscrolled = s.elasticOffsets && (p.offset < 0 || p.offset > p.maxBefore + 0.5)
            let offset = p.offset + (y - anchor.y)
            let target = overscrolled ? offset : min(max(0, offset), s.maxScrollOffset)
            #if DEBUG
            if LoomView.anchorLog { logAnchor(keep ? "update" : "layout", p, row: anchor.row, old: anchor.y, new: y, target: target) }
            #endif
            guard target != s.scrollOffset.y else { continue }
            setAnchoredOffset(s, target)
            moved = true
        }
        return moved
    }

    private struct ListMove {
        let list: Element
        let key: Value
        let oldRow: Element?
        let oldY: CGFloat
        let oldHeight: CGFloat
        let oldScrollOffset: CGFloat
    }

    private func captureListMoves(_ moves: [LoomLazyRowMove]) -> [ListMove] {
        guard (animatesEnteringListMoves || tracksListMoveRows), !moves.isEmpty else { return [] }
        var seen: [ObjectIdentifier: Set<Value>] = [:]
        return moves.compactMap { move in
            guard seen[ObjectIdentifier(move.list), default: []].insert(move.key).inserted,
                  tracksListMoveRows || move.row.map(hasRowProjection) != true,
                  let (scroll, top) = verticalListTop(move.list) else { return nil }
            let index = move.row?.locals.last?.asInt
            let height = index.flatMap { move.list.rowHeightList.indices.contains($0) ? move.list.rowHeightList[$0] : nil } ?? 0
            return ListMove(list: move.list, key: move.key, oldRow: move.row, oldY: top + move.oldOffset - scroll.scrollOffset.y,
                            oldHeight: height, oldScrollOffset: scroll.scrollOffset.y)
        }
    }

    private func listMoveCrossfades(_ moves: [ListMove]) -> [LoomListRowCrossfade] {
        moves.compactMap { move in
            guard let (scroll, top) = verticalListTop(move.list),
                  let index = runtime.lazyIndex(of: move.key, in: move.list, hint: move.oldRow?.locals.last?.asInt),
                  move.list.rowOffsets.indices.contains(index),
                  move.list.rowHeightList.indices.contains(index) else { return nil }
            let y = top + move.list.rowOffsets[index] - scroll.scrollOffset.y
            let height = move.list.rowHeightList[index]
            guard abs(move.oldY - y) > 0.001 else { return nil }
            let visibleOrigin = move.oldRow != nil && move.oldY < scroll.frame.height && move.oldY + move.oldHeight > 0
            let visibleDestination = y < scroll.frame.height && y + height > 0
            guard visibleOrigin || visibleDestination else { return nil }
            if !crossfadesListMoves && visibleOrigin && visibleDestination { return nil }
            return LoomListRowCrossfade(outgoing: move.oldRow, incoming: visibleDestination ? move.list.lazyRows?[index] : nil,
                                         visibleOrigin: visibleOrigin, scrollShift: scroll.scrollOffset.y - move.oldScrollOffset)
        }
    }

    private func listMoveRowOwner(_ element: Element) -> ObjectIdentifier? {
        var child = element
        while let parent = child.parent {
            if parent.isLazy { return ObjectIdentifier(child) }
            child = parent
        }
        return nil
    }

    private func retireListMoveNatives(_ moves: [LoomListRowCrossfade]) {
        guard !moves.isEmpty, !natives.isEmpty else { return }
        func projectedLayer(_ element: Element) -> CALayer? {
            if let layer = element.renderObject as? CALayer, layer.superlayer != nil { return layer }
            for child in element.children {
                if let layer = projectedLayer(child) { return layer }
            }
            return nil
        }
        var byRow: [ObjectIdentifier: LoomListRowCrossfade] = [:]
        for move in moves {
            if let row = move.outgoing { byRow[ObjectIdentifier(row)] = move }
        }
        for (id, stamp) in nativeStamps {
            guard let rowID = stamp.listRow, let move = byRow[rowID], let native = natives.removeValue(forKey: id) else { continue }
            nativeStamps.removeValue(forKey: id)
            clipOwners.removeValue(forKey: id)
            nativeExits.removeValue(forKey: id)
            followFast.removeValue(forKey: id)
            hostSlots.removeValue(forKey: id)
            if move.visibleOrigin, let row = move.outgoing, let target = projectedLayer(row),
               let layer = native.view.layer, let host = layer.superlayer,
               let pixels = LoomCardFlip.snapshot(layer) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let snapshot = CALayer()
                snapshot.frame = host.convert(layer.presentation()?.frame ?? layer.frame, to: target)
                snapshot.contents = pixels
                snapshot.contentsScale = layer.contentsScale
                target.addSublayer(snapshot)
                CATransaction.commit()
            }
            native.view.removeFromSuperview()
        }
    }

    private func fadeInListMoves(_ moves: [LoomListRowCrossfade], duration: Double) {
        guard !moves.isEmpty else { return }
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        var layers: [CALayer] = []
        func collect(_ element: Element, insideLayer: Bool = false) {
            let layer = element.renderObject as? CALayer
            let attached = layer?.superlayer != nil
            if !insideLayer, let layer, attached { layers.append(layer) }
            if let native = natives[ObjectIdentifier(element)]?.view, native.superview != nil,
               let layer = native.layer { layers.append(layer) }
            for child in element.children { collect(child, insideLayer: insideLayer || attached) }
        }
        for move in moves {
            if let row = move.incoming { collect(row) }
        }
        let fadingLayers = Set(layers.map(ObjectIdentifier.init))
        for layer in layers {
            var parent = layer.superlayer
            while let ancestor = parent, !fadingLayers.contains(ObjectIdentifier(ancestor)) { parent = ancestor.superlayer }
            if parent == nil { Renderer.fadeInListMove(layer, curve: curve) }
        }
    }

    static let listMoveBackdropKey = "loom.listMove.backdrop"
    static let listMoveRaiseKey = "loom.listMove.raise"

    private func liftListMoves(_ moves: [LoomLazyRowMove]) {
        guard !moves.isEmpty, let token = listMoveBackdrop, let color = appliedTheme.colorOrNil(.token(token)) else { return }
        var seen: [ObjectIdentifier: Set<Value>] = [:]
        func slide(of layer: CALayer) -> CAAnimation? {
            var longest: CAAnimation?
            for key in layer.animationKeys() ?? [] {
                guard let motion = layer.animation(forKey: key) as? CAPropertyAnimation, motion.keyPath == "position" else { continue }
                if longest.map({ $0.duration < motion.duration }) ?? true { longest = motion }
            }
            return longest
        }
        func lift(_ layer: CALayer) {
            guard let motion = slide(of: layer) else { return }
            let own = layer.backgroundColor?.alpha ?? 0
            if own < 1 {
                let backdrop = CABasicAnimation(keyPath: "backgroundColor")
                backdrop.fromValue = color
                backdrop.toValue = color
                backdrop.beginTime = motion.beginTime
                backdrop.duration = motion.duration
                layer.add(backdrop, forKey: Self.listMoveBackdropKey)
            }
            let raise = CABasicAnimation(keyPath: "zPosition")
            raise.fromValue = layer.zPosition + 1
            raise.toValue = layer.zPosition + 1
            raise.beginTime = motion.beginTime
            raise.duration = motion.duration
            layer.add(raise, forKey: Self.listMoveRaiseKey)
        }
        func liftTop(_ element: Element) {
            if let layer = element.renderObject as? CALayer, layer.superlayer != nil {
                lift(layer)
                return
            }
            for child in element.children { liftTop(child) }
        }
        for move in moves {
            guard seen[ObjectIdentifier(move.list), default: []].insert(move.key).inserted else { continue }
            let row = move.row.flatMap { $0.parent === move.list ? $0 : nil }
                ?? move.list.children.first { runtime.rowKey(of: $0) == move.key }
            if let row { liftTop(row) }
        }
    }

    private func animateEnteringListMoves(_ moves: [ListMove], duration: Double) {
        guard !moves.isEmpty else { return }
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        for move in moves {
            guard let (scroll, top) = verticalListTop(move.list),
                  let row = move.list.children.first(where: { runtime.rowKey(of: $0) == move.key }),
                  let index = row.locals.last?.asInt,
                  move.list.rowOffsets.indices.contains(index),
                  move.list.rowHeightList.indices.contains(index) else { continue }
            let y = top + move.list.rowOffsets[index] - scroll.scrollOffset.y
            let height = move.list.rowHeightList[index]
            guard y < scroll.frame.height, y + height > 0 else { continue }
            let displacement = min(max(-height, move.oldY), scroll.frame.height) - y
            func animateLayer(_ layer: CALayer, by displacement: CGFloat) {
                let position = layer.position
                renderer.addResidual(layer, from: CGPoint(x: position.x, y: position.y + displacement), to: position,
                                     oldSize: layer.bounds.size, newSize: layer.bounds.size, curve: curve)
            }
            func animate(_ element: Element, hasMovingAncestor: Bool = false) {
                let layer = element.renderObject as? CALayer
                let movesWithLayer = layer?.superlayer != nil
                if let layer, movesWithLayer {
                    if !hasMovingAncestor { animateLayer(layer, by: displacement) }
                    if element.style.transition.isEmpty, (layer.animation(forKey: "appear") as? CABasicAnimation)?.keyPath == "opacity" {
                        layer.removeAnimation(forKey: "appear")
                    }
                }
                if let native = natives[ObjectIdentifier(element)]?.view, let layer = native.layer {
                    animateLayer(layer, by: native.superview?.isFlipped == true ? displacement : -displacement)
                }
                for child in element.children { animate(child, hasMovingAncestor: hasMovingAncestor || movesWithLayer) }
            }
            animate(row)
        }
    }

    private func setAnchoredOffset(_ s: Element, _ y: CGFloat) {
        traceGlideShift(s, y - s.scrollOffset.y, source: heldPosition != nil ? "held" : "anchor")
        s.scrollOffset.y = y
        s.sticksToBottom = y >= s.maxScrollOffset - 0.5
        var p: Element? = s
        while let x = p { x.touched = true; p = x.parent }
        onScroll?(s)
    }

    private func touchRows(in s: Element) {
        func tops(_ e: Element) {
            e.touched = true
            guard e.renderObject == nil else { return }
            for c in e.children { tops(c) }
        }
        for fe in runtime.lazyForEaches {
            guard let (sc, _) = verticalListTop(fe), sc === s else { continue }
            for row in fe.children { tops(row) }
            var p: Element? = fe
            while let x = p, x !== s { x.touched = true; p = x.parent }
        }
    }

    private func scrollOffsetsBeforeSettle() -> [(Element, CGFloat)] {
        guard !renderer.scrolls.isEmpty else { return [] }
        return renderer.scrolls.values.compactMap { $0.kind == .scroll ? ($0, $0.scrollOffset.y) : nil }
    }

    private func compensateSettle(_ before: [(Element, CGFloat)], removed: inout [Element], prefetch: Bool = false, only: Element? = nil) -> Bool {
        var any = false
        var start = before
        for round in 0..<2 {
            var trailMoved = false
            for (s, y) in start where s.scrollOffset.y != y {
                let d = s.scrollOffset.y - y
                traceGlideShift(s, d, source: "settle")
                renderer.addRowShift(ObjectIdentifier(s), d)
                touchRows(in: s)
                if let l = s.renderObject as? ScrollLayer {
                    l.shiftGlideOrigin(by: d)
                    if l.activeTrail != nil { l.shiftTrail(d); trailMoved = true }
                    if let from = l.revealFrom { l.revealFrom = CGPoint(x: from.x, y: from.y + d); trailMoved = true }
                }
                any = true
            }
            guard trailMoved, round == 0 else { break }
            start = before.map { ($0.0, $0.0.scrollOffset.y) }
            removed += settleLazyRows(prefetch: prefetch, only: only)
        }
        renderer.compensateShifts = true
        return any
    }

    private struct Resume {
        let scroll: Element
        let layer: ScrollLayer
        let navigation: ScrollLayer.Navigation
        let from: CGFloat
    }

    private func suspendNavigations() -> [Resume] {
        guard !renderer.scrolls.isEmpty else { return [] }
        var out: [Resume] = []
        for (_, s) in renderer.scrolls where s.kind == .scroll {
            guard let l = s.renderObject as? ScrollLayer, let n = l.activeNavigation else { continue }
            let exact = s.scrollOffset.y + l.residualOffsetY()
            let presented = min(max(0, exact), s.maxScrollOffset)
            l.cancelReveal()
            l.dropResiduals()
            s.scrollOffset.y = presented
            s.sticksToBottom = presented >= s.maxScrollOffset - 0.5
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.apply(offset: s.scrollOffset, contentSize: s.contentSize)
            CATransaction.commit()
            if abs(exact - presented) > 0.01 {
                l.addResidual(y: presented - exact, curve: Renderer.compensationCurve, offset: presented)
            }
            var p: Element? = s
            while let x = p { x.touched = true; p = x.parent }
            out.append(Resume(scroll: s, layer: l, navigation: n, from: presented))
        }
        return out
    }

    private func resumeTarget(_ r: Resume) -> CGFloat {
        let s = r.scroll
        return r.navigation.bottom ? s.maxScrollOffset : min(max(0, r.navigation.target + (s.scrollOffset.y - r.from)), s.maxScrollOffset)
    }

    private func resumeNavigations(_ resumes: [Resume]) {
        for r in resumes {
            let s = r.scroll, l = r.layer
            let remaining = max(r.navigation.end - l.localTime, 0.15)
            let target = resumeTarget(r)
            guard abs(target - s.scrollOffset.y) > 0.01 else {
                s.sticksToBottom = r.navigation.bottom || s.scrollOffset.y >= s.maxScrollOffset - 0.5
                continue
            }
            let old = s.scrollOffset.y
            let scale = max(1, l.contentsScale)
            let p0 = l.content.position.y
            l.extendTrail(old, target, until: l.localTime + remaining + 0.05)
            navigateScroll(s, by: target - old)
            let p1 = (-target * scale).rounded() / scale
            guard p0 != p1 else { continue }
            let a = CABasicAnimation(keyPath: "position")
            a.fromValue = NSValue(point: CGPoint(x: 0, y: p0 - p1))
            a.toValue = NSValue(point: .zero)
            a.isAdditive = true
            a.duration = remaining
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.addResidual(a, from: old, to: target)
            l.navigate(bottom: r.navigation.bottom, target: s.scrollOffset.y, duration: remaining, timing: r.navigation.timing)
        }
    }

    private func recordShifts(_ pins: [ScrollPin]) {
        for p in pins {
            let s = p.scroll
            let d = s.scrollOffset.y - p.offset
            guard d != 0 else { continue }
            (s.renderObject as? ScrollLayer)?.shiftGlideOrigin(by: d)
            traceGlideShift(s, d, source: heldPosition == nil && p.edge && s.anchorsBottom && p.populated ? "pin.contentResidual" : "pin.rowShift")
            let id = ObjectIdentifier(s)
            if heldPosition == nil, p.edge && s.anchorsBottom && p.populated {
                renderer.contentResiduals[id] = d
            } else {
                renderer.setRowShift(id, d)
                touchRows(in: s)
                if let l = s.renderObject as? ScrollLayer {
                    l.shiftTrail(d)
                    if let from = l.revealFrom { l.revealFrom = CGPoint(x: from.x, y: from.y + d) }
                }
            }
        }
    }

    private struct LazyAnchor {
        let rows: Element
        let scroll: Element
        let row: Int
        let offset: CGFloat
        let horizontal: Bool
    }

    private func lazyAnchors() -> [LazyAnchor] {
        var anchors: [LazyAnchor] = []
        for fe in runtime.lazyForEaches {
            guard let list = fe.layoutParent, fe.rowCount > 0, fe.offsetsValid, fe.rowOffsets.count == fe.rowCount else { continue }
            let horizontal = list.kind == .hlist
            guard horizontal else { continue }
            var offsetY = horizontal ? list.style.padding.leading : list.style.padding.top
            var node = list
            var scroller: Element?
            while true {
                offsetY += horizontal ? node.frame.minX : node.frame.minY
                guard let parent = node.layoutParent else { break }
                if parent.kind == (horizontal ? .hscroll : .scroll) { scroller = parent; break }
                node = parent
            }
            guard let scroll = scroller else { continue }
            let offsets = fe.rowOffsets
            let top = (horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) - offsetY
            var a = 0, b = offsets.count
            while a < b {
                let m = (a + b) / 2
                if offsets[m] <= top { a = m + 1 } else { b = m }
            }
            let row = max(0, a - 1)
            anchors.append(LazyAnchor(rows: fe, scroll: scroll, row: row, offset: offsets[row], horizontal: horizontal))
        }
        return anchors
    }

    @discardableResult
    private func keepAnchors(_ anchors: [LazyAnchor]) -> Bool {
        var moved: [Element] = []
        var shifted = false
        for a in anchors {
            let offsets = a.rows.rowOffsets
            guard a.row < offsets.count, offsets[a.row] != a.offset else { continue }
            let s = a.scroll
            if a.horizontal {
                let maxX = max(0, s.contentSize.width - s.frame.width)
                let x = min(max(0, s.scrollOffset.x + offsets[a.row] - a.offset), maxX)
                guard x != s.scrollOffset.x else { continue }
                s.scrollOffset.x = x
                shifted = true
                var p: Element? = s
                while let e = p { e.touched = true; p = e.parent }
                continue
            }
            let maxY = max(0, s.contentSize.height - s.frame.height)
            let y = min(max(0, s.scrollOffset.y + offsets[a.row] - a.offset), maxY)
            guard y != s.scrollOffset.y else { continue }
            s.scrollOffset.y = y
            if !moved.contains(where: { $0 === s }) { moved.append(s) }
        }
        for s in moved {
            var p: Element? = s
            while let x = p { x.touched = true; p = x.parent }
            onScroll?(s)
        }
        return shifted || !moved.isEmpty
    }

    private func settleLazyRows(prefetch: Bool = false, only: Element? = nil, excludingAnchors: Set<ObjectIdentifier> = []) -> [Element] {
        var removed: [Element] = []
        let alignment = minimalRevealAlignment.flatMap { $0.scroll === only ? $0 : nil }
        prefetchNear = false
        prefetchPending = false
        let start = CACurrentMediaTime()
        let deadline = prefetch ? start + prefetchSlice : nil
        var speculative = 0
        for round in 0..<6 {
            if let deadline, round > 0, CACurrentMediaTime() > deadline {
                prefetchPending = true
                break
            }
            let t0 = CACurrentMediaTime()
            guard realizeVisible(prefetch: prefetch, deadline: deadline, speculative: &speculative) else { break }
            let r = runtime.flush()
            removed += r.removed
            let t1 = CACurrentMediaTime()
            let anchors = lazyAnchors()
            let pins = alignment == nil ? capturePins(limit: 1, only: only, excluding: excludingAnchors) : []
            layoutEngine.layout(runtime.root, in: bounds.size)
            if keepAnchors(anchors) { prefetchNear = true }
            if applyPins(pins) { prefetchNear = true }
            if let alignment {
                let target = alignment.target(in: self).offset
                if target != alignment.scroll.scrollOffset.y {
                    setAnchoredOffset(alignment.scroll, target)
                    prefetchNear = true
                }
            }
            if applyHeldPosition() { prefetchNear = true }
            if prefetch {
                metrics.idleRealize += (t1 - t0) * 1000
                metrics.idleLayout += (CACurrentMediaTime() - t1) * 1000
            }
        }
        return removed
    }

    private func realizeVisible(prefetch: Bool, deadline: CFTimeInterval?, speculative: inout Int) -> Bool {
        let retained = retainedAccessibilityRow()
        var changed = retained?.created == true
        let lists = runtime.lazyForEaches
        if warm.widths.count > lists.count || warm.inputs.count > lists.count {
            let live = Set(lists.map { ObjectIdentifier($0) })
            var w = WarmState()
            swap(&w, &warm)
            w.upTo = w.upTo.filter { live.contains($0.key) }
            w.downTo = w.downTo.filter { live.contains($0.key) }
            w.widths = w.widths.filter { live.contains($0.key) }
            w.inputs = w.inputs.filter { live.contains($0.key) }
            w.templates = w.templates.filter { live.contains($0.key) }
            swap(&w, &warm)
        }
        for fe in lists {
            guard let list = fe.layoutParent, fe.rowCount > 0, fe.rowOffsets.count == fe.rowCount, !list.isInactiveAlternative else { continue }
            let horizontal = list.kind == .hlist
            var offsetY = horizontal ? list.style.padding.leading : list.style.padding.top
            var node = list
            var scroller: Element?
            while true {
                offsetY += horizontal ? node.frame.minX : node.frame.minY
                guard let parent = node.layoutParent else { break }
                if parent.kind == (horizontal ? .hscroll : .scroll) { scroller = parent; break }
                node = parent
            }
            let viewport = horizontal ? (scroller?.frame.width ?? bounds.width) : (scroller?.frame.height ?? bounds.height)
            let top = (horizontal ? (scroller?.scrollOffset.x ?? 0) : (scroller?.scrollOffset.y ?? 0)) - offsetY
            let offsets = fe.rowOffsets
            let grid = fe.isLazyGrid
            func firstIndex(atOrAfter y: CGFloat) -> Int {
                var a = 0, b = offsets.count
                while a < b {
                    let m = (a + b) / 2
                    if offsets[m] < y { a = m + 1 } else { b = m }
                }
                return grid ? fe.gridRowStart(max(0, a - 1)) : max(0, a - 1)
            }
            if prewarmsListText, !isLiveResizing, let first = firstIndexInView(offsets, top) {
                let rowsPerViewport = max(4, Int(viewport / max(1, fe.rowHeightEstimate)) * (fe.gridGeometry?.columns ?? 1))
                warmTexts(fe, around: first, viewportRows: rowsPerViewport)
            }
            var pinned = -1
            if !horizontal, fe.stickyRows != nil, let (r, _) = fe.stickyHeader(top: top + fe.stickyTopInset) {
                pinned = r
                if !fe.isLazyRowRealized(r), runtime.realize(fe, row: r) != nil { changed = true; prefetchNear = true }
            }
            var needLo = top - viewport * lazyViewportPadding
            var needHi = top + viewport * (1 + lazyViewportPadding)
            if !horizontal, let scroller, let reach = (scroller.renderObject as? ScrollLayer)?.glideAhead(at: scroller.scrollOffset.y) {
                needLo = min(needLo, reach.lowerBound - offsetY)
                needHi = max(needHi, reach.upperBound - offsetY + viewport)
            }
            if prefetch, !horizontal, let l = scroller?.renderObject as? ScrollLayer, l.revealFrom != nil, !l.minimalRevealActive, !l.hasResiduals, !(l.content.animationKeys() ?? []).contains(where: { $0.hasPrefix(LoomView.revealKey) }) {
                l.cancelReveal(keepMotion: true)
            }
            if !horizontal {
                let alignedStart = minimalRevealAlignment.flatMap { $0.scroll === scroller ? $0.animationStart()?.offset : nil }
                if let from = alignedStart ?? (scroller?.renderObject as? ScrollLayer)?.revealFrom?.y {
                    needLo = min(needLo, from - offsetY - viewport * 0.25)
                    needHi = max(needHi, from - offsetY + viewport * 1.25)
                }
            }
            if !horizontal, let trail = (scroller?.renderObject as? ScrollLayer)?.activeTrail {
                needLo = min(needLo, trail.lowerBound - offsetY - viewport * 0.25)
                needHi = max(needHi, trail.upperBound - offsetY + viewport * 1.25)
            }
            let first = firstIndex(atOrAfter: needLo)
            var probe: Bool?
            var probed = false
            var i = first
            while i < offsets.count && offsets[i] <= needHi {
                i = fe.firstUnrealizedLazyRow(from: i, offsets: offsets, limit: needHi, forward: true)
                guard i < offsets.count, offsets[i] <= needHi else { break }
                if probe == nil { probe = !fe.rowHeightList.contains(where: LayoutEngine.measured) }
                runtime.realize(fe, row: i)
                changed = true
                prefetchNear = true
                if probe == true {
                    probed = true
                    break
                }
                i += 1
            }
            if probed { continue }
            var budget = prefetch ? prefetchBudget : 0
            var down = i
            var up = first - 1
            let margin = grid ? (lazyGridMargin ?? lazyMargin) : lazyMargin
            var lo = top - viewport * margin
            var hi = top + viewport * (1 + margin)
            if prefetch, !horizontal, let scroller, let reach = (scroller.renderObject as? ScrollLayer)?.glideAhead(at: scroller.scrollOffset.y) {
                lo = min(lo, reach.lowerBound - offsetY - viewport * 0.25)
                hi = max(hi, reach.upperBound - offsetY + viewport * 1.25)
            }
            if !prefetch {
                let refill = min(lazyRefill, margin)
                let rlo = top - viewport * refill, rhi = top + viewport * (1 + refill)
                let nextBelow = fe.firstUnrealizedLazyRow(from: down, offsets: offsets, limit: rhi, forward: true)
                if nextBelow < offsets.count, offsets[nextBelow] <= rhi {
                    prefetchPending = true
                } else {
                    let nextAbove = fe.firstUnrealizedLazyRow(from: up, offsets: offsets, limit: rlo, forward: false)
                    if nextAbove >= 0, offsets[nextAbove] >= rlo { prefetchPending = true }
                }
            }
            let nearLo = top - renderer.keepMargin - viewport * 0.25, nearHi = top + viewport + renderer.keepMargin
            func overBudget() -> Bool {
                guard let deadline, speculative > 0, CACurrentMediaTime() > deadline else { return false }
                prefetchPending = true
                return true
            }
            while budget > 0 && (down < offsets.count && offsets[down] <= hi || up >= 0 && offsets[up] >= lo) {
                if down < offsets.count && offsets[down] <= hi {
                    if !fe.isLazyRowRealized(down) {
                        if overBudget() { break }
                        runtime.realize(fe, row: down)
                        budget -= 1
                        speculative += 1
                        changed = true
                        if offsets[down] <= nearHi || down + 1 < fe.renderedRange.upperBound { prefetchNear = true }
                    }
                    down += 1
                }
                if budget > 0 && up >= 0 && offsets[up] >= lo {
                    if !fe.isLazyRowRealized(up) {
                        if overBudget() { break }
                        runtime.realize(fe, row: up)
                        budget -= 1
                        speculative += 1
                        changed = true
                        if offsets[up] >= nearLo { prefetchNear = true }
                    }
                    up -= 1
                }
            }
            let slack = prefetch ? 0 : 0.5
            let keep = fe.isLazyGrid ? min(lazyKeep, lazyGridKeep) : lazyKeep
            let keepLo = min(needLo, top - viewport * max(0.25, keep + slack))
            let keepHi = max(needHi, top + viewport * max(1.25, 1 + keep + slack))
            let retainedIndex = retained.flatMap { $0.list === fe ? $0.index : nil } ?? -1
            let stale = staleRows(fe, offsets, keepLo: keepLo, keepHi: keepHi, pinned: pinned, retained: retainedIndex, limit: prefetch ? prefetchBudget * 2 : 1)
            if prefetch {
                for k in stale.prefix(prefetchBudget * 2) {
                    if overBudget() { break }
                    runtime.unrealize(fe, row: k)
                    speculative += 1
                    changed = true
                }
            } else if !stale.isEmpty {
                prefetchPending = true
            }
        }
        return changed
    }

    private func retainedAccessibilityRow() -> (list: Element, index: Int, created: Bool)? {
        guard trust == .app, let policy = accessibilityRowProxyPolicy?(), let model = policy.model, !policy.id.isEmpty else { return nil }
        if !policy.includes {
            let holdsVirtual = heldVirtualAccessibilityRowProxy?.matchesRowProxyModel(model, id: policy.id) == true
            let holdsVisible = heldVisibleAccessibilityRowProxy?.matchesRowProxyModel(model, id: policy.id) == true
            guard holdsVirtual || holdsVisible else { return nil }
        }
        let existing = element(id: policy.id)
        guard var row = existing ?? runtime.realizeRow(withId: policy.id) else { return nil }
        while let parent = row.parent {
            if parent.isLazy, let index = row.locals.last?.asInt {
                return (parent, index, existing == nil)
            }
            row = parent
        }
        return nil
    }

    func staleRows(_ fe: Element, _ offsets: [CGFloat], keepLo: CGFloat, keepHi: CGFloat, pinned: Int, retained: Int, limit: Int) -> [Int] {
        guard let span = fe.realizedSpan, span.upperBound < offsets.count else { return [] }
        if offsets[span.lowerBound] >= keepLo, offsets[span.upperBound] <= keepHi,
           (fe.layoutParent?.style.spacing ?? 0) >= 0 { return [] }
        guard let rows = fe.lazyRows, rows.count == offsets.count else { return [] }
        var selectedRow: Int?
        if activeTextSearches > 0, textSelection.hasSelection {
            var selected = textSelection.element
            while let element = selected {
                if element.parent === fe { selectedRow = element.locals.last?.asInt; break }
                selected = element.parent
            }
        }
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] < keepLo { a = m + 1 } else { b = m }
        }
        let keepFirst = fe.isLazyGrid ? fe.gridRowStart(max(0, a - 1)) : max(0, a - 1)
        a = keepFirst
        b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] <= keepHi { a = m + 1 } else { b = m }
        }
        let keepEnd = a
        let below = span.lowerBound..<max(span.lowerBound, min(keepFirst, span.upperBound + 1))
        let above = max(keepEnd, span.lowerBound)..<max(keepEnd, span.lowerBound, span.upperBound + 1)
        var stale: [Int] = []
        if below.count + above.count > fe.children.count * 4 {
            for row in fe.children {
                guard let k = row.locals.last?.asInt, k >= 0, k < offsets.count else { continue }
                if (k < keepFirst || k >= keepEnd) && k != pinned && k != retained && k != selectedRow {
                    stale.append(k)
                    if stale.count >= limit { break }
                }
            }
            return stale
        }
        for k in below where rows[k] != nil && k != pinned && k != retained && k != selectedRow {
            stale.append(k)
            if stale.count >= limit { return stale }
        }
        for k in above.reversed() where rows[k] != nil && k != pinned && k != retained && k != selectedRow {
            stale.append(k)
            if stale.count >= limit { return stale }
        }
        return stale
    }

    private func firstIndexInView(_ offsets: [CGFloat], _ top: CGFloat) -> Int? {
        guard !offsets.isEmpty else { return nil }
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] < top { a = m + 1 } else { b = m }
        }
        return min(a, offsets.count - 1)
    }

    private func horizontalTarget(_ event: NSEvent, at p: CGPoint) -> Element? {
        let phase = event.phase, momentum = event.momentumPhase
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continuing = stripUndecided && phase.contains(.began) && !bufferedStripEvents.isEmpty
            scrollLatched = true
            latchedStrip = horizontalScroll(at: p)
            stripUndecided = latchedStrip?.style.stripWheel == true
            if !continuing || !stripUndecided { bufferedStripEvents.removeAll() }
            releasedStripEvents.removeAll()
            return decideStrip(event)
        }
        if phase.isEmpty && momentum.isEmpty {
            scrollLatched = false
            latchedStrip = nil
            stripUndecided = false
            bufferedStripEvents.removeAll()
            return horizontalScroll(at: p).flatMap { stripTakes(event, $0) }
        }
        guard scrollLatched else { return horizontalScroll(at: p).flatMap { stripTakes(event, $0) } }
        let strip = decideStrip(event)
        if momentum.contains(.ended) || phase.contains(.cancelled) { scrollLatched = false; latchedStrip = nil; stripUndecided = false; bufferedStripEvents.removeAll() }
        guard let e = strip, e.rendered, e.contentSize.width > e.frame.width else { return nil }
        return e
    }

    private func decideStrip(_ event: NSEvent) -> Element? {
        guard let strip = latchedStrip else { return nil }
        guard stripUndecided else { return strip }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        guard dx != 0 || dy != 0 else {
            bufferedStripEvents.append(event)
            return strip
        }
        stripUndecided = false
        guard abs(dx) > abs(dy) else {
            latchedStrip = nil
            releasedStripEvents = bufferedStripEvents
            bufferedStripEvents.removeAll()
            return nil
        }
        bufferedStripEvents.removeAll()
        return strip
    }

    private func stripTakes(_ event: NSEvent, _ strip: Element) -> Element? {
        guard strip.style.stripWheel else { return strip }
        return abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? strip : nil
    }

    func horizontalScroll(at p: CGPoint) -> Element? {
        if stripsChecked !== runtime {
            stripsChecked = runtime
            hasStrips = runtime.document.nodes.contains { $0.kind == .hscroll && $0.prop(.pager) == nil }
        }
        guard hasStrips else { return nil }
        return hit(runtime.root, p, { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width })?.0
    }

    public func scroll(_ e: Element, byX dx: CGFloat) {
        let maxX = max(0, e.contentSize.width - e.frame.width)
        let x = min(max(0, e.scrollOffset.x + dx), maxX)
        guard x != e.scrollOffset.x else { return }
        e.scrollOffset.x = x
        applyScroll(e)
    }

    public func scroll(_ e: Element, by dy: CGFloat) {
        scrollByUser(e, by: dy)
    }

    func navigateScroll(_ e: Element, by dy: CGFloat, aligning: LoomMinimalRevealAlignment? = nil) {
        layerScroll?.resetGlide(e)
        let previousAlignment = minimalRevealAlignment
        minimalRevealAlignment = aligning
        renderer.navigating = true
        defer {
            renderer.navigating = false
            minimalRevealAlignment = previousAlignment
        }
        moveScroll(e, by: dy)
    }

    func moveScroll(_ e: Element, by dy: CGFloat) {
        let maxY = max(0, e.contentSize.height - e.frame.height)
        let y = min(max(0, e.scrollOffset.y + dy), maxY)
        guard y != e.scrollOffset.y else { return }
        e.scrollOffset.y = y
        e.sticksToBottom = y >= maxY - 0.5
        applyScroll(e)
    }

    public func scrollByUser(_ e: Element, by dy: CGFloat) {
        cancelPendingMinimalReveal()
        releaseHeldPositionForNavigation(e)
        var frozen = false
        if let l = e.renderObject as? ScrollLayer, l.hasResiduals || l.revealFrom != nil || l.glideTrack != nil {
            let exact = e.scrollOffset.y + l.residualOffsetY()
            let presented = min(max(0, exact), e.maxScrollOffset)
            l.cancelReveal()
            l.dropResiduals()
            e.scrollOffset.y = presented
            if abs(exact - presented) > 0.01 {
                l.addResidual(y: presented - exact, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0), offset: presented)
            }
            frozen = true
        }
        let before = e.scrollOffset.y
        moveScroll(e, by: dy)
        if frozen && e.scrollOffset.y == before {
            e.sticksToBottom = before >= e.maxScrollOffset - 0.5
            applyScroll(e)
        }
    }

    private func listScrollOffsets(_ scroll: Element) -> Range<CGFloat>? {
        let y = scroll.scrollOffset.y
        let bottom = y + scroll.frame.height
        for list in lazyLists(in: scroll) where list.stickyRows == nil && !list.isLazyGrid {
            guard let (_, origin) = verticalListTop(list), let span = list.realizedSpan else { continue }
            let offsets = list.rowOffsets
            guard offsets.indices.contains(span.upperBound),
                  y > origin + offsets[span.lowerBound], bottom < origin + offsets[span.upperBound] else { continue }
            func nextBoundary(after point: CGFloat) -> Int {
                var lower = span.lowerBound
                var upper = span.upperBound
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if origin + offsets[middle] <= point { lower = middle + 1 } else { upper = middle }
                }
                return lower
            }
            let first = nextBoundary(after: y)
            let last = nextBoundary(after: bottom)
            let lower = max(origin + offsets[first - 1], origin + offsets[last - 1] - scroll.frame.height)
            let upper = min(origin + offsets[first], origin + offsets[last] - scroll.frame.height)
            if lower < upper { return lower..<upper }
        }
        return nil
    }

    private var listWindowEligible: Bool {
        plugins.isEmpty && !renderer.tracksHostedGlass && !renderer.hasPlayableMedia
            && renderer.controls.isEmpty && tooltipTags.isEmpty && interactionHidden.isEmpty
    }

    private func scrollWithinListWindow(_ scroll: Element) -> Bool {
        guard let window = listScrollWindow, window.scroll == ObjectIdentifier(scroll),
              scroll.scrollOffset.y > window.offsets.lowerBound, window.offsets.contains(scroll.scrollOffset.y),
              !hasPendingUpdate, !isLiveResizing, !heldBlocksFastPath(scroll), minimalRevealAlignment == nil,
              listWindowEligible,
              let layer = scroll.renderObject as? ScrollLayer, layer.revealFrom == nil,
              layer.trail == nil, !layer.hasResiduals, layer.glideReach == 0 else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.apply(offset: scroll.scrollOffset, contentSize: scroll.contentSize)
        CATransaction.commit()
        return true
    }

    public var isApplyingScroll: Bool { applyingScrollDepth > 0 }
    private var applyingScrollDepth = 0
    public private(set) var scrollAppliedWithinListWindow = false

    func applyScroll(_ e: Element) {
        LoomFrameCommit.frame(drains: !updating) { applyScrollStep(e) }
    }

    private func applyScrollStep(_ e: Element) {
        invalidateRenderedText()
        let entry = LoomGlideTrace.enabled ? CACurrentMediaTime() : 0
        applyingScrollDepth += 1
        defer { applyingScrollDepth -= 1 }
        scrollAppliedWithinListWindow = false
        if pacesHostedStartsWhileScrolling { noteHostedScroll(e.scrollOffset) }
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        let scrollRuntime = requiresMainThreadHostText ? runtime : nil
        if renderer.tracksHostedGlass { renderer.noteHostedGlassScroll(e) }
        if let s = e.renderObject as? ScrollLayer, s.horizontal, s.revealFrom != nil, s.revealTarget != e.scrollOffset.x { s.cancelReveal() }
        if e.kind == .scroll {
            onScroll?(e)
            checkLoadMore(scrolled: e)
        }
        let publishedGeometry = runtime.hasGeometryBindings && publishGeometry(scrolled: e)
        if coalescesListScrollUpdates {
            if e.kind == .scroll, !publishedGeometry, scrollWithinListWindow(e) {
                scrollAppliedWithinListWindow = true
                if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
                if !scrollObservers.isEmpty { notifyScrollObservers(e, runtime: scrollRuntime) }
                return
            }
            listScrollWindow = nil
        }
        defer { refreshInlinePlayback() }
        if !plugins.isEmpty { for p in plugins { p.didScroll(self, e) } }
        let movable = e.kind == .scroll && !isLiveResizing
            && !heldBlocksFastPath(e) && minimalRevealAlignment == nil
            && interactionHidden.isEmpty
        var canMoveViewport = movable && !e.touched
        let followsNativeContent = !updatesNativeContentOnScroll && hostedViewsFollowScroll
        let layerOnlyScroll = movable && !followsNativeContent && coalescesListScrollUpdates
            && listWindowEligible && !hasPendingUpdate && !publishedGeometry
            && !inactivePaused && revealSession == nil && closingReveals.isEmpty
            && accessibilityRowProxyPolicy?().model == nil
        let layerOnlyList = layerOnlyScroll && !e.touched
        canMoveViewport = canMoveViewport && (followsNativeContent || layerOnlyList)
        let glidesRows = movable && (followsNativeContent || layerOnlyScroll) && !inactivePaused
            && revealSession == nil && closingReveals.isEmpty
            && (e.renderObject as? ScrollLayer)?.glideTrack != nil
        var path: [(Element, CGRect)] = []
        var p: Element? = e.parent
        while let x = p {
            if !x.touched && x.dirty.isEmpty {
                path.append((x, x.frame))
            } else {
                canMoveViewport = false
            }
            x.touched = true
            p = x.parent
        }
        e.touched = true
        completeHeldUpdate()
        if let scrollRuntime, self.runtime !== scrollRuntime { return }
        let t0 = CACurrentMediaTime()
        var removed: [Element] = []
        var compensated = false
        let t1: CFTimeInterval
        defer { if compensated { renderer.clearRowShifts() }; renderer.compensateShifts = false }
        if canMoveViewport, !runtime.hasPendingChanges, !runtime.mergeLazyRowRemovals(into: &removed),
           path.allSatisfy({ $0.0.frame == $0.1 && $0.0.dirty.isEmpty }),
           let (layer, needsPrefetch) = renderer.moveCoveredList(e, padding: lazyViewportPadding, margin: lazyMargin, keep: lazyKeep,
                                                               refill: lazyRefill, layerOnly: layerOnlyList) {
            t1 = t0
            e.touched = false
            for (ancestor, _) in path { ancestor.touched = false }
            if needsPrefetch { prefetchPending = true }
            if let container = mediaContainers[ObjectIdentifier(e)] {
                container.place(frame: container.frame, content: layer.content)
            }
            if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
        } else if glidesRows, !runtime.hasPendingChanges, removed.isEmpty,
                  path.allSatisfy({ $0.0.frame == $0.1 && $0.0.dirty.isEmpty }),
                  realizeGlideRows(e, path: path, removed: &removed) {
            t1 = CACurrentMediaTime()
        } else {
            let offsets = e.kind == .scroll ? [(e, e.scrollOffset.y)] : []
            removed = settleLazyRows(only: e.kind == .scroll ? e : nil)
            if isLiveResizing && layoutEngine.hasDeferredResize {
                layoutEngine.layout(runtime.root, in: bounds.size)
            }
            compensated = compensateSettle(offsets, removed: &removed, only: e.kind == .scroll ? e : nil)
            runtime.mergeLazyRowRemovals(into: &removed)
            if let alignment = minimalRevealAlignment, alignment.scroll === e, let layer = e.renderObject as? ScrollLayer, let start = alignment.animationStart() {
                if alignment.target(in: self).canAnimate {
                    if !start.near { layer.dropResiduals() }
                    layer.revealFrom = CGPoint(x: e.scrollOffset.x, y: start.offset)
                    layer.revealTarget = e.scrollOffset.y
                    layer.minimalRevealActive = true
                } else {
                    layer.dropResiduals()
                }
            }
            t1 = CACurrentMediaTime()
            renderer.scrollPath = path.compactMap { $0.0.frame == $0.1 && $0.0.dirty.isEmpty ? $0.0 : nil }
            #if DEBUG || LOOM_DIAGNOSTICS
            runtime.diagnostics?.onRender?("scroll viewport")
            #endif
            renderer.render(runtime.root, removed: removed, animation: 0)
            renderer.scrollPath = []
            if !interactionHidden.isEmpty { applyInteractionHidden() }
            if inactivePaused { syncInactivePause() }
            if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
            if revealSession != nil || !closingReveals.isEmpty { syncReveal() }
        }
        if renderer.prefetchWanted {
            layersPending = true
            prefetchPending = true
        }
        schedulePrefetch()
        metrics.lastRender = (CACurrentMediaTime() - t1) * 1000
        if entry > 0, CACurrentMediaTime() - entry > 0.003 {
            LoomGlideTrace.log("scroll.apply total=\(String(format: "%.2f", (CACurrentMediaTime() - entry) * 1000)) before=\(String(format: "%.2f", (t0 - entry) * 1000)) layout=\(String(format: "%.2f", (t1 - t0) * 1000)) render=\(String(format: "%.2f", (CACurrentMediaTime() - t1) * 1000)) moved=\(t1 == t0) removed=\(removed.count)")
        }
        metrics.lastFlush = 0
        metrics.lastLayout = (t1 - t0) * 1000
        metrics.elements = runtime.liveElements
        metrics.liveLayers = renderer.liveLayers
        metrics.createdLayers = renderer.createdLayers
        guard finishLazyRowRemovals(removed) else { return }
        onUpdate?(metrics)
        if coalescesListScrollUpdates, e.kind == .scroll, listWindowEligible, let window = listScrollOffsets(e) {
            listScrollWindow = (ObjectIdentifier(e), window)
        }
        if !scrollObservers.isEmpty, e.kind == .scroll || (e.kind == .hscroll && !e.style.pager) { notifyScrollObservers(e, runtime: scrollRuntime) }
    }

    static let glideRowsPerFrame = 4

    private func realizeGlideRows(_ e: Element, path: [(Element, CGRect)], removed: inout [Element]) -> Bool {
        guard let layer = e.renderObject as? ScrollLayer, let host = renderer.scopedScrollHost(e) else { return false }
        let lists = lazyLists(in: e)
        guard onlyScrollTouched(e, path), lists.count == 1, let fe = lists.first, !fe.isLazyGrid, fe.stickyRows == nil,
              fe.rowCount > 0, fe.rowOffsets.count == fe.rowCount, fe.rowHeightList.contains(where: LayoutEngine.measured),
              let (_, origin) = verticalListTop(fe) else { return false }
        let viewport = e.frame.height
        let top = e.scrollOffset.y - origin
        var needLo = top - viewport * lazyViewportPadding
        var needHi = top + viewport * (1 + lazyViewportPadding)
        if let reach = layer.glideAhead(at: e.scrollOffset.y) {
            needLo = min(needLo, reach.lowerBound - origin)
            needHi = max(needHi, reach.upperBound - origin + viewport)
        }
        let offsets = fe.rowOffsets
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] < needLo { a = m + 1 } else { b = m }
        }
        var missing: [Int] = []
        var i = max(0, a - 1)
        while i < offsets.count && offsets[i] <= needHi {
            i = fe.firstUnrealizedLazyRow(from: i, offsets: offsets, limit: needHi, forward: true)
            guard i < offsets.count, offsets[i] <= needHi else { break }
            missing.append(i)
            guard missing.count <= LoomView.glideRowsPerFrame else { return false }
            i += 1
        }
        if !missing.isEmpty {
            let anchors = lazyAnchors()
            let pins = capturePins(limit: 1, only: e)
            for k in missing { runtime.realize(fe, row: k) }
            removed += runtime.flush().removed
            layoutEngine.layout(runtime.root, in: bounds.size)
            let anchored = keepAnchors(anchors)
            let pinned = applyPins(pins)
            guard !anchored, !pinned, removed.isEmpty, !runtime.hasPendingChanges, onlyScrollTouched(e, path) else { return false }
        }
        let keepLo = min(needLo, top - viewport * max(0.25, lazyKeep + 0.5))
        let keepHi = max(needHi, top + viewport * max(1.25, 1 + lazyKeep + 0.5))
        if !staleRows(fe, offsets, keepLo: keepLo, keepHi: keepHi, pinned: -1, retained: -1, limit: 1).isEmpty { prefetchPending = true }
        renderGlideScroll(e, layer, host: host, path: path, asyncText: false)
        return true
    }

    private func onlyScrollTouched(_ e: Element, _ path: [(Element, CGRect)]) -> Bool {
        var child = e
        for (x, frame) in path {
            guard x.frame == frame, x.dirty.isEmpty, x.children.allSatisfy({ $0 === child || !$0.touched }) else { return false }
            child = x
        }
        return true
    }

    private func glideScrollPath(requiresGlide: Bool = true) -> (scroll: Element, path: [(Element, CGRect)])? {
        guard let scroll = firstScroll(), !requiresGlide || (scroll.renderObject as? ScrollLayer)?.glideTrack != nil,
              interactionHidden.isEmpty, !inactivePaused, !isLiveResizing else { return nil }
        var path: [(Element, CGRect)] = []
        var node = scroll.parent
        while let x = node {
            path.append((x, x.frame))
            node = x.parent
        }
        return (scroll, path)
    }

    private func renderGlideScroll(_ e: Element, _ layer: ScrollLayer, host: CALayer, path: [(Element, CGRect)], removed: [Element] = [], asyncText: Bool) {
        let controls = renderer.controls.count
        let raised = renderer.scrollRaised.count
        e.touched = true
        renderer.renderScroll(e, host: host, removed: removed, asyncText: asyncText)
        for (ancestor, _) in path { ancestor.touched = false }
        if renderer.controls.count != controls || renderer.scrollRaised.count != raised || !renderer.walkedControls.isEmpty {
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
        } else if let container = mediaContainers[ObjectIdentifier(e)] {
            container.place(frame: container.frame, content: layer.content)
        }
        if hasTooltips { syncTooltips() }
    }

    private func notifyScrollObservers(_ e: Element, runtime: LoomRuntime?) {
        let observers = scrollObservers
        for (_, strips, observer) in observers {
            if let runtime, self.runtime !== runtime { break }
            if e.kind == .hscroll, !strips { continue }
            observer(e)
        }
    }

    public func scrollElement(id: String) -> Element? {
        if scrollsByIDGeneration != runtime.scrollTargetGeneration {
            scrollsByID.removeAll(keepingCapacity: true)
            missingScrolls.removeAll(keepingCapacity: true)
            scrollsByIDGeneration = runtime.scrollTargetGeneration
        } else if let cached = scrollsByID[id] {
            if let element = cached.element, element.style.id == id { return element }
        } else if missingScrolls.contains(id) {
            return nil
        }
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll, element.style.id == id { return element }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        let scroll = visit(runtime.root)
        if let scroll {
            scrollsByID[id] = CachedScroll(element: scroll)
        } else if committed {
            missingScrolls.insert(id)
        }
        return scroll
    }

    @discardableResult
    public func scroll(id: String, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timingFunction: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let scroll = scrollElement(id: id) else { return false }
        self.scroll(scroll, toOffset: y, animated: animated, duration: duration, timingFunction: timingFunction, completion: completion)
        return true
    }

    public func firstScroll() -> Element? {
        if firstScrollGeneration == runtime.scrollTargetGeneration { return cachedFirstScroll }
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll { return element }
            for child in element.children {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        let scroll = visit(runtime.root)
        cachedFirstScroll = scroll
        firstScrollGeneration = runtime.scrollTargetGeneration
        return scroll
    }

    public private(set) var playbackActive = true

    public func setPlaybackActive(_ active: Bool) {
        guard playbackActive != active else { return }
        playbackActive = active
        if !active { releasePointerLock() }
        if active {
            LoomView.resume(content)
            runtime.activateSources()
        } else {
            LoomView.pause(content)
            runtime.suspendSources()
        }
        frameClock?.refresh()
    }

    public var acceptsFocus = true
    public var preservesPointerFocus: ((CGPoint) -> Bool)?
    public var requiresTopmostPressTarget: ((Element) -> Bool)?
    public var usesWindowPointerForPressTarget: ((Element) -> Bool)?
    public var scalesHostLayerOnPress = false

    public override var acceptsFirstResponder: Bool {
        guard acceptsFocus else { return false }
        guard let event = NSApp?.currentEvent, event.type == .leftMouseDown,
              let window, event.window === window else { return true }
        let point = convert(event.locationInWindow, from: nil)
        if pointerDeclinesFocus(at: point) { return false }
        guard let preservesPointerFocus else { return true }
        return !preservesPointerFocus(point)
    }

    private func takeFocus(at point: CGPoint) {
        if acceptsFocus, !pointerDeclinesFocus(at: point), preservesPointerFocus?(point) != true {
            window?.makeFirstResponder(self)
        }
    }

    private func pressedHit(_ element: Element, at point: CGPoint) -> CGPoint? {
        if requiresTopmostPressTarget?(element) == true {
            guard let (target, local) = hit(runtime.root, point, isInteractive), target === element else { return nil }
            return local
        }
        return hit(runtime.root, point, { $0 === element })?.1
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public var onKeyboardFocus: ((Bool) -> Void)?

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onKeyboardFocus?(true) }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        clearTextSelection()
        let resigned = super.resignFirstResponder()
        if resigned {
            releasePointerLock()
            hideInputCaptureHint()
            onKeyboardFocus?(false)
        }
        return resigned
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { releasePointerLock() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            runtime.cancelScheduledActions()
            if runtime.trust < .app { runtime.cancelPendingAwaits() }
            endLiveResizeState(relayout: false)
        } else if !inLiveResize, liveResizing || resizedWidthDuringLiveResize || layoutEngine.visibleResizeOnly {
            endLiveResizeState(relayout: true)
        }
        if window == nil { cancelReorder(revert: true); endGlassPress(animated: false); pressEnd(at: nil); cancelScrollGestures() }
        if window == nil { finishAllReveals() }
        if window == nil { endPaging() }
        if window == nil { cancelToggleDrag(); removeToggleEscape() }
        observeKeyWindow(window)
        if window == nil { clearTextSelection(); updateLinkCursor(nil) }
        if window != nil {
            joinedWindow = true
            refreshAfterReveal {
                renderer.reviveAnimations()
                frameClock?.reattach()
                refreshFireTimers()
            }
        } else {
            frameClock?.reattach()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        releasePointerLock()
        frameClock?.refresh()
        refreshInlinePlayback()
        refreshFireTimers()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshAfterReveal {
            frameClock?.refresh()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    func refreshFireTimers() {
        renderer.fireTimersVisible = window != nil && !isHiddenOrHasHiddenAncestor
    }

    public override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(copy(_:)) { return selectedText != nil }
        return super.responds(to: aSelector)
    }

    private var trackingArea: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingArea == nil else { return }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    static var primaryButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    public override func mouseMoved(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if let stale = pressed, !LoomView.primaryButtonDown() {
            pressed = nil
            firedOnPress = false
            setPressed(stale, false)
        }
        let p = convert(event.locationInWindow, from: nil)
        withPointerHits(at: p) {
            updateLinkCursor(p)
            updateHover(p)
            updateChartHover(p)
            if !renderer.scrolls.isEmpty { layerScrollMotion.hover(at: p) }
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        updateHover(p)
        updateChartHover(p)
    }

    public override func mouseExited(with event: NSEvent) {
        updateLinkCursor(nil)
        updateHover(nil)
        updateChartHover(nil)
        layerScroll?.hover(at: nil)
    }

    func applyChartRange(_ e: Element, _ range: ClosedRange<Double>, dragging: Bool = false) {
        let chart = ChartSiblings.find(from: e).chart
        if (e.renderObject as? ChartPreviewLayer)?.isPieZoomed == true {
            chart?.applyInteractiveRange(range)
            return
        }
        if let chart,
           chart.owner?.style.chartRangeBinding == e.style.chartRangeBinding {
            chart.applyInteractiveRange(range, dragging: dragging)
        }
        if e.style.chartRangeBinding != nil || e.style.onChange != nil {
            runtime.writeChartRange(e, range)
        }
    }

    func applyChartVisible(_ e: Element, _ ids: [String]) {
        if e.style.chartVisibleBinding != nil || e.style.onChange != nil {
            runtime.writeChartVisible(e, ids)
        }
        if e.style.chartVisibleBinding == nil {
            let siblings = ChartSiblings.find(from: e)
            siblings.chart?.applyInteractiveVisible(ids)
            siblings.preview?.applyInteractiveVisible(ids)
        }
    }

    private func updateChartHover(_ p: CGPoint?) {
        if renderer.pieCharts.count > 0 || hoveredChart != nil {
            let target = p.flatMap { hit(runtime.root, $0) { $0.kind == .pieChart } }
            if let old = hoveredChart, old !== target?.0 { (old.renderObject as? PieChartLayer)?.hover(nil) }
            hoveredChart = target?.0
            if let (e, local) = target { (e.renderObject as? PieChartLayer)?.hover(local) }
        }
        if renderer.charts.count > 0 || hoveredNativeChart != nil {
            let target = p.flatMap { hit(runtime.root, $0) { $0.kind == .chart } }
            if let old = hoveredNativeChart, old !== target?.0 { (old.renderObject as? ChartLayer)?.hover(at: nil) }
            hoveredNativeChart = target?.0
            if let (e, local) = target { (e.renderObject as? ChartLayer)?.hover(at: local) }
        }
        if renderer.chartPreviews.count > 0, let p, let (e, local) = hit(runtime.root, p, { $0.kind == .chartPreview }), let l = e.renderObject as? ChartPreviewLayer, let cursor = l.cursor(at: local) {
            cursor.set()
        }
    }
}
