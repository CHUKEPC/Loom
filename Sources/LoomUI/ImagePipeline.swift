import AppKit
import Accelerate

public final class LoomImagePipeline: LoomImageSource {
    public typealias Deliver = (_ image: CGImage?, _ final: Bool) -> Void
    public typealias Loader = (_ name: String, _ size: CGSize, _ scale: CGFloat, _ deliver: @escaping Deliver) -> (() -> Void)?
    public typealias BakingLoader = (_ name: String, _ size: CGSize, _ scale: CGFloat, _ options: LoomImageOptions, _ deliver: @escaping Deliver) -> (() -> Void)?

    private enum Entry {
        case raw(Loader)
        case baked(BakingLoader)
    }

    struct Key: Hashable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
        let options: LoomImageOptions
    }

    static let cache = LoomImageCache<Key>(byteLimit: 64 << 20, countLimit: 4096)
    static let partial = LoomImageCache<Key>(byteLimit: 16 << 20, countLimit: 1024)
    private static let work: OperationQueue = {
        let q = OperationQueue()
        q.name = "loom.images"
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .userInitiated
        return q
    }()

    public static func background(_ block: @escaping () -> Void) {
        work.addOperation(block)
    }

    private final class Subscriber {
        let update: (CGImage?, Bool) -> Void
        var shown: Bool
        var visible = true
        init(update: @escaping (CGImage?, Bool) -> Void, shown: Bool) {
            self.update = update
            self.shown = shown
        }
    }

    private final class Job {
        let key: LoomImagePipeline.Key
        var subscribers: [ObjectIdentifier: Subscriber] = [:]
        var cancelLoad: (() -> Void)?
        private let lock = NSLock()
        private var input: (() -> Void)?
        private var worker: Operation?
        private var stopped = false
        private var receivedFinal = false
        private var visible = true

        init(key: LoomImagePipeline.Key) { self.key = key }

        var isVisible: Bool {
            lock.lock()
            defer { lock.unlock() }
            return visible
        }

        func updatePriority() {
            let visible = subscribers.values.contains { $0.visible }
            lock.lock()
            if self.visible != visible {
                self.visible = visible
                worker?.queuePriority = visible ? .veryHigh : .low
            }
            lock.unlock()
        }

        var cancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }

        func cancel() {
            lock.lock()
            stopped = true
            input = nil
            worker?.cancel()
            worker = nil
            lock.unlock()
            LoomImagePipeline.removeDelivery(for: self)
        }

        func submit(final: Bool, _ transform: @escaping () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !stopped, !receivedFinal else { return }
            receivedFinal = final
            input = transform
            if worker == nil { scheduleWorker() }
        }

        private func scheduleWorker() {
            let operation = BlockOperation { [weak self] in self?.runWorker() }
            operation.queuePriority = visible ? .veryHigh : .low
            worker = operation
            LoomImagePipeline.work.addOperation(operation)
        }

        private func runWorker() {
            lock.lock()
            let transform = input
            input = nil
            lock.unlock()
            transform?()
            lock.lock()
            if input != nil {
                scheduleWorker()
            } else {
                worker = nil
            }
            lock.unlock()
        }
    }

    private var loaders: [(prefix: String, loader: Entry)] = []
    private var jobs: [Key: Job] = [:]
    private var pending: [(Job, () -> (() -> Void)?)] = []

    public private(set) var loads = 0
    public var inlineMediaFactory: ((_ id: String, _ size: CGSize, _ tint: CGColor) -> LoomInlineMedia?)?
    public var activeLoads: Int { jobs.count }

    public init() {
        LoomCaches.watchMemoryPressure()
    }

    deinit {
        for job in jobs.values {
            job.cancel()
            job.cancelLoad?()
        }
    }

    public func register(_ prefix: String, loader: @escaping Loader) {
        loaders.append((prefix, .raw(loader)))
    }

    public func register(_ prefix: String, baking loader: @escaping BakingLoader) {
        loaders.append((prefix, .baked(loader)))
    }

    public func handles(_ name: String) -> Bool {
        loaders.contains { name.hasPrefix($0.prefix) }
    }

    public func appliesTransforms(_ name: String) -> Bool { handles(name) }

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        inlineMediaFactory?(id, size, tint)
    }

    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? { nil }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    public static func key(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> String {
        "\(name)|\(size.width)x\(size.height)@\(scale)|\(options.key)"
    }

    public static var cachedBytes: Int { cache.bytes + partial.bytes }

    public static func purge() {
        cache.removeAll()
        partial.removeAll()
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let key = Key(name: name, width: size.width, height: size.height, scale: scale, options: options)
        if let done = LoomImagePipeline.cache.get(key) {
            update(done, false)
            return nil
        }
        guard let loader = loaders.first(where: { name.hasPrefix($0.prefix) })?.loader else { return nil }
        var shown = false
        if let stage = LoomImagePipeline.partial.get(key), let image = stage {
            update(image, false)
            shown = true
        }
        let job: Job
        if let existing = jobs[key] {
            job = existing
        } else {
            job = Job(key: key)
            jobs[key] = job
            loads += 1
            pending.append((job, { [weak self, weak job] in
                guard let job, !job.cancelled else { return nil }
                let receive: (CGImage?, Bool, Bool) -> Void = { [weak self, weak job] image, final, baked in
                    guard let job, final || image != nil else { return }
                    job.submit(final: final) { [weak self, weak job] in
                        guard let job, !job.cancelled else { return }
                        let ready: CGImage?
                        if baked {
                            ready = image.flatMap(LoomImagePipeline.raster) ?? image
                        } else {
                            ready = image.flatMap { LoomImageTransform.apply($0, size: size, scale: scale, options: options) }
                        }
                        guard final || ready != nil else { return }
                        LoomImagePipeline.enqueueDelivery(for: job) { [weak self, weak job] in
                            guard let job else { return }
                            self?.deliver(job, ready, final: final)
                        }
                    }
                }
                switch loader {
                case let .raw(loader):
                    return loader(name, size, scale) { image, final in receive(image, final, false) }
                case let .baked(loader):
                    return loader(name, size, scale, options) { image, final in receive(image, final, true) }
                }
            }))
            if pending.count == 1 {
                DispatchQueue.main.async { [weak self] in self?.startPending() }
            }
        }
        let subscriber = Subscriber(update: update, shown: shown)
        let id = ObjectIdentifier(subscriber)
        job.subscribers[id] = subscriber
        job.updatePriority()
        return LoomImageRequest(priority: { [weak self, weak job] visible in
            guard let self, let job, self.jobs[job.key] === job, let subscriber = job.subscribers[id] else { return false }
            if subscriber.visible != visible {
                subscriber.visible = visible
                job.updatePriority()
            }
            return true
        }, cancel: { [weak self, weak job] in
            guard let self, let job, self.jobs[job.key] === job else { return }
            job.subscribers[id] = nil
            if job.subscribers.isEmpty {
                self.jobs[job.key] = nil
                job.cancel()
                job.cancelLoad?()
                job.cancelLoad = nil
            } else {
                job.updatePriority()
            }
        })
    }

    static func raster(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace, space.model == .rgb, image.bitsPerComponent == 8, let bitmap = LoomBitmap(width: image.width, height: image.height, space: space) else { return nil }
        bitmap.context.setBlendMode(.copy)
        bitmap.context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bitmap.makeImage()
    }

    private static let deliveryLock = NSLock()
    private static var deliveries: [() -> Void] = []

    public static func onMain(_ action: @escaping () -> Void) {
        deliveryLock.lock()
        deliveries.append(action)
        let first = deliveries.count == 1
        deliveryLock.unlock()
        if first { DispatchQueue.main.async { drainMain() } }
    }

    private static func drainMain() {
        deliveryLock.lock()
        let batch = deliveries
        deliveries.removeAll(keepingCapacity: true)
        deliveryLock.unlock()
        LoomFrameCommit.deliver {
            for action in batch { action() }
        }
    }

    private struct Delivery {
        let job: Job
        let action: () -> Void
    }

    private static var imageDeliveries: [ObjectIdentifier: Delivery] = [:]
    private static var deliveryScheduled = false

    private static func enqueueDelivery(for job: Job, _ action: @escaping () -> Void) {
        deliveryLock.lock()
        defer { deliveryLock.unlock() }
        guard !job.cancelled else { return }
        imageDeliveries[ObjectIdentifier(job)] = Delivery(job: job, action: action)
        if !deliveryScheduled {
            deliveryScheduled = true
            DispatchQueue.main.async { drainImages() }
        }
    }

    private static func removeDelivery(for job: Job) {
        deliveryLock.lock()
        imageDeliveries[ObjectIdentifier(job)] = nil
        deliveryLock.unlock()
    }

    private static func drainImages() {
        deliveryLock.lock()
        var visible: [ObjectIdentifier] = []
        var speculative: [ObjectIdentifier] = []
        let limit = 12
        for (id, delivery) in imageDeliveries {
            if delivery.job.isVisible {
                visible.append(id)
                if visible.count == limit { break }
            } else if speculative.count < limit {
                speculative.append(id)
            }
        }
        visible += speculative.prefix(limit - visible.count)
        let batch = visible.compactMap { imageDeliveries.removeValue(forKey: $0) }
        deliveryScheduled = !imageDeliveries.isEmpty
        if deliveryScheduled { DispatchQueue.main.async { drainImages() } }
        deliveryLock.unlock()

        LoomFrameCommit.deliver {
            for delivery in batch { delivery.action() }
        }
    }

    private func startPending() {
        let batch = pending
        pending.removeAll()
        let (visible, speculative) = (batch.filter { $0.0.isVisible }, batch.filter { !$0.0.isVisible })
        for (job, start) in visible + speculative where !job.cancelled {
            let cancel = start()
            if job.cancelled { cancel?() } else { job.cancelLoad = cancel }
        }
    }

    private func deliver(_ job: Job, _ image: CGImage?, final: Bool) {
        guard jobs[job.key] === job else { return }
        if final {
            LoomImagePipeline.cache.set(job.key, image)
            LoomImagePipeline.partial.set(job.key, nil)
            jobs[job.key] = nil
            job.cancelLoad = nil
        } else if image != nil {
            LoomImagePipeline.partial.set(job.key, image)
        }
        guard image != nil || final else { return }
        for s in job.subscribers.values {
            s.update(image, s.shown)
            if image != nil { s.shown = true }
        }
        if final { job.subscribers.removeAll() }
    }
}

public enum LoomImageTransform {
    public static func apply(_ image: CGImage, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> CGImage? {
        let pw = Int((size.width * scale).rounded()), ph = Int((size.height * scale).rounded())
        guard pw > 0, ph > 0, let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .medium
        let bounds = CGRect(origin: .zero, size: size)
        let rect = drawRect(CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale), in: bounds, mode: options.contentMode)
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: rect)
        if options.blur > 0 { blur(ctx, radius: options.blur * scale) }
        if options.hasCorners { addCorners(ctx, size: size, scale: scale, options: options) }
        return bitmap.makeImage()
    }

    public static func slice(_ mode: String) -> NSEdgeInsets? {
        guard mode.hasPrefix("slice") else { return nil }
        return insets(mode.dropFirst(5))
    }

    public static func nine(_ mode: String) -> NSEdgeInsets? {
        guard mode.hasPrefix("nine") else { return nil }
        return insets(mode.dropFirst(4))
    }

    static func insets(_ args: Substring) -> NSEdgeInsets {
        let v = args.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat(max(0, $0)) }
        switch v.count {
        case 1: return NSEdgeInsets(top: v[0], left: v[0], bottom: v[0], right: v[0])
        case 2: return NSEdgeInsets(top: v[0], left: v[1], bottom: v[0], right: v[1])
        case 4: return NSEdgeInsets(top: v[0], left: v[1], bottom: v[2], right: v[3])
        default: return NSEdgeInsets()
        }
    }

    public static func contentsCenter(_ insets: NSEdgeInsets, imageSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        var r = CGRect(x: 0, y: 0, width: 1, height: 1)
        if insets.left > 0 || insets.right > 0 {
            r.origin.x = (insets.left + 0.49) / imageSize.width
            r.size.width = (imageSize.width - (insets.left + insets.right + 1) + 0.02) / imageSize.width
        }
        if insets.top > 0 || insets.bottom > 0 {
            r.origin.y = (insets.top + 0.49) / imageSize.height
            r.size.height = (imageSize.height - (insets.top + insets.bottom + 1) + 0.02) / imageSize.height
        }
        return r
    }

    public static func drawSlice(_ img: CGImage, in ctx: CGContext, bounds: CGRect, insets: NSEdgeInsets, scale: CGFloat) {
        let iw = CGFloat(img.width) / scale, ih = CGFloat(img.height) / scale
        let l = min(insets.left, iw), r = min(insets.right, iw - l), t = min(insets.top, ih), b = min(insets.bottom, ih - t)
        let sx = [0, l, iw - r, iw], sy = [0, t, ih - b, ih]
        let dx = [bounds.minX, bounds.minX + l, bounds.maxX - r, bounds.maxX], dyTop = [0, t, bounds.height - b, bounds.height]
        for row in 0..<3 {
            for col in 0..<3 {
                let sw = sx[col + 1] - sx[col], sh = sy[row + 1] - sy[row]
                let dw = dx[col + 1] - dx[col], dh = dyTop[row + 1] - dyTop[row]
                guard sw > 0, sh > 0, dw > 0, dh > 0 else { continue }
                let kx = dw / sw, ky = dh / sh
                let dest = CGRect(x: dx[col], y: bounds.maxY - dyTop[row + 1], width: dw, height: dh)
                ctx.saveGState()
                ctx.clip(to: dest)
                ctx.draw(img, in: CGRect(x: dest.minX - sx[col] * kx, y: dest.maxY + sy[row] * ky - ih * ky, width: iw * kx, height: ih * ky))
                ctx.restoreGState()
            }
        }
    }

    public static func drawRect(_ imageSize: CGSize, in bounds: CGRect, mode: String) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        switch mode {
        case "stretch", "resize":
            return bounds
        case "center":
            return CGRect(x: bounds.midX - imageSize.width / 2, y: bounds.midY - imageSize.height / 2, width: imageSize.width, height: imageSize.height)
        case "fit", "aspect":
            let k = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let w = imageSize.width * k, h = imageSize.height * k
            return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
        default:
            let k = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let w = imageSize.width * k, h = imageSize.height * k
            return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
        }
    }

    private static func blur(_ ctx: CGContext, radius: CGFloat) {
        guard let data = ctx.data else { return }
        var src = vImage_Buffer(data: data, height: vImagePixelCount(ctx.height), width: vImagePixelCount(ctx.width), rowBytes: ctx.bytesPerRow)
        guard let tmpData = malloc(ctx.bytesPerRow * ctx.height) else { return }
        defer { free(tmpData) }
        var tmp = vImage_Buffer(data: tmpData, height: src.height, width: src.width, rowBytes: ctx.bytesPerRow)
        var k = UInt32(max(3, Int(radius * 3 * sqrt(2 * .pi) / 4 + 0.5)))
        if k % 2 == 0 { k += 1 }
        vImageBoxConvolve_ARGB8888(&src, &tmp, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        vImageBoxConvolve_ARGB8888(&tmp, &src, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        vImageBoxConvolve_ARGB8888(&src, &tmp, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        memcpy(data, tmpData, ctx.bytesPerRow * ctx.height)
    }

    private struct MaskKey: Hashable { let kind: Int; let radius: Int; let scale: CGFloat }
    private static let maskLock = NSLock()
    private static var masks: [MaskKey: (bytes: [UInt8], side: Int, rowBytes: Int)] = [:]

    private static func mask(kind: Int, radius: Int, scale: CGFloat) -> (bytes: [UInt8], side: Int, rowBytes: Int)? {
        let key = MaskKey(kind: kind, radius: radius, scale: scale)
        maskLock.lock()
        if let m = masks[key] { maskLock.unlock(); return m }
        maskLock.unlock()
        let side = Int(CGFloat(radius) * scale)
        guard side > 0, let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra), let data = ctx.data else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setBlendMode(.copy)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        let r = CGFloat(radius), d = CGFloat(radius << 1)
        let rect: CGRect
        switch kind {
        case 0: rect = CGRect(x: 0, y: -r, width: d, height: d)
        case 1: rect = CGRect(x: -r, y: -r, width: d, height: d)
        case 2: rect = CGRect(x: 0, y: 0, width: d, height: d)
        default: rect = CGRect(x: -r, y: 0, width: d, height: d)
        }
        ctx.fillEllipse(in: rect)
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: ctx.bytesPerRow * side))
        let m = (bytes, side, ctx.bytesPerRow)
        maskLock.lock()
        if masks.count >= 64 { masks.removeAll() }
        masks[key] = m
        maskLock.unlock()
        return m
    }

    private static func addCorners(_ ctx: CGContext, size: CGSize, scale: CGFloat, options: LoomImageOptions) {
        let corners: [(Int, CGFloat, CGPoint)] = [
            (0, options.topLeft, CGPoint(x: 0, y: 0)),
            (1, options.topRight, CGPoint(x: size.width - options.topRight, y: 0)),
            (2, options.bottomLeft, CGPoint(x: 0, y: size.height - options.bottomLeft)),
            (3, options.bottomRight, CGPoint(x: size.width - options.bottomRight, y: size.height - options.bottomRight)),
        ]
        guard let data = ctx.data else { return }
        let width = ctx.width, height = ctx.height, rowBytes = ctx.bytesPerRow
        let dst = data.assumingMemoryBound(to: UInt32.self)
        for (kind, radius, at) in corners where radius > .ulpOfOne {
            guard let m = mask(kind: kind, radius: Int(radius), scale: scale) else { continue }
            let dstX = Int(at.x * scale), dstY0 = Int(at.y * scale)
            let w = min(width - dstX, m.side), h = min(height - dstY0, m.side)
            guard w > 0, h > 0 else { continue }
            m.bytes.withUnsafeBytes { raw in
                let src = raw.baseAddress!
                for row in 0 ..< h {
                    let dy = dstY0 + row
                    guard dy >= 0 else { continue }
                    let srcLine = (src + row * m.rowBytes).assumingMemoryBound(to: UInt32.self)
                    let dstLine = dst + dy * (rowBytes / 4)
                    for col in 0 ..< w where dstX + col >= 0 {
                        let p = dstLine + dstX + col
                        let base = p.pointee
                        let alpha = min((base >> 24) & 0xff, srcLine[col] >> 24)
                        let r = (((base >> 16) & 0xff) * alpha) / 255
                        let g = (((base >> 8) & 0xff) * alpha) / 255
                        let b = ((base & 0xff) * alpha) / 255
                        p.pointee = (alpha << 24) | (r << 16) | (g << 8) | b
                    }
                }
            }
        }
    }
}
