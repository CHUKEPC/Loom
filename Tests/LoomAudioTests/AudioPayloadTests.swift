import AVFoundation
import XCTest
@testable import LoomAudio
import LoomAudioPayload

final class AudioPayloadTests: XCTestCase {
    func sine(_ frames: Int, rate: Int = 48000, channels: Int = 1) -> LoomAudioPayload {
        var samples = [Float](repeating: 0, count: frames * channels)
        for c in 0..<channels {
            for i in 0..<frames { samples[c * frames + i] = Float(sin(Double(i) * 2 * .pi * 440 / Double(rate))) * 0.5 }
        }
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
    }

    func testRoundTrip() throws {
        let p = sine(4800, channels: 2)
        let data = p.encoded()
        XCTAssertEqual(data.count, p.byteCount)
        let back = try LoomAudioPayload.decode(data, limits: .plugin)
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.duration, 0.1, accuracy: 1e-9)
        XCTAssertNoThrow(try back.validate(limits: .plugin))
    }

    func testWireGoldenAndSlicedData() throws {
        let bytes = Data([
            0x54, 0x47, 0x41, 0x31, 1, 0, 2, 0, 0x40, 0x1f, 0, 0, 2, 0, 0, 0,
            0, 0, 0, 0x80, 0, 0, 0x80, 0x40, 0, 0, 0x80, 0xc0, 1, 0, 0, 0
        ])
        let framed = Data([7, 8, 9]) + bytes + Data([10])
        let slice = framed[3..<(3 + bytes.count)]
        let payload = try LoomAudioPayload.decode(slice, limits: .untrusted)
        XCTAssertEqual(payload.sampleRate, 8000)
        XCTAssertEqual(payload.samples.map(\.bitPattern), [0x80000000, 0x40800000, 0xc0800000, 1])
        XCTAssertEqual(payload.encoded(), bytes)
        var limits = LoomAudioLimits.untrusted
        limits.maxPayloadBytes = bytes.count
        XCTAssertEqual(try LoomAudioPayload.decode(slice, limits: limits), payload)
        limits.maxPayloadBytes -= 1
        XCTAssertThrowsError(try LoomAudioPayload.decode(slice, limits: limits)) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, .limitExceeded)
        }
    }

    func testConstructedPayloadRejectsImpossibleCountsAndPolicy() {
        let payload = LoomAudioPayload(sampleRate: 48000, channels: 2, frames: Int.max, samples: [0, 1])
        XCTAssertThrowsError(try payload.validate(limits: .standard)) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, .badFormat)
        }
        XCTAssertTrue(payload.channel(0).isEmpty)
        XCTAssertTrue(payload.channel(-1).isEmpty)

        let valid = sine(8)
        var limits = LoomAudioLimits.standard
        limits.maxChannels = 0
        XCTAssertThrowsError(try LoomAudioPayload.decode(valid.encoded(), limits: limits)) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, .badFormat)
        }
        limits.maxChannels = 2
        limits.maxSeconds = .nan
        XCTAssertThrowsError(try LoomAudioPayload.decode(valid.encoded(), limits: limits)) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, .limitExceeded)
        }
    }

    func testClipRejectsPayloadsWhoseSamplesDoNotMatchTheHeader() throws {
        let cases = [
            LoomAudioPayload(sampleRate: 48000, channels: 2, frames: 4800, samples: [Float](repeating: 0.1, count: 4800)),
            LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 4800, samples: [Float](repeating: 0.1, count: 4799)),
            LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 4, samples: [Float](repeating: 0.1, count: 5)),
            LoomAudioPayload(sampleRate: 48000, channels: 2, frames: Int.max, samples: [0, 1]),
            LoomAudioPayload(sampleRate: 48000, channels: 1, frames: Int(UInt32.max) + 1, samples: [0]),
            LoomAudioPayload(sampleRate: 0, channels: 1, frames: 2, samples: [0, 0]),
            LoomAudioPayload(sampleRate: -8000, channels: 1, frames: 2, samples: [0, 0]),
            LoomAudioPayload(sampleRate: 1, channels: 1, frames: 1_000_000, samples: [Float](repeating: 0, count: 1_000_000)),
            LoomAudioPayload(sampleRate: 48000, channels: 3, frames: 1, samples: [0, 0, 0]),
            LoomAudioPayload(sampleRate: 48000, channels: 0, frames: 1, samples: []),
        ]
        for payload in cases {
            XCTAssertThrowsError(try LoomAudioClip(name: "bad", payload: payload)) {
                XCTAssertEqual($0 as? LoomAudioPayloadError, .badFormat)
            }
        }
        let clip = try LoomAudioClip(name: "ok", payload: sine(480, channels: 2))
        XCTAssertEqual(clip.channels, 2)
        XCTAssertEqual(clip.frames, 480)
    }

    func testEngineLoopMatchesIndependentOctaveSaws() throws {
        func saw(_ frequency: Double, at time: Double) -> Double {
            let phase = 2 * Double.pi * frequency * time
            var value = 0.0
            for harmonic in 1...8 {
                let order = Double(harmonic)
                value += sin(phase * order) / order
            }
            return -2 / Double.pi * value
        }

        let clip = try XCTUnwrap(LoomAudioSynth.make("builtin:engine"))
        XCTAssertEqual(clip.channels, 1)
        XCTAssertEqual(clip.frames, 96_000)
        let samples = try XCTUnwrap(clip.buffer.floatChannelData)[0]
        let mismatch = (0..<clip.frames).first { frame in
            let time = Double(frame) / 48_000
            let low = saw(55, at: time)
            let high = saw(110, at: time)
            let rumble = sin(2 * Double.pi * 27.5 * time)
            let expected = Float((low * 0.5 + high * 0.25 + rumble * 0.3) * 0.45)
            return samples[frame].bitPattern != expected.bitPattern
        }
        XCTAssertNil(mismatch)
    }

    func testBuiltinMusicKeepsItsSamplesAtNoteBoundaries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let frames: [AVAudioFramePosition] = [11_999, 12_000, 12_001, 24_000, 24_001, 96_000, 96_001]
        let tracks: [(String, [Float])] = [
            ("builtin:music1", [0.05341665, 0.05131409, 0.09840129, 0.04079590, 0.01383862, 0.01318817, 0.02085208]),
            ("builtin:music2", [0.03862915, 0.04373150, 0.01191466, 0.04079590, 0.01195571, 0.01318817, 0.02106835]),
        ]
        for (index, track) in tracks.enumerated() {
            let (name, expected) = track
            let clip = try XCTUnwrap(LoomAudioSynth.make(name))
            XCTAssertEqual(clip.channels, 2)
            XCTAssertEqual(clip.frames, 384_000)
            XCTAssertEqual(clip.sourceRate, 48_000)
            let url = directory.appendingPathComponent("music\(index).caf")
            do {
                let writer = try AVAudioFile(forWriting: url, settings: clip.buffer.format.settings,
                                             commonFormat: .pcmFormatFloat32, interleaved: false)
                try writer.write(from: clip.buffer)
            }
            let reader = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 1))
            for (frame, peak) in zip(frames, expected) {
                reader.framePosition = frame
                try reader.read(into: buffer, frameCount: 1)
                XCTAssertEqual(buffer.frameLength, 1)
                let sample = LoomAudioClip(name: name, buffer: buffer, sourceRate: clip.sourceRate)
                XCTAssertEqual(sample.peak(), peak, accuracy: 0.000001, "\(name) frame \(frame)")
            }
        }
    }

    func testRejectsMalformedHeaders() {
        let good = sine(1000).encoded()
        func expect(_ data: Data, _ error: LoomAudioPayloadError, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertThrowsError(try LoomAudioPayload.decode(data, limits: .plugin), file: file, line: line) { e in
                XCTAssertEqual(e as? LoomAudioPayloadError, error, file: file, line: line)
            }
        }
        expect(Data(), .truncated)
        expect(good.prefix(15), .truncated)
        expect(good.prefix(good.count - 4), .truncated)
        expect(good + Data([0]), .trailingBytes)
        var magic = good
        magic[0] ^= 0xff
        expect(magic, .badMagic)
        var version = good
        version[4] = 9
        expect(version, .unsupportedVersion)
        var channels = good
        channels[6] = 3
        expect(channels, .badFormat)
        channels[6] = 0
        expect(channels, .badFormat)
        var reserved = good
        reserved[7] = 1
        expect(reserved, .badFormat)
        var rate = good
        rate.replaceSubrange(8..<12, with: withUnsafeBytes(of: UInt32(96000).littleEndian) { Data($0) })
        expect(rate, .badFormat)
        var frames = good
        frames.replaceSubrange(12..<16, with: withUnsafeBytes(of: UInt32(0).littleEndian) { Data($0) })
        expect(frames, .badFormat)
        frames.replaceSubrange(12..<16, with: withUnsafeBytes(of: UInt32.max.littleEndian) { Data($0) })
        expect(frames, .limitExceeded)
    }

    func testRejectsNonFiniteAndHotSamples() {
        let limit = LoomAudioPayload.maxAmplitude
        let validSamples: [Float] = [limit, 0, -limit]
        for bad: Float in [.nan, .infinity, -.infinity, limit.nextUp, -limit.nextUp, 5, -100] {
            for index in [0, validSamples.count - 1] {
                var samples = validSamples
                samples[index] = bad
                let payload = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: samples.count, samples: samples)
                let data = Data([1]) + payload.encoded() + Data([2])
                let slice = data[1..<(data.count - 1)]
                XCTAssertThrowsError(try LoomAudioPayload.decode(slice, limits: .standard)) {
                    XCTAssertEqual($0 as? LoomAudioPayloadError, .badSamples)
                }
            }
        }
    }

    func testDurationAndByteLimitsPerTrust() throws {
        let nine = sine(48000 * 9).encoded()
        XCTAssertThrowsError(try LoomAudioPayload.decode(nine, limits: .untrusted)) { XCTAssertEqual($0 as? LoomAudioPayloadError, .limitExceeded) }
        XCTAssertNoThrow(try LoomAudioPayload.decode(nine, limits: .plugin))
        var tight = LoomAudioLimits.plugin
        tight.maxPayloadBytes = 1000
        XCTAssertThrowsError(try LoomAudioPayload.decode(sine(1000).encoded(), limits: tight)) { XCTAssertEqual($0 as? LoomAudioPayloadError, .limitExceeded) }
        XCTAssertGreaterThan(LoomAudioLimits.standard.maxSeconds, LoomAudioLimits.plugin.maxSeconds)
        XCTAssertGreaterThan(LoomAudioLimits.plugin.maxSeconds, LoomAudioLimits.untrusted.maxSeconds)
    }

    func testFuzzedPayloadsNeverCrashAndAcceptedOnesValidate() {
        let seeds = [sine(64).encoded(), sine(300, rate: 22050, channels: 2).encoded(), sine(1, rate: 8000).encoded()]
        var state: UInt64 = 0x1234_5678_9abc_def0
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        var accepted = 0
        for i in 0..<30000 {
            var data = seeds[i % seeds.count]
            switch next() % 6 {
            case 0:
                for _ in 0..<(1 + Int(next() % 8)) { data[Int(next() % UInt64(data.count))] ^= UInt8(truncatingIfNeeded: next()) }
            case 1:
                data = data.prefix(Int(next() % UInt64(data.count + 1)))
            case 2:
                data.append(contentsOf: (0..<Int(next() % 9)).map { _ in UInt8(truncatingIfNeeded: next()) })
            case 3:
                let o = Int(next() % 4) * 4
                let v: [UInt32] = [0, 1, 0x7fff_ffff, 0xffff_ffff, 0x7fc0_0000, 0x7f80_0000, 48000, 8000]
                data.replaceSubrange(o..<(o + 4), with: withUnsafeBytes(of: v[Int(next() % UInt64(v.count))].littleEndian) { Data($0) })
            case 4:
                data = Data((0..<Int(next() % 64)).map { _ in UInt8(truncatingIfNeeded: next()) })
            default:
                if data.count > 20 {
                    let o = 16 + Int(next() % UInt64(data.count - 19)) / 4 * 4
                    if o + 4 <= data.count { data.replaceSubrange(o..<(o + 4), with: withUnsafeBytes(of: Float.nan.bitPattern) { Data($0) }) }
                }
            }
            for limits in [LoomAudioLimits.untrusted, .plugin, .standard] {
                let decoded = try? LoomAudioPayload.decode(data, limits: limits)
                XCTAssertEqual((try? LoomAudioPayload.validateEncoded(data, limits: limits)) != nil, decoded != nil)
                if let p = decoded {
                    accepted += 1
                    XCTAssertNoThrow(try p.validate(limits: limits))
                    XCTAssertEqual(p.encoded(), data)
                }
            }
        }
        XCTAssertGreaterThan(accepted, 0)
    }

    func testContainerSniffing() {
        func bytes(_ s: String, pad: Int = 12) -> Data { var d = Data(s.utf8); d.append(Data(count: max(0, pad - d.count))); return d }
        var wav = bytes("RIFF")
        wav.append(contentsOf: [0, 0, 0, 0])
        wav.replaceSubrange(8..<12, with: Data("WAVE".utf8))
        XCTAssertEqual(LoomAudioContainer.sniff(wav), .wav)
        var caf = Data("caff".utf8)
        caf.append(contentsOf: [0, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(LoomAudioContainer.sniff(caf), .caf)
        var m4a = Data([0, 0, 0, 0x20])
        m4a.append(Data("ftypM4A ".utf8))
        XCTAssertEqual(LoomAudioContainer.sniff(m4a), .m4a)
        var qt = Data([0, 0, 0, 0x20])
        qt.append(Data("ftypqt  ".utf8))
        XCTAssertNil(LoomAudioContainer.sniff(qt))
        let adts = Data([0xff, 0xf1, 0x50, 0x80, 0, 0x1f, 0xfc, 0, 0, 0, 0, 0])
        XCTAssertEqual(LoomAudioContainer.sniff(adts), .aac)
        XCTAssertTrue(LoomAudioContainer.matches(wav, fileExtension: "WAV"))
        XCTAssertFalse(LoomAudioContainer.matches(wav, fileExtension: "caf"))
        XCTAssertFalse(LoomAudioContainer.matches(caf, fileExtension: "mp3"))
        XCTAssertNil(LoomAudioContainer.sniff(Data([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0, 0, 0, 0, 0])))
        XCTAssertTrue(LoomAudioContainer.looksExecutable(Data([0xcf, 0xfa, 0xed, 0xfe])))
        XCTAssertTrue(LoomAudioContainer.looksExecutable(Data("#!/b".utf8)))
        XCTAssertNil(LoomAudioContainer.sniff(Data("RIFF".utf8)))
    }
}
