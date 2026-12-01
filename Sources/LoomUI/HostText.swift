import AppKit
import CoreText
import LoomAtomic
import LoomCore

public final class LoomHostGlyphInk {
    let bounds: CGRect

    init(_ bounds: CGRect) {
        self.bounds = bounds
    }
}

public struct LoomHostTextLayout {
    public let lines: [CTLine]
    public let origins: [CGPoint]
    public let size: CGSize
    public let lineHeight: CGFloat
    public let string: NSString
    public private(set) var links: [(range: NSRange, target: String)]
    public let backgroundFills: [(rect: CGRect, color: CGColor)]
    public let fills: [(rect: CGRect, color: CGColor)]
    public let lineFills: [[(rect: CGRect, color: CGColor)]]
    public private(set) var paletteIdentity: Int
    private var usesFixedColors = false
    public let supported: Bool
    private(set) var rollSource: NSAttributedString?
    public let spoilers: [(range: NSRange, rect: CGRect)]
    public let spoilerColor: CGColor?
    public let spoilerMaskBounds: CGRect?
    let onSpoilerReveal: (() -> Void)?
    public let emojis: [(range: NSRange, id: String, rect: CGRect)]
    public let inlineMediaTint: CGColor?
    public let decoration: LoomHostTextDecoration?
    private(set) var estimatedCost: Int
    private(set) var glyphInk: LoomHostGlyphInk?

    public init?(
        lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat,
        string: NSAttributedString, paletteIdentity: Int, supported: Bool,
        links: [(range: NSRange, target: String)] = [], fills: [(rect: CGRect, color: CGColor)] = [],
        backgroundFills: [(rect: CGRect, color: CGColor)] = [], vouchedKeys: Set<String> = [],
        spoilers: [(range: NSRange, rect: CGRect)] = [], spoilerColor: CGColor? = nil,
        emojis: [(range: NSRange, id: String, rect: CGRect)] = [], decoration: LoomHostTextDecoration? = nil,
        lineFills: [[(rect: CGRect, color: CGColor)]] = [], spoilerMaskBounds: CGRect? = nil,
        inlineMediaTint: CGColor? = nil, onSpoilerReveal: (() -> Void)? = nil
    ) {
        let lines = supported ? lines : []
        if supported {
            guard lineFills.isEmpty || lineFills.count == lines.count else { return nil }
            var hasUnsupportedAttributes = false
            string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
                if !attributes.allSatisfy({ vouchedKeys.contains($0.key.rawValue) || Self.isSupportedAttribute($0.value) }) {
                    hasUnsupportedAttributes = true
                    stop.pointee = true
                }
            }
            guard !hasUnsupportedAttributes else { return nil }
        }

        var glyphCount = 0
        for line in lines {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                for (key, value) in attributes {
                    if let name = key as? String, vouchedKeys.contains(name) { continue }
                    guard Self.isSupportedAttribute(value) else { return nil }
                }
            }
            glyphCount += CTLineGetGlyphCount(line)
        }

        self.lines = lines
        self.origins = supported ? origins : []
        self.size = CGSize(width: ceil(size.width), height: ceil(size.height))
        self.lineHeight = lineHeight
        self.string = string.string as NSString
        self.links = supported ? links : []
        self.backgroundFills = supported ? backgroundFills : []
        self.fills = supported ? fills : []
        self.lineFills = supported ? lineFills : []
        self.paletteIdentity = paletteIdentity
        self.supported = supported
        self.spoilers = supported ? spoilers : []
        self.spoilerColor = supported ? spoilerColor : nil
        self.spoilerMaskBounds = supported ? spoilerMaskBounds : nil
        self.onSpoilerReveal = supported && !spoilers.isEmpty ? onSpoilerReveal : nil
        self.emojis = supported ? emojis : []
        self.inlineMediaTint = supported && !emojis.isEmpty ? inlineMediaTint : nil
        self.decoration = supported ? decoration : nil
        let fillCount = self.lineFills.reduce(self.backgroundFills.count + self.fills.count) { $0 + $1.count }
        let lineFillCost = self.lineFills.count * MemoryLayout<[(CGRect, CGColor)]>.stride
        let extraCost = lineFillCost + self.spoilers.count * MemoryLayout<(NSRange, CGRect)>.stride + self.emojis.count * (MemoryLayout<(NSRange, String, CGRect)>.stride + 32)
            + (self.decoration?.cost ?? 0)
        self.estimatedCost = string.length * 2 + glyphCount * 24 + 512 + fillCount * MemoryLayout<(CGRect, CGColor)>.stride + extraCost
    }

    private static func isSupportedAttribute(_ value: Any) -> Bool {
        switch value {
        case is NSFont, is NSColor, is NSNumber, is NSString, is NSURL, is NSParagraphStyle:
            return true
        default:
            let type = CFGetTypeID(value as CFTypeRef)
            return type == CTFontGetTypeID() || type == CGColor.typeID
        }
    }

    public func embeddedRect(for range: NSRange) -> CGRect? {
        guard range.location >= 0, range.location < string.length,
              range.length > 0, range.length <= string.length - range.location,
              lines.count == origins.count else { return nil }
        return TextBox.embeddedRects([range], lines: lines, origins: origins)[0]
    }

    public func measuredGlyphInk() -> LoomHostGlyphInk {
        glyphInk ?? LoomHostGlyphInk(TextBox.inkBounds(lines: lines, origins: origins))
    }

    public func withGlyphInk(_ ink: LoomHostGlyphInk) -> Self {
        var result = self
        result.glyphInk = ink
        return result
    }

    public func withLinks(_ links: [(range: NSRange, target: String)], paletteIdentity identity: Int) -> Self {
        var result = self
        result.links = supported ? links : []
        result.paletteIdentity = identity
        result.usesFixedColors = false
        if let source = result.rollSource {
            result.estimatedCost -= source.length * MemoryLayout<UInt16>.stride
            result.rollSource = nil
        }
        return result
    }

    public func withPaletteIdentity(_ identity: Int) -> Self {
        var result = self
        result.paletteIdentity = identity
        result.usesFixedColors = false
        return result
    }

    public func withFixedColors() -> Self {
        var result = self
        result.usesFixedColors = true
        return result
    }

    public func withRollSource(_ source: NSAttributedString) -> Self {
        guard lines.count == 1, source.string.utf16.elementsEqual((string as String).utf16) else { return self }
        let snapshot = NSAttributedString(attributedString: source)
        var hasUnsupportedAttributes = false
        snapshot.enumerateAttributes(in: NSRange(location: 0, length: snapshot.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if !attributes.values.allSatisfy(Self.isSupportedAttribute) {
                hasUnsupportedAttributes = true
                stop.pointee = true
            }
        }
        guard !hasUnsupportedAttributes else { return self }
        var result = self
        if result.rollSource == nil {
            result.estimatedCost += snapshot.length * MemoryLayout<UInt16>.stride
        }
        result.rollSource = snapshot
        return result
    }

    func matchesPalette(_ identity: Int) -> Bool {
        usesFixedColors || paletteIdentity == identity
    }
}

public struct LoomHostTextDecoration {
    public enum Pass {
        case full
        case glyphsOnly
    }

    public struct SelectionGeometry {
        let paintX: (Int, CGPoint) -> CGFloat
        let dragX: (Int) -> CGFloat
        let constrainsLeadingEdge: (Int) -> Bool

        public init(paintX: @escaping (Int, CGPoint) -> CGFloat, dragX: @escaping (Int) -> CGFloat,
                    constrainsLeadingEdge: @escaping (Int) -> Bool) {
            self.paintX = paintX
            self.dragX = dragX
            self.constrainsLeadingEdge = constrainsLeadingEdge
        }
    }

    public let bounds: CGRect
    public let cost: Int
    let selectionGeometry: SelectionGeometry?
    let drawsLiveWithConcealedSpoilers: Bool
    let clipsGlyphsToSelection: Bool
    let draw: (CGContext, Pass, () -> Void) -> Void

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, draw: @escaping (CGContext, Pass, () -> Void) -> Void) {
        self.init(bounds: bounds, cost: cost, selectionGeometry: selectionGeometry, drawsLiveWithConcealedSpoilers: drawsLiveWithConcealedSpoilers,
                  clipsGlyphsToSelection: false, draw: draw)
    }

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, clipsGlyphsToSelection: Bool,
                draw: @escaping (CGContext, Pass, () -> Void) -> Void) {
        self.bounds = bounds
        self.cost = max(0, cost)
        self.selectionGeometry = selectionGeometry
        self.drawsLiveWithConcealedSpoilers = drawsLiveWithConcealedSpoilers
        self.clipsGlyphsToSelection = clipsGlyphsToSelection
        self.draw = draw
    }
}

final class HostTextBoxCache: NSObject {
    private struct WeakBox {
        weak var box: TextBox?
    }

    private static let limit = 256
    private let lock = NSLock()
    private var boxes: [HostTextIdentity: WeakBox] = [:]
    private var registeredBoxes: [String: TextBox] = [:]
    private var recent: [TextBox] = []
    private var insertsSincePrune = 0

    var keyCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return boxes.count + registeredBoxes.count
    }

    func box(for identity: HostTextIdentity, make: () -> TextBox) -> TextBox {
        lock.lock()
        let existing = boxLocked(for: identity)
        lock.unlock()
        if let existing { return existing }
        let made = make()
        var replaced: TextBox?
        var pruned: [HostTextIdentity: WeakBox] = [:]
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime((replaced, pruned)) {}
        }
        if let raced = boxLocked(for: identity) { return raced }
        if identity is RegisteredHostTextIdentity {
            replaced = registeredBoxes.updateValue(made, forKey: identity.id)
            return made
        }
        boxes[identity] = WeakBox(box: made)
        insertsSincePrune += 1
        if insertsSincePrune == Self.limit {
            pruned = boxes
            boxes = boxes.filter { $0.value.box != nil }
            insertsSincePrune = 0
        }
        return made
    }

    private func boxLocked(for identity: HostTextIdentity) -> TextBox? {
        if identity is RegisteredHostTextIdentity {
            guard let box = registeredBoxes[identity.id], box.key.host == identity else { return nil }
            return box
        }
        return boxes[identity]?.box
    }

    fileprivate func retain(_ box: TextBox) {
        var dropped: TextBox?
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime(dropped) {}
        }
        guard recent.last !== box else { return }
        if let index = recent.firstIndex(where: { $0 === box }) {
            recent.remove(at: index)
        } else if recent.count == Self.limit {
            dropped = recent.removeFirst()
        }
        recent.append(box)
    }

    fileprivate func remove(_ id: String, through generation: UInt64) {
        var dropped: [TextBox] = []
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime(dropped) {}
        }
        if let box = registeredBoxes[id], (box.key.host?.generation ?? 0) <= generation {
            registeredBoxes.removeValue(forKey: id)
            dropped.append(box)
        }
        recent.removeAll { box in
            guard let host = box.key.host, host.id == id, host.generation <= generation else { return false }
            dropped.append(box)
            return true
        }
    }
}

public final class LoomHostText {
    public static let shared = LoomHostText()
    private static let generationLock = NSLock()
    private static var generation: UInt64 = 0
    private let lock = NSLock()

    private struct Retired {
        let id: String
        let generation: UInt64
        let layout: LoomHostTextLayout
        let caches: [HostTextBoxCache]
    }

    private static func nextGenerations(_ count: Int) -> UInt64? {
        generationLock.lock()
        defer { generationLock.unlock() }
        guard UInt64(count) <= UInt64.max - generation else { return nil }
        let first = generation + 1
        generation += UInt64(count)
        return first
    }

    private struct Entry {
        let layout: LoomHostTextLayout
        let generation: UInt64
        var previous: String?
        var next: String?
        weak var firstBoxCache: HostTextBoxCache?
        var boxCaches: NSHashTable<HostTextBoxCache>?
    }

    private let limit: Int
    private let costLimit: Int
    let keepsTextForRegistration: Bool
    private var entries: [String: Entry] = [:]
    private var oldest: String?
    private var newest: String?
    private var totalCost = 0
    private let newestRegistration: UnsafeMutablePointer<UInt64>?

    public convenience init(limit: Int = 4000, costLimit: Int = 24 * 1024 * 1024) {
        self.init(limit: limit, costLimit: costLimit, keepsTextForRegistration: false)
    }

    public init(limit: Int = 4000, costLimit: Int = 24 * 1024 * 1024, keepsTextForRegistration: Bool) {
        self.limit = max(0, limit)
        self.costLimit = max(0, costLimit)
        self.keepsTextForRegistration = keepsTextForRegistration
        newestRegistration = keepsTextForRegistration ? .allocate(capacity: 1) : nil
        newestRegistration?.initialize(to: 0)
    }

    deinit {
        newestRegistration?.deinitialize(count: 1)
        newestRegistration?.deallocate()
    }

    func isNewestRegistration(_ generation: UInt64) -> Bool {
        guard let newestRegistration else { return false }
        return loom_atomic_load_relaxed(newestRegistration) == generation
    }

    @discardableResult
    public func register(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        var retired: [Retired] = []
        lock.lock()
        let generation = Self.nextGenerations(1) ?? UInt64.max
        remove(id, into: &retired)
        linkNewest(id, Entry(layout: layout, generation: generation))
        totalCost += layout.estimatedCost
        while let oldest, entries.count > limit || totalCost > costLimit {
            remove(oldest, into: &retired)
        }
        lock.unlock()
        Self.release(retired)
        return generation
    }

    public func admit(_ batch: [(id: String, layout: LoomHostTextLayout)]) -> [UInt64]? {
        var ids: Set<String> = []
        ids.reserveCapacity(batch.count)
        var batchCost = 0
        for (id, layout) in batch {
            guard ids.insert(id).inserted else { return nil }
            batchCost += layout.estimatedCost
        }
        lock.lock()
        defer { lock.unlock() }
        guard batch.count <= limit - entries.count, batchCost <= costLimit - totalCost,
              !batch.contains(where: { entries[$0.id] != nil }),
              let first = Self.nextGenerations(batch.count) else { return nil }

        var generations: [UInt64] = []
        generations.reserveCapacity(batch.count)
        var generation = first
        for (id, layout) in batch {
            linkNewest(id, Entry(layout: layout, generation: generation))
            totalCost += layout.estimatedCost
            generations.append(generation)
            generation &+= 1
        }
        return generations
    }

    public func unregister(_ id: String) {
        var retired: [Retired] = []
        lock.lock()
        _ = Self.nextGenerations(1)
        remove(id, into: &retired)
        lock.unlock()
        Self.release(retired)
    }

    public func removeScope(_ scope: String) {
        var retired: [Retired] = []
        lock.lock()
        _ = Self.nextGenerations(1)
        let ids = entries.keys.filter { id in
            guard let separator = id.unicodeScalars.firstIndex(of: "/") else { return false }
            return id[..<separator] == scope
        }
        for id in ids { remove(id, into: &retired) }
        lock.unlock()
        Self.release(retired)
    }

    public func purge(keepingNewest count: Int) {
        var retired: [Retired] = []
        lock.lock()
        while let oldest, entries.count > max(0, count) {
            remove(oldest, into: &retired)
        }
        lock.unlock()
        Self.release(retired)
    }

    private static func release(_ retired: [Retired]) {
        for entry in retired {
            for cache in entry.caches { cache.remove(entry.id, through: entry.generation) }
        }
    }

    private func linkNewest(_ id: String, _ entry: Entry) {
        var entry = entry
        entry.previous = newest
        entry.next = nil
        entries[id] = entry
        if let newest {
            entries[newest]?.next = id
        } else {
            oldest = id
        }
        newest = id
        if let newestRegistration { loom_atomic_store_relaxed(newestRegistration, entry.generation) }
    }

    private func remove(_ id: String, into retired: inout [Retired]) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        unlink(entry)
        totalCost -= entry.layout.estimatedCost
        var caches = entry.boxCaches?.allObjects ?? []
        if let first = entry.firstBoxCache { caches.append(first) }
        retired.append(Retired(id: id, generation: entry.generation, layout: entry.layout, caches: caches))
    }

    private func unlink(_ entry: Entry) {
        if let previous = entry.previous {
            entries[previous]?.next = entry.next
        } else {
            oldest = entry.next
        }
        if let next = entry.next {
            entries[next]?.previous = entry.previous
        } else {
            newest = entry.previous
            if let newestRegistration {
                let generation = newest.flatMap { entries[$0]?.generation } ?? 0
                loom_atomic_store_relaxed(newestRegistration, generation)
            }
        }
    }

    public func entry(_ id: String) -> (layout: LoomHostTextLayout, generation: UInt64)? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entryLocked(id) else { return nil }
        return (entry.layout, entry.generation)
    }

    private func entryLocked(_ id: String) -> Entry? {
        guard let entry = entries[id] else { return nil }
        if id != newest {
            unlink(entry)
            linkNewest(id, entry)
        }
        return entry
    }

    func cachedBox(_ id: String, cache: HostTextBoxCache, resolve: (LoomHostTextLayout, UInt64) -> TextBox?) -> TextBox? {
        lock.lock()
        guard let entry = entryLocked(id) else {
            lock.unlock()
            return nil
        }
        attach(cache, to: id, entry: entry)
        lock.unlock()
        guard let box = resolve(entry.layout, entry.generation) else { return nil }
        if !keepsTextForRegistration { cache.retain(box) }
        lock.lock()
        let current = entries[id]?.generation == entry.generation
        lock.unlock()
        if !current { cache.remove(id, through: entry.generation) }
        return box
    }

    private func attach(_ cache: HostTextBoxCache, to id: String, entry: Entry) {
        if let caches = entry.boxCaches {
            caches.add(cache)
        } else if let first = entry.firstBoxCache {
            if first !== cache {
                let caches = NSHashTable<HostTextBoxCache>.weakObjects()
                caches.add(first)
                caches.add(cache)
                entries[id]?.firstBoxCache = nil
                entries[id]?.boxCaches = caches
            }
        } else {
            entries[id]?.firstBoxCache = cache
        }
    }

    func boxKeyCount(in cache: HostTextBoxCache) -> Int {
        cache.keyCount
    }

    public func layout(_ id: String) -> LoomHostTextLayout? {
        entry(id)?.layout
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCost
    }

    public func removeAll() {
        purge(keepingNewest: 0)
    }

    public static let spanShape = LoomShape.of(sorted: ["gen", "host", "text"])

    @inline(__always)
    public static func span(id: String, generation: Int, text: String) -> Value {
        .record(LoomRecord(shape: spanShape, values: [.int(generation), .string(id), .string(text)]))
    }

    @inline(__always)
    public static func span(id: String, generation: UInt64, text: String) -> Value {
        span(id: id, generation: Int(generation), text: text)
    }

    @inline(__always)
    public static func spans(id: String, generation: Int, text: String) -> Value {
        .list([span(id: id, generation: generation, text: text)])
    }

    @inline(__always)
    public static func spans(id: String, generation: UInt64, text: String) -> Value {
        .list([span(id: id, generation: Int(generation), text: text)])
    }

    static func id(_ spans: Value) -> String? {
        guard case let .list(items) = spans, items.count == 1, case let .record(record) = items[0],
              let id = record["host"]?.asString, !id.isEmpty else { return nil }
        return id
    }
}

public struct LoomHostTextContentFilter {
    public let id: AnyHashable
    let applyBGRA: (UnsafeMutableRawPointer, Int, Int, Int) -> Void

    public init(id: AnyHashable, applyBGRA: @escaping (UnsafeMutableRawPointer, Int, Int, Int) -> Void) {
        self.id = id
        self.applyBGRA = applyBGRA
    }

    public func draw(_ run: CTRun, in ctx: CGContext, range: CFRange) {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        if let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID(),
           CTFontGetSymbolicTraits(value as! CTFont).contains(.traitColorGlyphs), drawColorGlyphs(run, in: ctx, range: range) {
            return
        }
        CTRunDraw(run, ctx, range)
    }

    private func drawColorGlyphs(_ run: CTRun, in ctx: CGContext, range: CFRange) -> Bool {
        var placement = ctx.textMatrix
        placement.tx = ctx.textPosition.x
        placement.ty = ctx.textPosition.y
        let bounds = CTRunGetImageBounds(run, nil, range).applying(placement).insetBy(dx: -1, dy: -1).integral
        let ctm = ctx.ctm
        let scale = max(1, abs(ctm.a * ctm.d - ctm.b * ctm.c).squareRoot())
        let width = ceil(bounds.width * scale), height = ceil(bounds.height * scale)
        guard !bounds.isNull, width > 0, height > 0, width <= 4096, height <= 4096 else { return false }
        let space = ctx.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? LoomRasterSpace.sRGB
        guard let offscreen = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: LoomBitmap.bgra),
              let pixels = offscreen.data else { return false }
        offscreen.scaleBy(x: scale, y: scale)
        if ctm.d < 0 {
            offscreen.translateBy(x: 0, y: bounds.height)
            offscreen.scaleBy(x: 1, y: -1)
        }
        offscreen.translateBy(x: -bounds.minX, y: -bounds.minY)
        offscreen.textMatrix = ctx.textMatrix
        offscreen.textPosition = ctx.textPosition
        CTRunDraw(run, offscreen, range)
        applyBGRA(pixels, Int(width), Int(height), offscreen.bytesPerRow)
        guard let image = offscreen.makeImage() else { return false }
        ctx.saveGState()
        if ctm.d < 0 {
            ctx.translateBy(x: 0, y: bounds.minY + bounds.maxY)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: bounds)
        ctx.restoreGState()
        return true
    }
}
