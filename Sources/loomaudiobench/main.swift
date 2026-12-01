import Foundation
import LoomAudio
import LoomAudioPayload
import LoomUI

final class Emitter {
    var p = SIMD3<Float>(0, 0, 0)
}

func micros() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1000
}

func blocks() -> Int {
    var s = malloc_statistics_t()
    malloc_zone_statistics(nil, &s)
    return Int(s.blocks_in_use)
}

func tone(_ seconds: Double, freq: Double, channels: Int = 1, rate: Int = 48000) -> LoomAudioPayload {
    let frames = Int(seconds * Double(rate))
    var samples = [Float](repeating: 0, count: frames * channels)
    for c in 0..<channels {
        for i in 0..<frames { samples[c * frames + i] = Float(sin(Double(i) * 2 * .pi * freq / Double(rate))) * 0.3 }
    }
    return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
}

func percentile(_ v: [Double], _ q: Double) -> Double {
    let s = v.sorted()
    return s[min(s.count - 1, Int(Double(s.count - 1) * q))]
}

let frameSize = 256
let budget = Double(frameSize) / 48000 * 1_000_000

func scenario(_ name: String, voices: Int, is3D: Bool, music: Bool) {
    let engine = LoomAudioEngine(offline: true)
    let session = LoomAudioSession(engine: engine)
    var s = session.settings
    s.maxVoices = 32
    s.range = 800
    s.hrtf = false
    session.update(settings: s)
    var t: Float = 0
    let emitters = (0..<voices).map { _ in Emitter() }
    session.position = { o in
        guard let e = o as? Emitter else { return nil }
        return e.p
    }
    session.is3D = { _ in is3D }
    let clips = (0..<voices).map { i in try! LoomAudioClip(name: "t\(i)", payload: tone(1, freq: 180 + Double(i) * 15)) }
    for (i, e) in emitters.enumerated() {
        session.play(clips[i], key: "k\(i)", volume: 0.5, pitch: 1 + Float(i % 5) * 0.05, loop: true, limit: 32, element: e, spatial3D: is3D, pitched: true)
    }
    if music {
        let m = try! LoomAudioClip(name: "m", payload: tone(2, freq: 110, channels: 2))
        let n = try! LoomAudioClip(name: "n", payload: tone(2, freq: 130, channels: 2))
        session.playMusic(m, fade: 0)
        session.playMusic(n, fade: 1000)
    }
    func move(_ step: Int) {
        t = Float(step % 600) / 600 * 2 * .pi
        for (i, e) in emitters.enumerated() {
            let a = t + Float(i) * 0.4
            e.p = is3D ? SIMD3(cos(a) * 8, 0, sin(a) * 8) : SIMD3(400 + cos(a) * 300, 300 + sin(a) * 200, 0)
        }
        if is3D {
            session.setListener3D(LoomAudioListener(position: SIMD3(0, 1, 0), forward: SIMD3(sin(t), 0, -cos(t)), up: SIMD3(0, 1, 0)))
        } else {
            session.setListener2D(SIMD3(400, 300, 0))
        }
    }
    for i in 0..<4000 {
        autoreleasepool {
            move(i)
            session.update()
            _ = engine.pump(frames: frameSize)
        }
    }
    let n = 4000
    var updates = [Double](repeating: 0, count: n)
    var renders = [Double](repeating: 0, count: n)
    let before = blocks()
    for i in 0..<n {
        autoreleasepool {
            move(i)
            let a = micros()
            session.update()
            let b = micros()
            _ = engine.pump(frames: frameSize)
            let c = micros()
            updates[i] = b - a
            renders[i] = c - b
        }
    }
    let steady = blocks() - before
    let renderMedian = percentile(renders, 0.5)
    print(String(format: "%-26@ voices %2d active %2d  update µs median %6.2f p95 %6.2f max %7.2f   render µs/%d frames median %7.1f p95 %7.1f (%4.1f%% of %.0f µs)  steady blocks %+d",
                 name as NSString, voices, session.activeVoices, percentile(updates, 0.5), percentile(updates, 0.95), updates.max() ?? 0,
                 frameSize, renderMedian, percentile(renders, 0.95), renderMedian / budget * 100, budget, steady))
    session.close()
}

func playCost() {
    let engine = LoomAudioEngine(offline: true)
    let session = LoomAudioSession(engine: engine)
    var s = session.settings
    s.maxVoices = 16
    session.update(settings: s)
    let clip = try! LoomAudioClip(name: "blip", payload: tone(0.1, freq: 880))
    for _ in 0..<200 {
        session.play(clip, volume: 0.5, limit: 16)
        _ = engine.pump(frames: frameSize)
    }
    var costs: [Double] = []
    for i in 0..<2000 {
        let a = micros()
        session.play(clip, volume: 0.5, pan: Float(i % 3) - 1, limit: 16)
        costs.append(micros() - a)
        _ = engine.pump(frames: frameSize)
    }
    print(String(format: "one-shot play() µs median %.2f p95 %.2f (16-voice pool, steals %d)", percentile(costs, 0.5), percentile(costs, 0.95), session.stats.steals))
    session.close()
}

func loadCost() {
    for (label, payload) in [("1 s mono 48k", tone(1, freq: 440)), ("1 s stereo 44.1k", tone(1, freq: 440, channels: 2, rate: 44100)), ("8 s stereo 22.05k", tone(8, freq: 220, channels: 2, rate: 22050))] {
        let data = payload.encoded()
        var decode: [Double] = []
        var build: [Double] = []
        for _ in 0..<20 {
            let a = micros()
            let p = try! LoomAudioPayload.decode(data, limits: .plugin)
            let b = micros()
            _ = try! LoomAudioClip(name: "x", payload: p)
            build.append(micros() - b)
            decode.append(b - a)
        }
        print(String(format: "load %-18@ %7d bytes  validate µs %8.1f  to engine buffer µs %8.1f", label as NSString, data.count, percentile(decode, 0.5), percentile(build, 0.5)))
    }
}

scenario("2D emitters", voices: 4, is3D: false, music: false)
scenario("2D emitters", voices: 16, is3D: false, music: false)
scenario("2D emitters + crossfade", voices: 32, is3D: false, music: true)
scenario("3D emitters", voices: 16, is3D: true, music: false)
scenario("3D emitters + crossfade", voices: 32, is3D: true, music: true)
playCost()
loadCost()
