import AppKit
import LoomCore

final class LoomFrameClock: NSObject {
    final class Subscriber {
        let interval: CFTimeInterval
        let fast: Bool
        let tick: (Double) -> Void
        var last: CFTimeInterval = 0

        init(maxFps: Double, fast: Bool = false, tick: @escaping (Double) -> Void) {
            self.interval = maxFps > 0 ? 1 / maxFps : 0
            self.fast = fast
            self.tick = tick
        }
    }

    weak var view: NSView?
    private var subscribers: [Int: Subscriber] = [:]
    private var nextId = 0
    private var link: AnyObject?
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private weak var observedWindow: NSWindow?
    private weak var animationLayer: CALayer?
    private var animationsPaused = false
    private var batchesFrames = false
    private(set) var frames = 0
    private(set) var pacer = LoomFramePacer()
    private(set) var paces = false
    private var extraWork: CFTimeInterval = 0
    private(set) var rateDivisor = 1
    private var pacingGeneration = -1
    private var nativeRate: Float = 60
    private var timerRate: Double = 0
    private(set) var frameTarget: CFTimeInterval = 0
    private(set) var framePeriod: CFTimeInterval = 0

    init(view: NSView) {
        self.view = view
    }

    deinit {
        stop()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var isRunning: Bool { link != nil || timer != nil }
    var subscriberCount: Int { subscribers.count }

    func add(maxFps: Double, fast: Bool = false, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = Subscriber(maxFps: maxFps, fast: fast, tick: tick)
        refresh()
        return { [weak self] in
            guard let self = self else { return }
            self.subscribers[id] = nil
            self.refresh()
        }
    }

    var visibilityOverride: Bool?
    static var assumeVisible = false

    var isVisible: Bool {
        if (view as? LoomView)?.playbackActive == false { return false }
        if let v = visibilityOverride { return v }
        guard let view = view, let window = view.window else { return false }
        return (LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible))
            && !window.isMiniaturized && !view.isHiddenOrHasHiddenAncestor && !view.bounds.isEmpty
    }

    func pauseAnimationsWhenHidden(in layer: CALayer?) {
        guard layer !== animationLayer else { return }
        if animationsPaused, let old = animationLayer { LoomView.resume(old) }
        animationsPaused = false
        animationLayer = layer
        refresh()
    }

    func refresh() {
        observe(subscribers.isEmpty && animationLayer == nil ? nil : view?.window)
        if subscribers.isEmpty && animationLayer == nil {
            if isRunning { stop() }
            return
        }
        let visible = isVisible
        if let layer = animationLayer, animationsPaused == visible {
            if visible { LoomView.resume(layer) } else { LoomView.pause(layer) }
            animationsPaused = !visible
        }
        let run = !subscribers.isEmpty && visible
        if run && !isRunning { start() } else if !run && isRunning { stop() }
        if run { updateRate() }
        syncBatching()
    }

    private func syncBatching() {
        let batches = isRunning && wantsFast
        guard batches != batchesFrames else { return }
        batchesFrames = batches
        if batches { LoomFrameCommit.beginFrames() } else { LoomFrameCommit.endFrames() }
    }

    func reattach() {
        stop()
        refresh()
    }

    private func observe(_ window: NSWindow?) {
        guard window !== observedWindow else { return }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        observedWindow = window
        guard let window = window else { return }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.refresh() })
        }
    }

    private var maxRate: Float {
        let intervals = subscribers.values.map { $0.interval }
        guard !intervals.contains(0) else { return 0 }
        return Float(1 / (intervals.min() ?? 1 / 60))
    }

    private var wantsFast: Bool { subscribers.values.contains { $0.fast } }

    private var screenRate: Float {
        Float(view?.window?.screen?.loomMaximumFramesPerSecond ?? 60)
    }

    private var requestedRate: Float {
        if wantsFast { return screenRate }
        let rate = maxRate
        return rate > 0 ? rate : screenRate
    }

    private var topRate: Float { min(LoomFramePacing.topRate, screenRate) }

    var divisor: Int {
        guard screenRate >= LoomFramePacing.pacedScreenRate else { return 1 }
        if let fixed = LoomFramePacing.mode.divisor(top: Double(topRate)) { return fixed }
        return max(LoomFramePacing.systemCapped ? 2 : 1, pacer.divisor)
    }

    private var pacedRate: Float? {
        let k = divisor
        guard k > 1 else { return nil }
        let rate = topRate / Float(k)
        return requestedRate > rate ? rate : nil
    }

    @available(macOS 12.0, *)
    static func steadyRange(_ rate: Float) -> CAFrameRateRange {
        CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    @available(macOS 12.0, *)
    static func fastRange(screenRate: Float, lowPower: Bool) -> CAFrameRateRange? {
        guard !lowPower, screenRate >= 80 else { return nil }
        let top = min(120, screenRate)
        return CAFrameRateRange(minimum: 80, maximum: top, preferred: top)
    }

    @available(macOS 12.0, *)
    var frameRateRange: CAFrameRateRange {
        let paced = pacedRate
        if wantsFast {
            if let paced { return LoomFrameClock.steadyRange(paced) }
            return LoomFrameClock.fastRange(screenRate: screenRate, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) ?? .default
        }
        let rate = paced ?? maxRate
        return rate > 0 ? CAFrameRateRange(minimum: min(rate, 10), maximum: rate, preferred: rate) : .default
    }

    private var desiredTimerRate: Double {
        let rate = wantsFast ? Double(max(60, screenRate)) : maxRate > 0 ? Double(maxRate) : 60
        return pacedRate.map { min(rate, Double($0)) } ?? rate
    }

    private func updateRate() {
        pacingGeneration = LoomFramePacing.generation
        nativeRate = topRate
        let paced = pacedRate
        rateDivisor = paced == nil ? 1 : divisor
        paces = LoomFramePacing.mode == .auto && screenRate >= LoomFramePacing.pacedScreenRate && requestedRate > topRate / Float(LoomFramePacer.lowest)
        if #available(macOS 14.0, *), let link = link as? CADisplayLink {
            let range = frameRateRange
            if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
        } else if let timer {
            let rate = desiredTimerRate
            if rate != timerRate {
                timerRate = rate
                timer.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
            }
        }
    }

    private func start() {
        for s in subscribers.values { s.last = 0 }
        LoomFramePacing.observeSystem()
        pacer.resume(at: CACurrentMediaTime())
        extraWork = 0
        if #available(macOS 14.0, *), let view = view {
            let link = view.displayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let rate = desiredTimerRate
            timerRate = rate
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.timerStep() }
            t.resume()
            timer = t
        }
    }

    private func stop() {
        if #available(macOS 14.0, *), let link = link as? CADisplayLink { link.invalidate() }
        link = nil
        timer?.cancel()
        timer = nil
        timerRate = 0
        syncBatching()
    }

    @available(macOS 14.0, *)
    @objc private func step(_ link: CADisplayLink) {
        if pacingGeneration != LoomFramePacing.generation { updateRate() }
        framePeriod = min(max(link.targetTimestamp - link.timestamp, 1.0 / 480), 0.1)
        guard paces || LoomFramePacing.probe != nil else {
            deliver(link.targetTimestamp)
            return
        }
        let start = CACurrentMediaTime()
        deliver(link.targetTimestamp)
        paced(timestamp: link.timestamp, target: link.targetTimestamp, start: start)
    }

    private func timerStep() {
        if pacingGeneration != LoomFramePacing.generation { updateRate() }
        let start = CACurrentMediaTime()
        framePeriod = timerRate > 0 ? 1 / timerRate : 0
        deliver(start)
        guard paces || LoomFramePacing.probe != nil, timerRate > 0 else { return }
        paced(timestamp: start, target: start + 1 / timerRate, start: start)
    }

    private func paced(timestamp: CFTimeInterval, target: CFTimeInterval, start: CFTimeInterval) {
        let end = CACurrentMediaTime()
        let native = Double(max(1, nativeRate))
        if let probe = LoomFramePacing.probe {
            probe(LoomFrameSample(timestamp: timestamp, target: target, start: start, end: end, nativeRate: native, divisor: rateDivisor))
        }
        let work = end - start + extraWork
        extraWork = 0
        guard paces, link != nil || timer != nil else { return }
        let period = min(max(target - timestamp, 1.0 / 480), 0.1)
        let from = rateDivisor
        guard pacer.frame(timestamp: timestamp, period: period, end: end, work: work, nativePeriod: 1 / native) else { return }
        updateRate()
        LoomGlideTrace.log("frames divisor=\(from)->\(rateDivisor) reason=\(pacer.reason) work=\(String(format: "%.2f", pacer.level * 1000))ms trend=\(String(format: "%+.3f", pacer.trend * 1000)) peak=\(String(format: "%.2f", pacer.peak * 1000))ms")
        #if DEBUG
        if rateDivisor > from {
            NSLog("loom.frames %.0f -> %.0f Hz (%@): work %.2f ms, trend %+.3f ms/frame, peak %.2f ms", native / Double(from), native / Double(rateDivisor), "\(pacer.reason)", pacer.level * 1000, pacer.trend * 1000, pacer.peak * 1000)
        } else if rateDivisor < from {
            NSLog("loom.frames %.0f -> %.0f Hz after %.0f s of headroom", native / Double(from), native / Double(rateDivisor), pacer.recoveryDelay)
        }
        #endif
    }

    func noteWork(_ seconds: CFTimeInterval) {
        if paces { extraWork += seconds }
    }

    func deliver(_ now: CFTimeInterval) {
        frames += 1
        frameTarget = now
        if batchesFrames { LoomRetiredContents.release() }
        let snapshot = subscribers
        let shared = snapshot.count > 1
        let traced = LoomGlideTrace.enabled
        let began = traced ? CACurrentMediaTime() : 0
        var spent: [String] = []
        if shared { CATransaction.begin() }
        for (id, s) in snapshot {
            if s.last > 0, s.interval > 0, now - s.last < s.interval * 0.9 { continue }
            let dt = s.last > 0 ? now - s.last : 0
            s.last = now
            let start = traced ? CACurrentMediaTime() : 0
            s.tick(dt)
            if traced { spent.append("\(id)\(s.fast ? "f" : ""):\(String(format: "%.2f", (CACurrentMediaTime() - start) * 1000))") }
        }
        if shared { CATransaction.commit() }
        if traced, CACurrentMediaTime() - began > 0.005 {
            LoomGlideTrace.log("frame.work total=\(String(format: "%.2f", (CACurrentMediaTime() - began) * 1000))ms subscribers=\(spent.joined(separator: ","))")
        }
    }
}

extension LoomView: LoomFrameDriver {
    static let untrustedFrameRate: Double = 30

    public func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let clock = frameClock ?? LoomFrameClock(view: self)
        frameClock = clock
        var fps = maxFps.isFinite ? max(0, maxFps) : 0
        if trust == .untrusted { fps = fps > 0 ? min(fps, LoomView.untrustedFrameRate) : LoomView.untrustedFrameRate }
        return clock.add(maxFps: fps, tick)
    }

    public func loomPauseAnimationsWhenHidden(in layer: CALayer?) {
        if frameClock == nil, layer != nil { frameClock = LoomFrameClock(view: self) }
        frameClock?.pauseAnimationsWhenHidden(in: layer)
    }

    func loomScrollFrames(_ tick: @escaping (Double) -> Void) -> () -> Void {
        let clock = frameClock ?? LoomFrameClock(view: self)
        frameClock = clock
        return clock.add(maxFps: 0, fast: true, tick)
    }

    var canDeferToFrames: Bool {
        guard #available(macOS 14.0, *) else { return false }
        return loomIsVisible
    }

    public var frameClockRunning: Bool { frameClock?.isRunning ?? false }

    public var frameClockDivisor: Int { frameClock?.rateDivisor ?? 1 }

    public var frameClockPacingTransitions: Int { frameClock?.pacer.transitions ?? 0 }

    public static var frameRateMode: LoomFrameRateMode {
        get { LoomFramePacing.mode }
        set { LoomFramePacing.mode = newValue }
    }

    public static var frameClockProbe: ((LoomFrameSample) -> Void)? {
        get { LoomFramePacing.probe }
        set { LoomFramePacing.probe = newValue }
    }

    public var loomIsVisible: Bool {
        guard playbackActive else { return false }
        if let clock = frameClock { return clock.isVisible }
        guard let window else { return false }
        return (LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible)) && !window.isMiniaturized && !isHiddenOrHasHiddenAncestor && !bounds.isEmpty
    }

    public static var framesIgnoreOcclusion: Bool {
        get { LoomFrameClock.assumeVisible }
        set { LoomFrameClock.assumeVisible = newValue }
    }

}
