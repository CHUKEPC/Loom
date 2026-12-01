import AppKit
import LoomCore

final class FireTimerLayer: LoomLayer {
    enum Event: String { case half, timeout }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull(), "frame": NSNull(), "anchorPoint": NSNull(), "emitterPosition": NSNull(), "emitterCells": NSNull(), "birthRate": NSNull(), "contents": NSNull(), "contentsScale": NSNull(), "sublayers": NSNull(), "speed": NSNull(), "timeOffset": NSNull(), "beginTime": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
    static let sparkSide: CGFloat = 16
    static let spark: CGImage? = {
        let side = Int(sparkSide)
        guard let ctx = LoomRasterSpace.context(width: side, height: side, space: LoomRasterSpace.sRGB) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }()

    static let cell: CAEmitterCell = {
        let cell = CAEmitterCell()
        cell.name = "spark"
        cell.contents = FireTimerLayer.spark
        cell.birthRate = 60
        cell.lifetime = 0.895
        cell.lifetimeRange = 0.495
        cell.velocity = 6.6
        cell.velocityRange = 0.6
        cell.emissionRange = 140 * .pi / 180
        cell.alphaSpeed = -1.12
        return cell
    }()

    struct Key: Equatable {
        var deadline: Double
        var timeout: Double
        var colors: [CGColor]
        var lineWidth: CGFloat
        var disc: CGFloat
        var size: CGSize
        var scale: CGFloat
        var sparksWhilePaused = false
    }

    struct Geometry: Equatable {
        var side: CGFloat
        var origin: CGPoint
        var radius: CGFloat

        var center: CGPoint { CGPoint(x: side / 2, y: side / 2) }

        func head(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
    }

    static func geometry(_ size: CGSize, lineWidth lw: CGFloat) -> Geometry {
        let diameter = size.width - 8
        let side = diameter + 7
        return Geometry(side: side, origin: CGPoint(x: size.width - side, y: ((size.height - side) / 2).rounded()), radius: max(0, (diameter - lw / 2) / 2))
    }

    static func share(_ remaining: Double, timeout: Double) -> CGFloat {
        max(0, min(0.99, CGFloat(remaining / timeout)))
    }

    static func angle(_ share: CGFloat) -> CGFloat { -.pi / 2 + 2 * .pi * (1 - share) }

    static func longitude(_ angle: CGFloat) -> CGFloat { angle - .pi / 2 + .pi / 6 }

    struct Palette {
        let colors: [CGColor]
        let components: [(CGFloat, CGFloat, CGFloat, CGFloat)?]

        init(_ colors: [CGColor]) {
            self.colors = colors
            components = colors.map { c in
                guard let n = NSColor(cgColor: c)?.usingType(.componentBased), n.numberOfComponents >= 3 else { return nil }
                return (n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent)
            }
        }

        func blend(_ progress: CGFloat) -> CGColor {
            guard colors.count > 1 else { return colors.first ?? CGColor(gray: 0, alpha: 1) }
            let p = max(0, min(1, progress)) * CGFloat(colors.count - 1)
            let i = min(Int(p), colors.count - 2)
            let t = p - CGFloat(i)
            guard let a = components[i], let b = components[i + 1] else { return colors[i] }
            return CGColor(colorSpace: FireTimerLayer.device, components: [(1 - t) * a.0 + t * b.0, (1 - t) * a.1 + t * b.1, (1 - t) * a.2 + t * b.2, (1 - t) * a.3 + t * b.3]) ?? colors[i]
        }

        var perSecondStep: CGFloat {
            var delta: CGFloat = 0
            for i in 0 ..< max(0, components.count - 1) {
                guard let a = components[i], let b = components[i + 1] else { continue }
                delta = max(delta, abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
            }
            return delta * CGFloat(max(1, colors.count - 1))
        }
    }

    static let device = CGColorSpaceCreateDeviceRGB()

    static func color(_ k: Key, _ palette: Palette, wall: Double) -> CGColor {
        guard k.deadline.isFinite, k.deadline > 0, k.timeout > 0 else { return k.colors[0] }
        return palette.blend(CGFloat(1 - (k.deadline.rounded(.down) - wall.rounded(.down)) / k.timeout))
    }

    var discLayer: CALayer?
    var arcLayer: CALayer?
    let stroke = CALayer()
    var emitter: CAEmitterLayer?
    private(set) var legacySparks: FireTimerSparks?
    private var stopSparkFrames: (() -> Void)?
    let painter = FireTimerPainter()
    var key: Key?
    private(set) var paused = false
    var clock: () -> Double = { Date().timeIntervalSince1970 }
    var mediaClock: () -> CFTimeInterval = CACurrentMediaTime {
        didSet { painter.setClock(mediaClock) }
    }
    var onEvent: ((Event) -> Void)?
    weak var view: LoomView?
    var visible = false {
        didSet { if visible != oldValue { refresh() } }
    }
    private var pauseStart: Double?
    private var pausedTotal: Double = 0
    private var sent: Set<Event> = []
    private var wake: DispatchSourceTimer?
    private(set) var wakeAt: Double?
    private(set) var moving = false
    private var cellWidth: CGFloat?
    private var palette: Palette?
    private var resolved: (steps: Value, tint: ColorRef?, theme: Int, colors: [CGColor])?

    var disc: CALayer { discLayer ?? CALayer() }

    override func commonInit() {
        super.commonInit()
        painter.onMove = { [weak self] in self?.holdEnded() }
    }

    deinit {
        wake?.cancel()
        painter.stop()
        stopSparkFrames?()
    }

    func reset() {
        key = nil
        onEvent = nil
        paused = false
        pauseStart = nil
        pausedTotal = 0
        sent = []
        disarm()
        painter.stop()
        discLayer?.isHidden = true
        arcLayer?.isHidden = true
        stopEmitter()
        stopLegacySparks()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        let tint = s.foreground ?? s.tint
        let colors: [CGColor]
        if let r = resolved, r.theme == theme.identity, r.tint == tint, r.steps == s.steps {
            colors = r.colors
        } else {
            let listed = (s.steps.asList ?? []).compactMap { ColorRef($0).flatMap(theme.colorOrNil) }
            colors = listed.isEmpty ? [theme.color(tint, default: "accent")] : Array(listed.prefix(16))
            resolved = (s.steps, tint, theme.identity, colors)
        }
        let disc = s.inset.isFinite ? max(0, min(s.inset, 4096)) : 0
        let next = Key(deadline: s.value, timeout: s.maxValue, colors: colors, lineWidth: min(s.lineWidth ?? 2, 64), disc: disc, size: bounds.size, scale: max(1, contentsScale), sparksWhilePaused: s.markers.isTruthy)
        let listens = s.onChange != nil
        if listens != (onEvent != nil) {
            onEvent = listens ? { [weak self] event in self?.perform(event) } : nil
            if next == key && s.hold == paused { arm() }
        }
        set(next, paused: s.hold, restart: false)
    }

    override func layoutContent() {
        resize(bounds.size, scale: max(1, contentsScale))
    }

    func resize(_ size: CGSize, scale: CGFloat) {
        guard var k = key, k.size != size || k.scale != scale else { return }
        k.size = size
        k.scale = scale
        key = k
        refresh()
    }

    func set(_ next: Key, paused: Bool, restart: Bool) {
        let retimed = restart || key.map { $0.deadline != next.deadline || $0.timeout != next.timeout } ?? true
        guard retimed || next != key || paused != self.paused else { return }
        let now = clock()
        if retimed {
            pausedTotal = 0
            pauseStart = paused ? now : nil
            sent = []
        } else if paused != self.paused {
            if paused {
                pauseStart = now
            } else if let start = pauseStart {
                pausedTotal += now - start
                pauseStart = nil
            }
        }
        let was = key
        key = next
        self.paused = paused
        if let was, still(was, next) {
            painter.retime(remaining: remaining(at: now), begin: convertTime(mediaClock(), from: nil), wall: now, key: next)
            arm()
        } else {
            refresh()
        }
    }

    private func still(_ was: Key, _ next: Key) -> Bool {
        !moving && arcLayer?.isHidden == false && was.timeout == next.timeout && was.colors == next.colors && was.lineWidth == next.lineWidth && was.disc == next.disc && was.size == next.size && was.scale == next.scale && was.sparksWhilePaused == next.sparksWhilePaused && holding && painter.drawnShare == 0.99
    }

    var timed: Bool {
        guard let k = key else { return false }
        return k.timeout > 0 && k.deadline > 0 && k.timeout.isFinite && !k.deadline.isNaN && k.lineWidth.isFinite && k.lineWidth > 0
    }

    var counting: Bool { timed && key?.deadline.isFinite == true }

    func remaining(at now: Double) -> Double {
        guard timed, let k = key else { return 0 }
        guard k.deadline.isFinite else { return k.timeout }
        let held = pausedTotal + (pauseStart.map { now - $0 } ?? 0)
        return min(k.timeout, max(0, k.deadline - now + held))
    }

    var currentShare: CGFloat {
        guard let k = key, timed else { return 0 }
        return FireTimerLayer.share(remaining(at: clock()), timeout: k.timeout)
    }

    var running: Bool { visible && counting && !paused && remaining(at: clock()) > 0 }

    func refresh() {
        guard let k = key else {
            disarm()
            painter.stop()
            return
        }
        let size = k.size
        let now = clock()
        let palette = self.palette.flatMap { $0.colors == k.colors ? $0 : nil } ?? Palette(k.colors)
        self.palette = palette
        let current = FireTimerLayer.color(k, palette, wall: now)
        let begin = convertTime(mediaClock(), from: nil)

        if k.disc > 0 {
            let disc = discLayer ?? {
                let made = CALayer()
                made.actions = FireTimerLayer.noActions
                insertSublayer(made, at: 0)
                discLayer = made
                return made
            }()
            disc.isHidden = false
            let frame = CGRect(x: ((size.width - k.disc) / 2).rounded(), y: ((size.height - k.disc) / 2).rounded(), width: k.disc, height: k.disc)
            if disc.frame != frame {
                disc.frame = frame
                disc.cornerRadius = k.disc / 2
            }
            disc.backgroundColor = current
        } else {
            discLayer?.isHidden = true
        }

        let g = FireTimerLayer.geometry(size, lineWidth: k.lineWidth)
        guard timed, g.side > k.lineWidth else {
            disarm()
            painter.stop()
            arcLayer?.isHidden = true
            stopEmitter()
            stopLegacySparks()
            return
        }

        let arc = arcLayer ?? {
            let made = CALayer()
            made.actions = FireTimerLayer.noActions
            stroke.actions = FireTimerLayer.noActions
            made.mask = stroke
            addSublayer(made)
            arcLayer = made
            return made
        }()
        arc.isHidden = false
        let box = CGRect(origin: g.origin, size: CGSize(width: g.side, height: g.side))
        if arc.frame != box {
            arc.frame = box
            stroke.frame = CGRect(origin: .zero, size: box.size)
        }
        if stroke.contentsScale != k.scale { stroke.contentsScale = k.scale }

        let left = remaining(at: now)
        moving = running && !holding
        if k.sparksWhilePaused, let view, view.trust == .app {
            stopEmitter()
            updateLegacySparks(in: box, scale: k.scale, view: view, active: counting && visible && left > 0)
        } else {
            stopLegacySparks()
            updateEmitter(k, g, box, color: current, left: left, live: moving)
        }
        painter.attach(stroke: stroke, arc: arc, disc: k.disc > 0 ? discLayer : nil, emitter: emitter?.isHidden == false ? emitter : nil, clock: self)
        painter.run(FireTimerPainter.Plan(geometry: g, lineWidth: k.lineWidth, scale: k.scale, space: rasterSpace, remaining: left, begin: begin, wall: now, key: k, palette: palette), running: running, live: visible)
        arm()
    }

    private func updateEmitter(_ k: Key, _ g: Geometry, _ box: CGRect, color: CGColor, left: Double, live: Bool) {
        guard counting, left > 0, live || emitter != nil else {
            stopEmitter()
            return
        }
        let em = emitter ?? {
            let made = CAEmitterLayer()
            made.actions = FireTimerLayer.noActions
            made.emitterShape = .point
            made.emitterSize = .zero
            made.renderMode = .unordered
            made.birthRate = 0
            addSublayer(made)
            emitter = made
            return made
        }()
        em.isHidden = false
        if em.frame != box { em.frame = box }
        if em.contentsScale != k.scale { em.contentsScale = k.scale }
        if cellWidth != k.lineWidth {
            let cell = FireTimerLayer.cell.copy() as! CAEmitterCell
            cell.color = color
            cell.scale = (k.lineWidth / 2 + 0.15) / FireTimerLayer.sparkSide
            em.emitterCells = [cell]
            cellWidth = k.lineWidth
        }
        if em.animationKeys() != nil { em.removeAllAnimations() }
        let from = FireTimerLayer.angle(FireTimerLayer.share(left, timeout: k.timeout))
        em.emitterPosition = g.head(from)
        if paused {
            if em.speed != 0 {
                em.timeOffset = em.convertTime(CACurrentMediaTime(), from: nil)
                em.speed = 0
            }
            return
        }
        if em.speed == 0 {
            let frozen = em.timeOffset
            em.speed = 1
            em.timeOffset = 0
            em.beginTime = 0
            em.beginTime = em.convertTime(CACurrentMediaTime(), from: nil) - frozen
        }
        guard live else { return }
        let begin = em.convertTime(CACurrentMediaTime(), from: nil)
        let to = FireTimerLayer.angle(0)
        let path = CGMutablePath()
        path.addArc(center: g.center, radius: g.radius, startAngle: from, endAngle: to, clockwise: false)
        let follow = CAKeyframeAnimation(keyPath: "emitterPosition")
        follow.path = path
        follow.calculationMode = .paced
        let turn = CABasicAnimation(keyPath: "emitterCells.spark.emissionLongitude")
        turn.fromValue = FireTimerLayer.longitude(from)
        turn.toValue = FireTimerLayer.longitude(to)
        let births = CABasicAnimation(keyPath: "birthRate")
        births.fromValue = 1
        births.toValue = 1
        for a in [follow, turn, births] as [CAPropertyAnimation] {
            a.beginTime = begin
            a.duration = left
            a.fillMode = a === births ? .removed : .both
            a.isRemovedOnCompletion = a === births
            em.add(a, forKey: a.keyPath)
        }
    }

    private func updateLegacySparks(in frame: CGRect, scale: CGFloat, view: LoomView, active: Bool) {
        guard active else {
            stopLegacySparks()
            return
        }
        let sparks = legacySparks ?? FireTimerSparks()
        if legacySparks == nil {
            legacySparks = sparks
            addSublayer(sparks.layer)
        }
        if sparks.layer.frame.size != frame.size || sparks.layer.contentsScale != scale {
            sparks.layer.contents = nil
        }
        sparks.layer.frame = frame
        sparks.layer.contentsScale = scale
        guard stopSparkFrames == nil else { return }
        stopSparkFrames = view.loomFrames(maxFps: 0) { [weak self] _ in self?.drawLegacySparks() }
    }

    private func drawLegacySparks() {
        guard let key, let legacySparks, let palette else { return }
        let now = clock()
        let left = remaining(at: now)
        guard visible, left > 0 else {
            stopLegacySparks()
            return
        }
        let share = Self.share(left, timeout: key.timeout)
        let angle = Self.angle(share)
        let geometry = Self.geometry(key.size, lineWidth: key.lineWidth)
        legacySparks.draw(time: CACurrentMediaTime(), head: geometry.head(angle), angle: angle, lineWidth: key.lineWidth, color: Self.color(key, palette, wall: now), space: rasterSpace, atStartupClamp: share == 0.99)
    }

    private func stopLegacySparks() {
        stopSparkFrames?()
        stopSparkFrames = nil
        legacySparks?.layer.removeFromSuperlayer()
        legacySparks = nil
    }

    private func stopEmitter() {
        guard let em = emitter else { return }
        em.removeAllAnimations()
        em.birthRate = 0
        em.speed = 1
        em.timeOffset = 0
        em.beginTime = 0
        em.isHidden = true
    }

    var holding: Bool {
        guard running, let k = key else { return false }
        return remaining(at: clock()) - 0.99 * k.timeout > 0.01
    }

    func arm() {
        guard visible, counting, let k = key else {
            disarm()
            return
        }
        let now = clock()
        var due = Double.infinity
        if onEvent != nil, !sent.contains(.half) { due = min(due, k.deadline - k.timeout / 2) }
        if onEvent != nil, !sent.contains(.timeout), !paused { due = min(due, now + remaining(at: now)) }
        guard due.isFinite else {
            disarm()
            return
        }
        let source = wake ?? {
            let made = DispatchSource.makeTimerSource(queue: .main)
            made.setEventHandler { [weak self] in self?.wakeUp() }
            made.resume()
            wake = made
            return made
        }()
        wakeAt = due
        source.schedule(deadline: .now() + max(0, due - now), leeway: .milliseconds(5))
    }

    private func disarm() {
        wakeAt = nil
        wake?.cancel()
        wake = nil
    }

    var scheduled: Bool { wake != nil || painter.scheduled }

    private func wakeUp() {
        wakeAt = nil
        guard visible, counting, let k = key else { return }
        let now = clock()
        if onEvent != nil, !sent.contains(.half), now >= k.deadline - k.timeout / 2 - 0.001 { fire(.half) }
        if onEvent != nil, !sent.contains(.timeout), !paused, remaining(at: now) <= 0.001 { fire(.timeout) }
        arm()
    }

    private func holdEnded() {
        guard running, !moving, !holding else { return }
        refresh()
    }

    private func fire(_ event: Event) {
        guard !sent.contains(event) else { return }
        sent.insert(event)
        onEvent?(event)
    }

    private func perform(_ event: Event) {
        guard let e = owner, let a = e.style.onChange, let view else { return }
        view.runtime.perform(action: a, on: e, arguments: [.string(event.rawValue)])
    }
}

final class FireTimerPainter {
    struct Plan {
        var geometry: FireTimerLayer.Geometry
        var lineWidth: CGFloat
        var scale: CGFloat
        var space: CGColorSpace
        var remaining: Double
        var begin: CFTimeInterval
        var wall: Double
        var key: FireTimerLayer.Key
        var palette: FireTimerLayer.Palette

        var timeout: Double { key.timeout }

        func left(at elapsed: Double) -> Double { max(0, remaining - elapsed) }

        func color(at elapsed: Double) -> CGColor {
            FireTimerLayer.color(key, palette, wall: wall + elapsed)
        }

        func sameShape(_ o: Plan) -> Bool {
            geometry == o.geometry && lineWidth == o.lineWidth && scale == o.scale
        }

        func delay(at elapsed: Double) -> Double? {
            let left = left(at: elapsed)
            guard left > 0 else { return nil }
            let pixelsPerSecond = 2 * Double.pi * Double(geometry.radius * scale) / timeout
            let hold = left - 0.99 * timeout
            var d = hold > 0 ? hold : pixelsPerSecond > 0 ? 0.5 / pixelsPerSecond : left
            let steps = Double(palette.perSecondStep) * 255
            if key.colors.count > 1, steps > 0 {
                let perStep = timeout / steps
                let wall = self.wall + elapsed
                d = min(d, perStep <= 1 ? wall.rounded(.down) + 1.001 - wall : perStep)
            }
            return max(1.0 / 120, min(d, left))
        }
    }

    struct Mask: Hashable {
        var side: CGFloat
        var radius: CGFloat
        var lineWidth: CGFloat
        var scale: CGFloat
        var share: CGFloat
    }

    struct Request {
        weak var painter: FireTimerPainter?
        let plan: Plan
        let elapsed: Double
        let generation: Int
    }

    private static let queue = DispatchQueue(label: "loom.firetimer", qos: .userInteractive)
    private static let pendingLock = NSLock()
    private static var pending: [Request] = []
    private static var flush: DispatchSourceTimer?
    static let masks = LoomImageCache<Mask>(byteLimit: 1 << 20, countLimit: 64)

    private let lock = NSLock()
    private var stroke: CALayer?
    private var arc: CALayer?
    private var disc: CALayer?
    private weak var emitter: CAEmitterLayer?
    private weak var clock: CALayer?
    private var generation = 0
    private var plan: Plan?
    private var source: DispatchSourceTimer?
    private var armed = false
    private var armedAt: CFTimeInterval = .infinity
    private var now: () -> CFTimeInterval = CACurrentMediaTime
    var onMove: (() -> Void)?
    private var drawn: CGFloat?
    private var tinted: CGColor?
    private var drawCount = 0

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return armed
    }

    var scheduled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return armed || source != nil || FireTimerPainter.queued(self)
    }

    static var idle: Bool {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pending.isEmpty && flush == nil
    }

    deinit {
        source?.cancel()
    }

    var drawnShare: CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        return drawn
    }

    var draws: Int {
        lock.lock()
        defer { lock.unlock() }
        return drawCount
    }

    func attach(stroke: CALayer, arc: CALayer, disc: CALayer?, emitter: CAEmitterLayer?, clock: CALayer) {
        lock.lock()
        self.stroke = stroke
        self.arc = arc
        self.disc = disc
        self.emitter = emitter
        self.clock = clock
        lock.unlock()
    }

    func stop() {
        lock.lock()
        generation += 1
        disarm()
        FireTimerPainter.cancel(self)
        plan = nil
        drawn = nil
        tinted = nil
        let stroke = self.stroke
        lock.unlock()
        stroke?.contents = nil
    }

    func run(_ next: Plan, running: Bool, live: Bool) {
        lock.lock()
        generation += 1
        let current = generation
        if let old = plan, !old.sameShape(next) { drawn = nil }
        if plan.map({ $0.space !== next.space }) ?? false { tinted = nil }
        plan = next
        let shown = drawn != nil
        let stale = drawn != FireTimerLayer.share(next.left(at: 0), timeout: next.timeout) || !FireTimerPainter.same(tinted, next.color(at: 0))
        if running, let delay = next.delay(at: 0) {
            arm(after: delay)
        } else {
            disarm()
        }
        if !live { FireTimerPainter.cancel(self) }
        let queued = live && shown && stale
        if queued { FireTimerPainter.enqueue(Request(painter: self, plan: next, elapsed: 0, generation: current)) }
        lock.unlock()
        if !shown {
            paint(next, elapsed: 0, generation: current, shared: !running)
        } else if stale && !queued {
            paint(next, elapsed: 0, generation: current)
        }
    }

    func retime(remaining: Double, begin: CFTimeInterval, wall: Double, key: FireTimerLayer.Key) {
        lock.lock()
        guard var next = plan else {
            lock.unlock()
            return
        }
        generation += 1
        let current = generation
        next.remaining = remaining
        next.begin = begin
        next.wall = wall
        next.key = key
        plan = next
        if let delay = next.delay(at: 0) { arm(after: delay) } else { disarm() }
        if !FireTimerPainter.same(tinted, next.color(at: 0)) { FireTimerPainter.enqueue(Request(painter: self, plan: next, elapsed: 0, generation: current)) }
        lock.unlock()
    }

    func setClock(_ clock: @escaping () -> CFTimeInterval) {
        lock.lock()
        now = clock
        lock.unlock()
    }

    private func arm(after delay: Double) {
        let at = now() + delay
        if armed, armedAt <= at { return }
        armedAt = at
        let timer = source ?? {
            let made = DispatchSource.makeTimerSource(queue: FireTimerPainter.queue)
            made.setEventHandler { [weak self] in self?.tick() }
            made.resume()
            source = made
            return made
        }()
        armed = true
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(2))
    }

    private func disarm() {
        armed = false
        armedAt = .infinity
        source?.cancel()
        source = nil
    }

    func tickNow() {
        FireTimerPainter.queue.sync { self.tick() }
    }

    private func tick() {
        lock.lock()
        guard armed, let plan, let clock else {
            lock.unlock()
            return
        }
        let current = generation
        let clockNow = now
        armed = false
        armedAt = .infinity
        lock.unlock()
        let elapsed = max(0, clock.convertTime(clockNow(), from: nil) - plan.begin)
        let left = plan.left(at: elapsed)
        lock.lock()
        defer { lock.unlock() }
        guard generation == current else { return }
        FireTimerPainter.enqueue(Request(painter: self, plan: plan, elapsed: elapsed, generation: current))
        if let d = plan.delay(at: elapsed) { arm(after: d) }
        if plan.remaining - 0.99 * plan.timeout > 0.01, left - 0.99 * plan.timeout <= 0.01, let onMove {
            DispatchQueue.main.async(execute: onMove)
        }
    }

    static func same(_ a: CGColor?, _ b: CGColor) -> Bool {
        guard let a else { return false }
        guard a !== b else { return true }
        guard a.colorSpace == b.colorSpace, let x = a.components, let y = b.components, x.count == y.count else { return a == b }
        return zip(x, y).allSatisfy { ($0 * 255).rounded() == ($1 * 255).rounded() }
    }

    private static func enqueue(_ request: Request) {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        pending.append(request)
        guard flush == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { FireTimerPainter.drain() }
        timer.schedule(deadline: .now() + .milliseconds(4))
        timer.resume()
        flush = timer
    }

    private static func cancel(_ painter: FireTimerPainter) {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        guard !pending.isEmpty else { return }
        pending.removeAll { $0.painter == nil || $0.painter === painter }
        guard pending.isEmpty else { return }
        flush?.cancel()
        flush = nil
    }

    private static func queued(_ painter: FireTimerPainter) -> Bool {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pending.contains { $0.painter === painter }
    }

    private static func drain() {
        pendingLock.lock()
        let batch = pending
        pending = []
        flush?.cancel()
        flush = nil
        pendingLock.unlock()
        let live = batch.compactMap { r in r.painter.map { (r, $0) } }
        guard !live.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (r, painter) in live { painter.paint(r.plan, elapsed: r.elapsed, generation: r.generation) }
        CATransaction.commit()
    }

    private func paint(_ plan: Plan, elapsed: Double, generation current: Int, shared: Bool = false) {
        let share = FireTimerLayer.share(plan.left(at: elapsed), timeout: plan.timeout)
        let color = plan.color(at: elapsed)
        lock.lock()
        guard generation == current else {
            lock.unlock()
            return
        }
        let reshape = drawn != share
        let recolor = !FireTimerPainter.same(tinted, color)
        lock.unlock()
        guard reshape || recolor else { return }
        let image = reshape && share > 0 ? (shared ? FireTimerPainter.shared(plan, share: share) : FireTimerPainter.mask(plan, fraction: 1 - share)) : nil
        let fill = recolor ? color.converted(to: plan.space, intent: .defaultIntent, options: nil) ?? color : nil
        lock.lock()
        defer { lock.unlock() }
        guard generation == current, let stroke else { return }
        if reshape {
            drawn = share
            drawCount += 1
            stroke.contents = image
        }
        if let fill {
            tinted = color
            arc?.backgroundColor = fill
            disc?.backgroundColor = color
            emitter?.setValue(color, forKeyPath: "emitterCells.spark.color")
        }
    }

    static func shared(_ plan: Plan, share: CGFloat) -> CGImage? {
        let g = plan.geometry
        let key = Mask(side: g.side, radius: g.radius, lineWidth: plan.lineWidth, scale: plan.scale, share: share)
        if let hit = masks.get(key) { return hit }
        let image = FireTimerPainter.mask(plan, fraction: 1 - share)
        masks.set(key, image)
        return image
    }

    static func mask(_ plan: Plan, fraction: CGFloat) -> CGImage? {
        let g = plan.geometry
        let size = CGSize(width: g.side, height: g.side)
        guard let (w, h) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: plan.scale), let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        context.scaleBy(x: plan.scale, y: plan.scale)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(plan.lineWidth)
        context.setLineCap(.round)
        let path = CGMutablePath()
        path.addArc(center: g.center, radius: g.radius, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * fraction, clockwise: true)
        context.addPath(path)
        context.strokePath()
        return context.makeImage()
    }
}
