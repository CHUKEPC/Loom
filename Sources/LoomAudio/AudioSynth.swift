import Foundation

public enum LoomAudioSynth {
    public static let prefix = "builtin:"
    public static let names: [String] = ["blip", "coin", "jump", "hit", "laser", "explosion", "powerup", "step", "engine", "hum", "music1", "music2"]
    static let loops: Set<String> = ["engine", "hum", "music1", "music2"]
    static let rate = 48000.0

    public static func isBuiltin(_ name: String) -> Bool {
        name.hasPrefix(prefix) && names.contains(String(name.dropFirst(prefix.count)))
    }

    static func isLarge(_ name: String) -> Bool {
        name == "builtin:music1" || name == "builtin:music2"
    }

    public static func make(_ full: String) -> LoomAudioClip? {
        guard isBuiltin(full) else { return nil }
        let name = String(full.dropFirst(prefix.count))
        switch name {
        case "blip": return .mono(name: full, samples: tone(seconds: 0.07) { t in sine(880, t) * env(t, 0.002, 0.07) * 0.6 })
        case "coin": return .mono(name: full, samples: tone(seconds: 0.32) { t in
            let f: Double = t < 0.07 ? 988 : 1319
            return square(f, t) * env(t, 0.002, 0.32) * 0.28
        })
        case "jump": return .mono(name: full, samples: tone(seconds: 0.22) { t in
            sweepSquare(from: 260, to: 720, t, 0.22) * env(t, 0.004, 0.22) * 0.3
        })
        case "laser": return .mono(name: full, samples: tone(seconds: 0.2) { t in
            sweepSquare(from: 1500, to: 240, t, 0.2) * env(t, 0.002, 0.2) * 0.25
        })
        case "hit": return .mono(name: full, samples: noise(seconds: 0.14, cutoff: 2400, seed: 7) { t in env(t, 0.001, 0.14) * 0.9 })
        case "explosion": return .mono(name: full, samples: noise(seconds: 0.9, cutoff: 700, seed: 11) { t in exp(-t * 5) * 1.2 })
        case "step": return .mono(name: full, samples: tone(seconds: 0.08) { t in
            (sine(90, t) * 0.7 + whiteSample(t) * 0.12) * env(t, 0.001, 0.08)
        })
        case "powerup": return .mono(name: full, samples: tone(seconds: 0.48) { t in
            let notes: [Double] = [523.25, 659.25, 783.99, 1046.5]
            let i = min(notes.count - 1, Int(t / 0.12))
            return square(notes[i], t) * env(t - Double(i) * 0.12, 0.002, 0.12) * 0.25
        })
        case "engine": return .mono(name: full, samples: tone(seconds: 2) { t in
            let (low, high) = octaveSawPair(55, t)
            return (low * 0.5 + high * 0.25 + sine(27.5, t) * 0.3) * 0.45
        })
        case "hum": return .mono(name: full, samples: tone(seconds: 2) { t in
            (sine(110, t) + sine(165, t) * 0.5 + sine(220.5, t) * 0.25) * 0.22 * (0.8 + 0.2 * sine(0.5, t))
        })
        case "music1": return music(full, root: 220, progression: [0, 5, 7, 3], seed: 3)
        case "music2": return music(full, root: 174.61, progression: [0, 3, 8, 7], seed: 5)
        default: return nil
        }
    }

    static func tone(seconds: Double, _ f: (Double) -> Double) -> [Float] {
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = Float(f(Double(i) / rate)) }
        return out
    }

    static func noise(seconds: Double, cutoff: Double, seed: UInt64, _ gain: (Double) -> Double) -> [Float] {
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        let a = 1 - exp(-2 * Double.pi * cutoff / rate)
        var y = 0.0
        for i in 0..<n {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let x = Double(state >> 11) / Double(1 << 53) * 2 - 1
            y += a * (x - y)
            out[i] = Float(y * gain(Double(i) / rate) * 1.6)
        }
        return out
    }

    static func sine(_ f: Double, _ t: Double) -> Double { sin(2 * .pi * f * t) }

    static func square(_ f: Double, _ t: Double) -> Double { (t * f).truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1 }

    private static func octaveSawPair(_ frequency: Double, _ time: Double) -> (Double, Double) {
        let phase = 2 * Double.pi * frequency * time
        var low = 0.0, high = 0.0
        for harmonic in 1...4 {
            let order = Double(harmonic)
            let odd = 2 * order - 1, even = 2 * order
            let shared = sin(phase * even)
            low += sin(phase * odd) / odd
            low += shared / even
            high += shared / order
        }
        let octave = 2 * phase
        for harmonic in 5...8 {
            let order = Double(harmonic)
            high += sin(octave * order) / order
        }
        let gain = -2 / Double.pi
        return (gain * low, gain * high)
    }

    static func triangle(_ f: Double, _ t: Double) -> Double { 1 - 4 * abs((t * f).truncatingRemainder(dividingBy: 1) - 0.5) }

    static func whiteSample(_ t: Double) -> Double {
        var x = UInt64(t * rate) &* 0x2545_F491_4F6C_DD1D
        x ^= x >> 29
        return Double(x & 0xffff) / 32768 - 1
    }

    static func sweepSquare(from a: Double, to b: Double, _ t: Double, _ length: Double) -> Double {
        let k = log(b / a) / length
        let phase = a * (exp(k * t) - 1) / k
        return phase.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1
    }

    static func env(_ t: Double, _ attack: Double, _ length: Double) -> Double {
        guard t >= 0, t < length else { return 0 }
        if t < attack { return t / attack }
        let d = (t - attack) / max(0.0001, length - attack)
        return (1 - d) * (1 - d)
    }

    static func music(_ name: String, root: Double, progression: [Int], seed: UInt64) -> LoomAudioClip {
        let bpm = 120.0
        let beat = 60 / bpm
        let bars = progression.count
        let eighthDuration = beat / 2
        let eighthFrames = Int(eighthDuration * rate)
        let n = bars * 8 * eighthFrames
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        func semitoneRatio(_ semitones: Int) -> Double { pow(2, Double(semitones) / 12) }
        let chords = progression.map { root * semitoneRatio($0) }
        let arpRatios = [0, 4, 7, 12, 7, 4, 0, 7].map(semitoneRatio)
        var state = seed
        func step() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        let leadNotes = [0, 2, 4, 7, 9, 12]
        let leadRatios = (0..<(bars * 8)).map { _ in semitoneRatio(leadNotes[Int(step() % 6)]) }
        for eighth in leadRatios.indices {
            let chord = chords[eighth / 8]
            let quarter = eighth / 2
            let eighthStart = Double(eighth) * eighthDuration
            let quarterStart = Double(quarter) * beat
            let arpF = chord * arpRatios[eighth % arpRatios.count]
            let leadF = chord * 2 * leadRatios[eighth]
            let start = eighth * eighthFrames
            for i in start..<(start + eighthFrames) {
                let t = Double(i) / rate
                let te = t - eighthStart
                let tq = t - quarterStart
                let arpS = square(arpF * 2, t) * env(te, 0.003, eighthDuration) * 0.07
                let bass = triangle(chord / 2, t) * env(tq, 0.005, beat) * 0.28
                let lead = triangle(leadF, t) * env(te, 0.01, eighthDuration) * 0.09
                let kick = quarter % 2 == 0 ? sine(55 * (1 + 2 * exp(-tq * 30)), tq) * exp(-tq * 12) * 0.35 : 0
                let hat = whiteSample(t) * exp(-te * 60) * 0.05
                left[i] = Float(bass + kick + arpS * 1.2 + lead * 0.7 + hat * 0.6)
                right[i] = Float(bass + kick + arpS * 0.7 + lead * 1.2 + hat)
            }
        }
        return .stereo(name: name, left: left, right: right)
    }
}
