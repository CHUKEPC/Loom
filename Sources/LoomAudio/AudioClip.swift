import AVFoundation
import LoomAudioPayload
import LoomCore

public final class LoomAudioClip {
    public let name: String
    public let channels: Int
    public let frames: Int
    public let sourceRate: Int
    public var duration: Double { Double(frames) / LoomAudioEngine.sampleRate }
    let buffer: AVAudioPCMBuffer
    private var stereoBuffer: AVAudioPCMBuffer?
    private var monoBuffer: AVAudioPCMBuffer?

    public var byteCost: Int {
        frames * 4 * (channels + (stereoBuffer != nil && channels == 1 ? 2 : 0) + (monoBuffer != nil && channels == 2 ? 1 : 0))
    }

    init(name: String, buffer: AVAudioPCMBuffer, sourceRate: Int) {
        self.name = name
        self.buffer = buffer
        self.channels = Int(buffer.format.channelCount)
        self.frames = Int(buffer.frameLength)
        self.sourceRate = sourceRate
    }

    public convenience init(name: String, payload: LoomAudioPayload) throws {
        guard let buffer = LoomAudioClip.engineBuffer(payload) else { throw LoomAudioPayloadError.badFormat }
        self.init(name: name, buffer: buffer, sourceRate: payload.sampleRate)
    }

    public convenience init(name: String, data: Data, limits: LoomAudioLimits) throws {
        try self.init(name: name, payload: LoomAudioPayload.decode(data, limits: limits))
    }

    public static func mono(name: String, samples: [Float]) -> LoomAudioClip {
        let buffer = AVAudioPCMBuffer(pcmFormat: LoomAudioEngine.monoFormat, frameCapacity: AVAudioFrameCount(max(1, samples.count)))!
        buffer.frameLength = AVAudioFrameCount(max(1, samples.count))
        let out = buffer.floatChannelData![0]
        out[0] = 0
        samples.withUnsafeBufferPointer { src in
            for i in 0..<src.count { out[i] = src[i] }
        }
        return LoomAudioClip(name: name, buffer: buffer, sourceRate: Int(LoomAudioEngine.sampleRate))
    }

    public static func stereo(name: String, left: [Float], right: [Float]) -> LoomAudioClip {
        let count = min(left.count, right.count)
        let frames = AVAudioFrameCount(max(1, count))
        let buffer = AVAudioPCMBuffer(pcmFormat: LoomAudioEngine.stereoFormat, frameCapacity: frames)!
        buffer.frameLength = frames
        let l = buffer.floatChannelData![0], r = buffer.floatChannelData![1]
        if count == 0 {
            l[0] = 0
            r[0] = 0
        } else {
            left.withUnsafeBufferPointer { src in
                l.update(from: src.baseAddress!, count: count)
            }
            right.withUnsafeBufferPointer { src in
                r.update(from: src.baseAddress!, count: count)
            }
        }
        return LoomAudioClip(name: name, buffer: buffer, sourceRate: Int(LoomAudioEngine.sampleRate))
    }

    func stereo() -> AVAudioPCMBuffer {
        if channels == 2 { return buffer }
        if let s = stereoBuffer { return s }
        let s = AVAudioPCMBuffer(pcmFormat: LoomAudioEngine.stereoFormat, frameCapacity: buffer.frameLength)!
        s.frameLength = buffer.frameLength
        let src = buffer.floatChannelData![0]
        let l = s.floatChannelData![0], r = s.floatChannelData![1]
        for i in 0..<Int(buffer.frameLength) {
            l[i] = src[i]
            r[i] = src[i]
        }
        stereoBuffer = s
        return s
    }

    func mono() -> AVAudioPCMBuffer {
        if channels == 1 { return buffer }
        if let m = monoBuffer { return m }
        let m = AVAudioPCMBuffer(pcmFormat: LoomAudioEngine.monoFormat, frameCapacity: buffer.frameLength)!
        m.frameLength = buffer.frameLength
        let l = buffer.floatChannelData![0], r = buffer.floatChannelData![1]
        let out = m.floatChannelData![0]
        for i in 0..<Int(buffer.frameLength) { out[i] = (l[i] + r[i]) * 0.5 }
        monoBuffer = m
        return m
    }

    public func prepare() {
        _ = stereo()
        _ = mono()
    }

    public func peak() -> Float {
        var p: Float = 0
        for c in 0..<channels {
            let data = buffer.floatChannelData![c]
            for i in 0..<frames { p = max(p, abs(data[i])) }
        }
        return p
    }

    static func engineBuffer(_ payload: LoomAudioPayload) -> AVAudioPCMBuffer? {
        let (sampleCount, overflow) = payload.frames.multipliedReportingOverflow(by: payload.channels)
        guard (1...2).contains(payload.channels), payload.frames > 0, payload.frames <= Int(AVAudioFrameCount.max), payload.sampleRate > 0,
              !overflow, payload.samples.count == sampleCount,
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(payload.sampleRate), channels: AVAudioChannelCount(payload.channels)),
              let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(payload.frames)) else { return nil }
        source.frameLength = AVAudioFrameCount(payload.frames)
        payload.samples.withUnsafeBufferPointer { samples in
            let channels = source.floatChannelData!
            let base = samples.baseAddress!
            for c in 0..<payload.channels {
                channels[c].update(from: base + c * payload.frames, count: payload.frames)
            }
        }
        if Double(payload.sampleRate) == LoomAudioEngine.sampleRate { return source }
        guard let target = AVAudioFormat(standardFormatWithSampleRate: LoomAudioEngine.sampleRate, channels: AVAudioChannelCount(payload.channels)),
              let converter = AVAudioConverter(from: format, to: target) else { return nil }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        let converted = Double(payload.frames) * LoomAudioEngine.sampleRate / Double(payload.sampleRate)
        guard converted <= Double(AVAudioFrameCount.max - 4096) else { return nil }
        let capacity = AVAudioFrameCount(converted) + 4096
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            if fed {
                state.pointee = .endOfStream
                return nil
            }
            fed = true
            state.pointee = .haveData
            return source
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }
}

public enum LoomAudioLibrary {
    struct Key: Hashable {
        let scope: String
        let name: String
    }

    private static var registered: [String: LoomAudioClip] = [:]
    private static var registeredPayloads: [String: Data] = [:]
    private static var cache: [Key: LoomAudioClip] = [:]
    private static var order: [Key] = []
    private static var cachedBytes = 0
    static let maxCachedBytes = 128 << 20
    static let syncBuildBytes = 384 << 10
    private static var pending: [Key: [(LoomAudioClip?) -> Void]] = [:]
    static let buildQueue = DispatchQueue(label: "loom.audio.build", qos: .userInitiated)

    public static func limits(for trust: LoomTrust) -> LoomAudioLimits {
        switch trust {
        case .untrusted: return .untrusted
        case .user: return .plugin
        case .app: return .standard
        }
    }

    public static func register(name: String, clip: LoomAudioClip) {
        registered[name] = clip
    }

    public static func registerPayload(name: String, data: Data) {
        registeredPayloads[name] = data
        registered[name] = nil
    }

    public static func unregister(name: String) {
        registered[name] = nil
        registeredPayloads[name] = nil
    }

    public static func registeredClip(_ name: String) -> LoomAudioClip? {
        if let c = registered[name] { return c }
        guard let data = registeredPayloads[name], let clip = try? LoomAudioClip(name: name, data: data, limits: .standard) else { return nil }
        registered[name] = clip
        return clip
    }

    public static func hasRegistered(_ name: String) -> Bool {
        registered[name] != nil || registeredPayloads[name] != nil
    }

    public static var cachedByteCount: Int { cachedBytes }

    public static func clearCache() {
        cache.removeAll()
        order.removeAll()
        cachedBytes = 0
    }

    static func cached(scope: String, name: String) -> LoomAudioClip? {
        cache[Key(scope: scope, name: name)]
    }

    static func load(scope: String, name: String, data: Data, limits: LoomAudioLimits, completion: @escaping (LoomAudioClip?) -> Void) {
        let key = Key(scope: scope, name: name)
        if let c = cache[key] {
            completion(c)
            return
        }
        if data.count <= syncBuildBytes {
            let clip = try? LoomAudioClip(name: name, data: data, limits: limits)
            if let clip { store(key, clip) }
            completion(clip)
            return
        }
        if pending[key] != nil {
            pending[key]!.append(completion)
            return
        }
        pending[key] = [completion]
        buildQueue.async {
            let clip = try? LoomAudioClip(name: name, data: data, limits: limits)
            DispatchQueue.main.async {
                if let clip { store(key, clip) }
                let waiting = pending.removeValue(forKey: key) ?? []
                for w in waiting { w(clip) }
            }
        }
    }

    static func build(scope: String, name: String, make: @escaping () -> LoomAudioClip?, async: Bool, completion: @escaping (LoomAudioClip?) -> Void) {
        let key = Key(scope: scope, name: name)
        if let c = cache[key] {
            completion(c)
            return
        }
        if !async {
            let clip = make()
            if let clip { store(key, clip) }
            completion(clip)
            return
        }
        if pending[key] != nil {
            pending[key]!.append(completion)
            return
        }
        pending[key] = [completion]
        buildQueue.async {
            let clip = make()
            DispatchQueue.main.async {
                if let clip { store(key, clip) }
                let waiting = pending.removeValue(forKey: key) ?? []
                for w in waiting { w(clip) }
            }
        }
    }

    private static func store(_ key: Key, _ clip: LoomAudioClip) {
        let cost = clip.byteCost
        guard cost <= maxCachedBytes else { return }
        while cachedBytes + cost > maxCachedBytes, !order.isEmpty {
            let old = order.removeFirst()
            if let removed = cache.removeValue(forKey: old) { cachedBytes = max(0, cachedBytes - removed.byteCost) }
        }
        cache[key] = clip
        order.append(key)
        cachedBytes += cost
    }
}
