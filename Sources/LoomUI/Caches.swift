import AppKit

final class LoomImageCache<Key: Hashable> {
    private struct Entry {
        let image: CGImage?
        let bytes: Int
        let owned: Bool
        weak var owner: AnyObject?
    }
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private var head = 0
    private var ownedSets = 0
    private(set) var bytes = 0
    let byteLimit: Int
    let countLimit: Int

    init(byteLimit: Int, countLimit: Int) {
        self.byteLimit = byteLimit
        self.countLimit = countLimit
    }

    var count: Int { entries.count }
    var keys: [Key] { Array(entries.keys) }

    func get(_ key: Key, owner: AnyObject? = nil) -> CGImage?? {
        guard let entry = entries[key] else { return nil }
        if entry.owned {
            guard let current = entry.owner else { return nil }
            if let owner = owner, current !== owner { return nil }
        } else if owner != nil {
            return nil
        }
        return .some(entry.image)
    }

    func set(_ key: Key, _ image: CGImage?, owner: AnyObject? = nil) {
        let size = image.map { $0.bytesPerRow * $0.height } ?? 0
        if let old = entries.updateValue(Entry(image: image, bytes: size, owned: owner != nil, owner: owner), forKey: key) {
            bytes -= old.bytes
        } else {
            order.append(key)
        }
        bytes += size
        if owner != nil {
            ownedSets += 1
            if ownedSets >= 256 {
                ownedSets = 0
                removeOrphans()
            }
        }
        while (bytes > byteLimit || entries.count > countLimit) && head < order.count {
            let k = order[head]
            head += 1
            if let e = entries.removeValue(forKey: k) { bytes -= e.bytes }
        }
        if head > 256 && head * 2 > order.count {
            order.removeFirst(head)
            head = 0
        }
    }

    func removeOrphans() {
        var removed = false
        for (key, entry) in entries where entry.owned && entry.owner == nil {
            entries[key] = nil
            bytes -= entry.bytes
            removed = true
        }
        guard removed else { return }
        order = order[head...].filter { entries[$0] != nil }
        head = 0
    }

    func remove(where match: (Key) -> Bool) {
        var removed = false
        for key in entries.keys where match(key) {
            if let e = entries.removeValue(forKey: key) {
                bytes -= e.bytes
                removed = true
            }
        }
        guard removed else { return }
        order = order[head...].filter { entries[$0] != nil }
        head = 0
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
        head = 0
        bytes = 0
    }
}

public enum LoomCaches {
    private static var pressure: DispatchSourceMemoryPressure?

    public static var textBytes: Int { TextRasterizer.shared.cacheBytes }
    public static var imageBytes: Int { ImageLayer.cache.bytes + LoomDrawnBox.cache.bytes + FlatImageKey.cache.bytes + LoomImagePipeline.cachedBytes }
    public static var vectorBytes: Int { LoomVectorRender.cache.bytes }

    public static func purge() {
        TextRasterizer.shared.purge()
        LoomSharedTextBoxes.shared.removeAll()
        LoomGlyphInk.shared.purge()
        ImageLayer.cache.removeAll()
        LoomDrawnBox.cache.removeAll()
        FlatImageKey.cache.removeAll()
        LoomImagePipeline.purge()
        LoomVectorRender.cache.removeAll()
        SpinnerLayer.purgeFrames()
        LoomWallpaperGradient.purgeImages()
        FireTimerPainter.masks.removeAll()
    }

    private static var reliefGeneration = 0

    public static func relieveAllocatorSoon(after delay: Double = 2) {
        reliefGeneration += 1
        let generation = reliefGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard generation == reliefGeneration else { return }
            DispatchQueue.global(qos: .utility).async {
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    static func watchMemoryPressure() {
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { purge() }
        source.resume()
        pressure = source
    }
}
