import Foundation
import LoomWireBytes

public enum LoomAudioContainer: String, CaseIterable {
    case wav
    case caf
    case m4a
    case aac

    public static let pluginExtensions: Set<String> = ["wav", "caf", "m4a", "aac"]

    public init?(fileExtension: String) {
        self.init(rawValue: fileExtension.lowercased())
    }

    public static func sniff(_ data: Data) -> LoomAudioContainer? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46, b[8] == 0x57, b[9] == 0x41, b[10] == 0x56, b[11] == 0x45 { return .wav }
        if b[0] == 0x63, b[1] == 0x61, b[2] == 0x66, b[3] == 0x66, b[4] == 0x00, b[5] == 0x01 { return .caf }
        if b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            return mp4Brands.contains(brand) ? .m4a : nil
        }
        if b[0] == 0xff, (b[1] & 0xf6) == 0xf0, ((b[2] >> 2) & 0x0f) < 13 { return .aac }
        return nil
    }

    static let mp4Brands: Set<String> = ["M4A ", "M4B ", "mp42", "mp41", "isom", "iso2", "dash", "M4V "]

    public static func matches(_ data: Data, fileExtension: String) -> Bool {
        guard let declared = LoomAudioContainer(fileExtension: fileExtension) else { return false }
        return sniff(data) == declared && !LoomAudioContainer.looksExecutable(data)
    }

    public static func looksExecutable(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let b = [UInt8](data.prefix(4))
        let magic = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        let forbidden: Set<UInt32> = [0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xbebafeca, 0x7f454c46, 0x4c4f4f4d, 0x4d544c42]
        return forbidden.contains(magic) || (b[0] == 0x23 && b[1] == 0x21)
    }
}

public struct LoomAudioLimits: Equatable {
    public var maxFileBytes: Int
    public var maxSeconds: Double
    public var maxPayloadBytes: Int
    public var minSampleRate: Int
    public var maxSampleRate: Int
    public var maxChannels: Int

    public init(maxFileBytes: Int, maxSeconds: Double, maxPayloadBytes: Int, minSampleRate: Int = 8000, maxSampleRate: Int = 48000, maxChannels: Int = 2) {
        self.maxFileBytes = maxFileBytes
        self.maxSeconds = maxSeconds
        self.maxPayloadBytes = maxPayloadBytes
        self.minSampleRate = minSampleRate
        self.maxSampleRate = maxSampleRate
        self.maxChannels = maxChannels
    }

    public static let standard = LoomAudioLimits(maxFileBytes: 32 << 20, maxSeconds: 600, maxPayloadBytes: 240 << 20)
    public static let plugin = LoomAudioLimits(maxFileBytes: 2 << 20, maxSeconds: 60, maxPayloadBytes: 24 << 20)
    public static let untrusted = LoomAudioLimits(maxFileBytes: 512 << 10, maxSeconds: 8, maxPayloadBytes: 4 << 20)

    public func maxFrames(sampleRate: Int) -> Int {
        let limit = maxSeconds * Double(sampleRate)
        guard limit > 0 else { return 0 }
        return Int(exactly: limit.rounded(.towardZero)) ?? Int.max
    }
}

public enum LoomAudioPayloadError: Error, Equatable {
    case truncated
    case badMagic
    case unsupportedVersion
    case badFormat
    case limitExceeded
    case badSamples
    case trailingBytes
}

public struct LoomAudioPayload: Equatable {
    public static let magic: UInt32 = 0x3141_4754
    public static let version: UInt16 = 1
    public static let headerSize = 16
    public static let maxAmplitude: Float = 4

    public let sampleRate: Int
    public let channels: Int
    public let frames: Int
    public let samples: [Float]

    public var duration: Double { Double(frames) / Double(sampleRate) }
    public var byteCount: Int { Self.headerSize + samples.count * 4 }

    public init(sampleRate: Int, channels: Int, frames: Int, samples: [Float]) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.frames = frames
        self.samples = samples
    }

    public func channel(_ index: Int) -> ArraySlice<Float> {
        guard index >= 0, index < channels, frames > 0, index < samples.count / frames else {
            return samples.prefix(0)
        }
        let start = index * frames
        return samples[start..<(start + frames)]
    }

    public func validate(limits: LoomAudioLimits) throws {
        guard Self.validFormat(channels: channels, rate: sampleRate, frames: frames, limits: limits),
              let count = Self.sampleCount(frames: frames, channels: channels),
              samples.count == count else { throw LoomAudioPayloadError.badFormat }
        guard frames <= limits.maxFrames(sampleRate: sampleRate), byteCount <= limits.maxPayloadBytes else {
            throw LoomAudioPayloadError.limitExceeded
        }
        for sample in samples where !Self.validSample(sample) {
            throw LoomAudioPayloadError.badSamples
        }
    }

    public func encoded() -> Data {
        var out = Data(capacity: byteCount)
        LoomWireBytes.append(Self.magic, to: &out)
        LoomWireBytes.append(Self.version, to: &out)
        out.append(UInt8(truncatingIfNeeded: channels))
        out.append(0)
        LoomWireBytes.append(UInt32(truncatingIfNeeded: sampleRate), to: &out)
        LoomWireBytes.append(UInt32(truncatingIfNeeded: frames), to: &out)
        LoomWireBytes.appendWords(samples, to: &out)
        return out
    }

    public static func decode(_ data: Data, limits: LoomAudioLimits) throws -> LoomAudioPayload {
        let header = try readHeader(data, limits: limits)
        let (samples, peakBits) = readSamples(data, in: header.samples)
        guard peakBits <= maxAmplitude.bitPattern else { throw LoomAudioPayloadError.badSamples }
        return LoomAudioPayload(sampleRate: header.rate, channels: header.channels, frames: header.frames, samples: samples)
    }

    private static func readSamples(_ data: Data, in range: Range<Int>) -> ([Float], UInt32) {
        #if compiler(>=6.4)
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 4
            var peakBits: UInt32 = 0
            let samples = [Float](capacity: count) { output in
                for index in 0..<count {
                    let bits = LoomWireBytes.u32(bytes, at: index &* 4)
                    peakBits = max(peakBits, bits & 0x7fff_ffff)
                    output.append(Float(bitPattern: bits))
                }
            }
            return (samples, peakBits)
        }
        #endif
        let samples = LoomWireBytes.floats(data, in: range)
        return (samples, samples.reduce(UInt32(0)) { max($0, $1.bitPattern & 0x7fff_ffff) })
    }

    public static func validateEncoded(_ data: Data, limits: LoomAudioLimits) throws {
        let header = try readHeader(data, limits: limits)
        if #available(macOS 10.14.4, *) {
            let bytes = data.span.extracting(headerSize..<data.count)
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                guard validSample(Float(bitPattern: LoomWireBytes.u32(bytes, at: offset))) else {
                    throw LoomAudioPayloadError.badSamples
                }
            }
        } else {
            for offset in stride(from: header.samples.lowerBound, to: header.samples.upperBound, by: 4) {
                guard validSample(Float(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self))) else {
                    throw LoomAudioPayloadError.badSamples
                }
            }
        }
    }

    private static func readHeader(_ data: Data, limits: LoomAudioLimits) throws -> (rate: Int, channels: Int, frames: Int, samples: Range<Int>) {
        guard data.count >= headerSize else { throw LoomAudioPayloadError.truncated }
        let start = data.startIndex
        guard LoomWireBytes.word(data, at: start, as: UInt32.self) == magic else {
            throw LoomAudioPayloadError.badMagic
        }
        guard LoomWireBytes.word(data, at: start + 4, as: UInt16.self) == version else {
            throw LoomAudioPayloadError.unsupportedVersion
        }
        let channels = Int(data[start + 6])
        guard data[start + 7] == 0 else { throw LoomAudioPayloadError.badFormat }
        let rate = Int(LoomWireBytes.word(data, at: start + 8, as: UInt32.self))
        let frames = Int(LoomWireBytes.word(data, at: start + 12, as: UInt32.self))
        guard validFormat(channels: channels, rate: rate, frames: frames, limits: limits) else {
            throw LoomAudioPayloadError.badFormat
        }
        guard frames <= limits.maxFrames(sampleRate: rate),
              let count = sampleCount(frames: frames, channels: channels),
              count <= (Int.max - headerSize) / 4 else {
            throw LoomAudioPayloadError.limitExceeded
        }
        let bytes = headerSize + count * 4
        guard bytes <= limits.maxPayloadBytes else { throw LoomAudioPayloadError.limitExceeded }
        guard data.count >= bytes else { throw LoomAudioPayloadError.truncated }
        guard data.count == bytes else { throw LoomAudioPayloadError.trailingBytes }
        return (rate, channels, frames, (start + headerSize)..<data.endIndex)
    }

    private static func validFormat(channels: Int, rate: Int, frames: Int, limits: LoomAudioLimits) -> Bool {
        channels > 0 && channels <= limits.maxChannels && rate > 0 &&
            rate >= limits.minSampleRate && rate <= limits.maxSampleRate && frames > 0
    }

    private static func sampleCount(frames: Int, channels: Int) -> Int? {
        let (count, overflow) = frames.multipliedReportingOverflow(by: channels)
        return overflow ? nil : count
    }

    private static func validSample(_ sample: Float) -> Bool {
        abs(sample) <= maxAmplitude
    }
}
