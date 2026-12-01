import AVFoundation
import LoomUI
import QuartzCore
import simd

public final class LoomAudioEngine {
    public static let sampleRate = 48000.0
    static let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    static let monoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!

    public static var shared = LoomAudioEngine(offline: false)

    public let engine = AVAudioEngine()
    public let offline: Bool
    public private(set) var renderedFrames: Int = 0
    public private(set) var starts = 0
    public var idleStopSeconds = 4.0
    var sessions = 0
    private var idleTimer: DispatchSourceTimer?
    private var observer: NSObjectProtocol?
    private var renderBuffer: AVAudioPCMBuffer?
    var configurationChanged: [() -> Void] = []
    var failed = false
    private var freeBuses: [AVAudioNodeBus] = []
    private var nextBus: AVAudioNodeBus = 0

    func takeBus() -> AVAudioNodeBus {
        if let b = freeBuses.popLast() { return b }
        nextBus += 1
        return nextBus - 1
    }

    func returnBus(_ bus: AVAudioNodeBus) {
        freeBuses.append(bus)
    }

    public init(offline: Bool) {
        self.offline = offline
        if offline {
            do {
                try engine.enableManualRenderingMode(.offline, format: Self.stereoFormat, maximumFrameCount: 4096)
            } catch {
                failed = true
            }
        }
        nextBus = engine.mainMixerNode.nextAvailableInputBus
        if !offline {
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.reconfigure()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        idleTimer?.cancel()
        engine.stop()
    }

    public var now: Double {
        offline ? Double(renderedFrames) / Self.sampleRate : CACurrentMediaTime()
    }

    public var isRunning: Bool { engine.isRunning }

    @discardableResult
    func ensureRunning() -> Bool {
        idleTimer?.cancel()
        idleTimer = nil
        if engine.isRunning { return true }
        guard !failed else { return false }
        engine.prepare()
        do {
            try engine.start()
            starts += 1
            return true
        } catch {
            return false
        }
    }

    func noteIdle() {
        guard !offline, engine.isRunning, idleTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + idleStopSeconds)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.idleTimer = nil
            self.engine.pause()
        }
        idleTimer = timer
        timer.resume()
    }

    func noteBusy() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func reconfigure() {
        guard sessions > 0 else { return }
        if !engine.isRunning, ensureRunning() {
            for f in configurationChanged { f() }
        }
    }

    @discardableResult
    public func pump(frames: Int) -> Bool {
        guard offline, !failed else { return false }
        if !engine.isRunning {
            engine.prepare()
            guard (try? engine.start()) != nil else { return false }
        }
        let chunk = renderBuffer ?? AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)!
        renderBuffer = chunk
        var done = 0
        while done < frames {
            let n = min(Int(engine.manualRenderingMaximumFrameCount), frames - done)
            guard (try? engine.renderOffline(AVAudioFrameCount(n), to: chunk)) == .success, chunk.frameLength > 0 else { return false }
            done += Int(chunk.frameLength)
            renderedFrames += Int(chunk.frameLength)
        }
        return true
    }

    public func render(frames: Int) -> AVAudioPCMBuffer? {
        guard offline, !failed else { return nil }
        if !engine.isRunning {
            engine.prepare()
            guard (try? engine.start()) != nil else { return nil }
        }
        let capacity = engine.manualRenderingMaximumFrameCount
        let out = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(frames))!
        let chunk = renderBuffer ?? AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: capacity)!
        renderBuffer = chunk
        var done = 0
        while done < frames {
            let n = min(Int(capacity), frames - done)
            guard (try? engine.renderOffline(AVAudioFrameCount(n), to: chunk)) == .success else { return nil }
            let got = Int(chunk.frameLength)
            for c in 0..<Int(out.format.channelCount) {
                let src = chunk.floatChannelData![c], dst = out.floatChannelData![c]
                for i in 0..<got { dst[done + i] = src[i] }
            }
            done += got
            renderedFrames += got
            if got == 0 { break }
        }
        out.frameLength = AVAudioFrameCount(done)
        return out
    }
}

public struct LoomAudioStats {
    public var plays = 0
    public var steals = 0
    public var drops = 0
    public var voicesCreated = 0
    public var activeVoices = 0
    public var updates = 0
    public var lastUpdateMicros = 0.0
    public var maxUpdateMicros = 0.0
    public init() {}
}

final class LoomAudioVoice {
    let player = AVAudioPlayerNode()
    let spatial: Bool
    var is3D = false
    var active = false
    var loop = false
    var clip: LoomAudioClip?
    var key = ""
    weak var element: AnyObject?
    var position: SIMD3<Float>?
    var positional = false
    var volume: Float = 1
    var pan: Float = 0
    var pitch: Float = 1
    var gain: Float = 1
    var ends = 0.0
    var remaining = 0.0
    var serial = 0
    var fadeStart = 0.0
    var fadeLength = 0.0
    var fadeFrom: Float = 1
    var fading = false
    var range: Float = 0
    var appliedVolume: Float = -1
    var appliedPan: Float = -2
    var appliedPoint = SIMD3<Float>(.nan, .nan, .nan)

    init(spatial: Bool) {
        self.spatial = spatial
    }
}

public final class LoomAudioSession {
    public struct Settings: Equatable {
        public var master: Float = 1
        public var music: Float = 1
        public var effects: Float = 1
        public var maxVoices = 32
        public var maxVolume: Float = 1
        public var range: Float = 0
        public var rolloff: Float = 1
        public var hrtf = false
        public var allowsMusic = true
        public init() {}
    }

    public let engine: LoomAudioEngine
    public internal(set) var settings = Settings()
    public private(set) var stats = LoomAudioStats()
    public private(set) var paused = false
    private(set) var userPaused = false
    private(set) var gamePaused = false
    private(set) var hidden = false
    let mixer = AVAudioMixerNode()
    let effects = AVAudioMixerNode()
    let musicMixer = AVAudioMixerNode()
    var environment: AVAudioEnvironmentNode?
    var voices: [LoomAudioVoice] = []
    var decks: [LoomAudioVoice] = []
    var deck = 0
    var musicName = ""
    var musicTarget: Float = 1
    var musicLoop = true
    var musicFade: (start: Double, length: Double, from: [Float], to: [Float])?
    var listener2D = SIMD3<Float>(0, 0, 0)
    var listener3D = LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0))
    var serial = 0
    var attached = false
    var closed = false
    var mainBus: AVAudioNodeBus = 0
    var mixerLinked = false
    var effectsLinked = false
    var musicLinked = false
    var effectsBuses: AVAudioNodeBus = 0
    var musicBuses: AVAudioNodeBus = 0
    var environmentBuses: AVAudioNodeBus = 0
    var pausedAt = 0.0
    public var position: ((AnyObject) -> SIMD3<Float>?)?
    public var is3D: ((AnyObject) -> Bool)?

    public init(engine: LoomAudioEngine = .shared) {
        self.engine = engine
        engine.sessions += 1
        engine.configurationChanged.append { [weak self] in self?.restartAfterReset() }
    }

    deinit {
        if !closed { teardown() }
    }

    public func close() {
        guard !closed else { return }
        teardown()
    }

    private func teardown() {
        closed = true
        engine.sessions -= 1
        guard attached else { return }
        let e = engine.engine
        for v in voices + decks {
            v.player.stop()
            e.detach(v.player)
        }
        if let environment { e.detach(environment) }
        e.detach(effects)
        e.detach(musicMixer)
        e.detach(mixer)
        if mixerLinked { engine.returnBus(mainBus) }
        voices.removeAll()
        decks.removeAll()
        attached = false
        if engine.sessions == 0 { engine.noteIdle() }
    }

    func attach() -> Bool {
        guard !closed else { return false }
        if !attached {
            let e = engine.engine
            e.attach(mixer)
            e.attach(effects)
            e.attach(musicMixer)
            attached = true
            applyVolumes()
        }
        return engine.ensureRunning()
    }

    private func linkEffects() {
        guard !effectsLinked else { return }
        effectsLinked = true
        engine.engine.connect(effects, to: mixer, fromBus: 0, toBus: 0, format: LoomAudioEngine.stereoFormat)
        linkMixer()
    }

    private func linkMusic() {
        guard !musicLinked else { return }
        musicLinked = true
        engine.engine.connect(musicMixer, to: mixer, fromBus: 0, toBus: 1, format: LoomAudioEngine.stereoFormat)
        linkMixer()
    }

    private func linkMixer() {
        guard !mixerLinked else { return }
        mixerLinked = true
        mainBus = engine.takeBus()
        engine.engine.connect(mixer, to: engine.engine.mainMixerNode, fromBus: 0, toBus: mainBus, format: LoomAudioEngine.stereoFormat)
    }

    func applyVolumes() {
        mixer.outputVolume = paused ? 0 : min(settings.master, settings.maxVolume)
        effects.outputVolume = settings.effects
        musicMixer.outputVolume = settings.music
    }

    public func update(settings new: Settings) {
        let old = settings
        settings = new
        if attached { applyVolumes() }
        if let environment, old.range != new.range || old.rolloff != new.rolloff { configure(environment) }
        if old.hrtf != new.hrtf {
            for v in voices where v.spatial && v.is3D { v.player.renderingAlgorithm = new.hrtf ? .HRTFHQ : .equalPowerPanning }
        }
    }

    private func configure(_ env: AVAudioEnvironmentNode) {
        let p = env.distanceAttenuationParameters
        p.distanceAttenuationModel = .inverse
        p.referenceDistance = 1
        p.maximumDistance = settings.range > 0 ? settings.range : 60
        p.rolloffFactor = max(0, settings.rolloff)
        env.reverbParameters.enable = false
    }

    private func connectSpatial(_ player: AVAudioPlayerNode) {
        let e = engine.engine
        if let environment {
            environmentBuses += 1
            e.connect(player, to: environment, fromBus: 0, toBus: environmentBuses - 1, format: LoomAudioEngine.monoFormat)
            return
        }
        let env = AVAudioEnvironmentNode()
        e.attach(env)
        e.connect(player, to: env, fromBus: 0, toBus: 0, format: LoomAudioEngine.monoFormat)
        environmentBuses = 1
        effectsBuses += 1
        e.connect(env, to: effects, fromBus: 0, toBus: effectsBuses - 1, format: LoomAudioEngine.stereoFormat)
        linkEffects()
        configure(env)
        environment = env
        applyListener()
    }

    private func makeVoice(spatial: Bool) -> LoomAudioVoice {
        let v = LoomAudioVoice(spatial: spatial)
        let e = engine.engine
        e.attach(v.player)
        if spatial {
            connectSpatial(v.player)
            v.player.renderingAlgorithm = .equalPowerPanning
        } else {
            effectsBuses += 1
            e.connect(v.player, to: effects, fromBus: 0, toBus: effectsBuses - 1, format: LoomAudioEngine.stereoFormat)
            linkEffects()
        }
        voices.append(v)
        stats.voicesCreated += 1
        return v
    }

    private func reap(_ now: Double) {
        for v in voices where v.active && !v.loop && !paused && v.ends <= now {
            v.active = false
            v.element = nil
            v.clip = nil
        }
    }

    private func acquire(spatial: Bool, clip: LoomAudioClip, limit: Int, now: Double) -> LoomAudioVoice? {
        reap(now)
        var same = 0
        var oldestSame: LoomAudioVoice?
        var free: LoomAudioVoice?
        var oldestOneShot: LoomAudioVoice?
        var active = 0
        for v in voices {
            if v.active {
                active += 1
                if v.clip === clip, !v.loop {
                    same += 1
                    if oldestSame == nil || v.serial < oldestSame!.serial { oldestSame = v }
                }
                if !v.loop, v.spatial == spatial, oldestOneShot == nil || v.serial < oldestOneShot!.serial { oldestOneShot = v }
            } else if v.spatial == spatial, free == nil {
                free = v
            }
        }
        if same >= max(1, limit), let victim = oldestSame {
            stats.steals += 1
            if victim.spatial == spatial { return victim }
            victim.player.stop()
            victim.active = false
        }
        if let free { return free }
        if voices.count < settings.maxVoices { return makeVoice(spatial: spatial) }
        if active >= settings.maxVoices || free == nil {
            if let victim = oldestOneShot {
                stats.steals += 1
                return victim
            }
        }
        stats.drops += 1
        return nil
    }

    @discardableResult
    public func play(_ clip: LoomAudioClip, key: String = "", volume: Float = 1, pan: Float = 0, pitch: Float = 1, loop: Bool = false,
                     limit: Int = 4, element: AnyObject? = nil, at point: SIMD3<Float>? = nil, spatial3D: Bool = false, range: Float = 0, pitched: Bool? = nil) -> Bool {
        guard attach() || engine.offline else { return false }
        let now = engine.now
        let mono = spatial3D || (pitched ?? (abs(pitch - 1) > 0.001))
        guard let v = acquire(spatial: mono, clip: clip, limit: limit, now: now) else { return false }
        engine.noteBusy()
        v.player.stop()
        serial += 1
        v.serial = serial
        v.active = true
        v.loop = loop
        v.clip = clip
        v.key = key
        v.element = element
        v.position = point
        v.positional = element != nil || point != nil
        v.volume = clamp(volume, 0, 1)
        v.pan = clamp(pan, -1, 1)
        v.pitch = clamp(pitch, 0.25, 4)
        v.range = range
        v.fading = false
        v.gain = 1
        v.appliedVolume = -1
        v.appliedPan = -2
        v.appliedPoint = SIMD3(.nan, .nan, .nan)
        let rate = Double(v.pitch)
        v.ends = loop ? .infinity : now + clip.duration / rate + 0.05
        v.remaining = v.ends - now
        let options: AVAudioPlayerNodeBufferOptions = loop ? [.loops] : []
        if v.spatial {
            let algorithm: AVAudio3DMixingRenderingAlgorithm = spatial3D && settings.hrtf ? .HRTFHQ : .equalPowerPanning
            if v.is3D != spatial3D || v.player.renderingAlgorithm != algorithm { v.player.renderingAlgorithm = algorithm }
            v.is3D = spatial3D
            v.player.rate = v.pitch
            v.player.scheduleBuffer(clip.mono(), at: nil, options: options, completionHandler: nil)
        } else {
            v.is3D = false
            v.player.scheduleBuffer(clip.stereo(), at: nil, options: options, completionHandler: nil)
        }
        place(v)
        if !paused { v.player.play() }
        stats.plays += 1
        return true
    }

    public func stop(key: String, fade: Double = 0.05) {
        let now = engine.now
        for v in voices where v.active && (v.key == key || (v.clip?.name == key)) {
            stopVoice(v, fade: fade, now: now)
        }
    }

    public func stopAll(fade: Double = 0.05) {
        let now = engine.now
        for v in voices where v.active { stopVoice(v, fade: fade, now: now) }
    }

    func stopVoice(_ v: LoomAudioVoice, fade: Double, now: Double) {
        if fade <= 0 || paused {
            v.player.stop()
            v.active = false
            v.element = nil
            v.clip = nil
            v.fading = false
            return
        }
        v.fading = true
        v.fadeStart = now
        v.fadeLength = fade
        v.fadeFrom = v.gain
        v.loop = false
        v.ends = now + fade
    }

    public func set(key: String, volume: Float?, pitch: Float?) {
        for v in voices where v.active && v.key == key {
            if let volume { v.volume = clamp(volume, 0, 1) }
            if let pitch {
                v.pitch = clamp(pitch, 0.25, 4)
                if v.spatial { v.player.rate = v.pitch }
            }
            place(v)
        }
    }

    public func isPlaying(_ key: String) -> Bool {
        let now = engine.now
        for v in voices where v.active && (v.key == key || v.clip?.name == key) {
            if v.loop || paused || v.ends > now { return true }
        }
        if !musicName.isEmpty, musicName == key { return true }
        return false
    }

    public var activeVoices: Int {
        let now = engine.now
        var n = 0
        for v in voices where v.active && (v.loop || paused || v.ends > now) { n += 1 }
        return n
    }

    public var needsUpdates: Bool {
        if musicFade != nil { return true }
        for v in voices where v.active && (v.positional || v.fading) { return true }
        return false
    }

    public var hasActivity: Bool {
        if !musicName.isEmpty { return true }
        let now = engine.now
        for v in voices where v.active && (v.loop || v.ends > now) { return true }
        return false
    }

    public func setListener2D(_ p: SIMD3<Float>) {
        listener2D = p
    }

    public func setListener3D(_ l: LoomAudioListener) {
        guard l != listener3D else { return }
        listener3D = l
        applyListener()
    }

    private func applyListener() {
        guard let environment else { return }
        let l = listener3D
        environment.listenerPosition = AVAudio3DPoint(x: l.position.x, y: l.position.y, z: l.position.z)
        environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
            forward: AVAudio3DVector(x: l.forward.x, y: l.forward.y, z: l.forward.z),
            up: AVAudio3DVector(x: l.up.x, y: l.up.y, z: l.up.z))
        for v in voices where v.active && v.spatial && !v.is3D { place(v) }
    }

    func place(_ v: LoomAudioVoice) {
        var p = v.position
        if let e = v.element, let resolve = position { p = resolve(e) }
        if v.is3D {
            apply(v, point: p ?? listener3D.position)
            apply(v, volume: v.volume * v.gain)
            return
        }
        var pan = v.pan
        var att: Float = 1
        if v.positional, let p {
            let range = v.range > 0 ? v.range : settings.range
            let d = p - listener2D
            if range > 0 {
                pan = clamp(pan + d.x / (range * 0.5), -1, 1)
                let dist = simd_length(SIMD2(d.x, d.y))
                let t = clamp(1 - dist / range, 0, 1)
                att = t * t * (3 - 2 * t)
                if settings.rolloff != 1, settings.rolloff > 0 { att = pow(att, settings.rolloff) }
            }
        }
        if v.spatial {
            let l = listener3D
            let right = simd_normalize(simd_cross(l.forward, l.up))
            let angle = pan * .pi / 2
            apply(v, point: l.position + right * sin(angle) + simd_normalize(l.forward) * cos(angle))
        } else if abs(v.appliedPan - pan) > 0.0005 {
            v.appliedPan = pan
            v.player.pan = pan
        }
        apply(v, volume: v.volume * v.gain * att)
    }

    @inline(__always) private func apply(_ v: LoomAudioVoice, volume: Float) {
        guard abs(v.appliedVolume - volume) > 0.0005 else { return }
        v.appliedVolume = volume
        v.player.volume = volume
    }

    @inline(__always) private func apply(_ v: LoomAudioVoice, point: SIMD3<Float>) {
        let d = point - v.appliedPoint
        guard !(simd_length_squared(d) < 1e-8) else { return }
        v.appliedPoint = point
        v.player.position = AVAudio3DPoint(x: point.x, y: point.y, z: point.z)
    }

    public func update() {
        let start = CACurrentMediaTime()
        let now = engine.now
        if !paused {
            for v in voices where v.active {
                if v.fading {
                    let k = Float(clamp((now - v.fadeStart) / max(0.001, v.fadeLength), 0, 1))
                    v.gain = v.fadeFrom * (1 - k)
                    if k >= 1 {
                        v.player.stop()
                        v.active = false
                        v.element = nil
                        v.clip = nil
                        v.fading = false
                        continue
                    }
                    place(v)
                } else if v.positional {
                    place(v)
                }
            }
            stepMusic(now)
        }
        let us = (CACurrentMediaTime() - start) * 1e6
        stats.updates += 1
        stats.lastUpdateMicros = us
        stats.maxUpdateMicros = max(stats.maxUpdateMicros, us)
    }

    private func makeDeck() -> LoomAudioVoice {
        let v = LoomAudioVoice(spatial: true)
        engine.engine.attach(v.player)
        musicBuses += 1
        engine.engine.connect(v.player, to: musicMixer, fromBus: 0, toBus: musicBuses - 1, format: LoomAudioEngine.stereoFormat)
        linkMusic()
        decks.append(v)
        return v
    }

    public func playMusic(_ clip: LoomAudioClip, fade: Double = 1, volume: Float = 1, loop: Bool = true) {
        guard settings.allowsMusic else { return }
        let vol = clamp(volume, 0, 1)
        if musicName == clip.name, !decks.isEmpty, decks[deck].active {
            musicTarget = vol
            if musicFade == nil { decks[deck].player.volume = vol } else { musicFade?.to[deck] = vol }
            return
        }
        guard attach() || engine.offline else { return }
        engine.noteBusy()
        while decks.count < 2 { _ = makeDeck() }
        let now = engine.now
        let next = decks[deck].active ? 1 - deck : deck
        let incoming = decks[next]
        incoming.player.stop()
        incoming.clip = clip
        incoming.active = true
        incoming.loop = loop
        incoming.ends = loop ? .infinity : now + clip.duration + 0.05
        incoming.player.scheduleBuffer(clip.stereo(), at: nil, options: loop ? AVAudioPlayerNodeBufferOptions.loops : [], completionHandler: nil)
        var from = decks.map { $0.player.volume }
        from[next] = 0
        var to: [Float] = [0, 0]
        to[next] = vol
        deck = next
        musicName = clip.name
        musicTarget = vol
        musicLoop = loop
        if fade <= 0 {
            for (i, d) in decks.enumerated() {
                d.player.volume = to[i]
                if i != next { d.player.stop(); d.active = false }
            }
            musicFade = nil
        } else {
            incoming.player.volume = 0
            musicFade = (now, fade, from, to)
        }
        if !paused { incoming.player.play() }
    }

    public func stopMusic(fade: Double = 1) {
        guard !decks.isEmpty, !musicName.isEmpty else { return }
        musicName = ""
        if fade <= 0 || paused {
            for d in decks { d.player.stop(); d.active = false; d.player.volume = 0 }
            musicFade = nil
            return
        }
        musicFade = (engine.now, fade, decks.map { $0.player.volume }, [0, 0])
    }

    public var musicVolumes: [Float] { decks.map { $0.player.volume } }

    public var currentMusic: String { musicName }

    private func stepMusic(_ now: Double) {
        if let fade = musicFade {
            let k = Float(clamp((now - fade.start) / max(0.001, fade.length), 0, 1))
            let s = k * k * (3 - 2 * k)
            for (i, d) in decks.enumerated() where i < fade.from.count {
                d.player.volume = fade.from[i] + (fade.to[i] - fade.from[i]) * s
            }
            if k >= 1 {
                musicFade = nil
                for (i, d) in decks.enumerated() where fade.to[i] == 0 {
                    d.player.stop()
                    d.active = false
                }
            }
        }
        if !musicName.isEmpty, !musicLoop, !decks.isEmpty, decks[deck].ends <= now {
            decks[deck].active = false
            musicName = ""
        }
    }

    public func setUserPaused(_ value: Bool) {
        userPaused = value
        refreshPause()
    }

    public func setGamePaused(_ value: Bool) {
        guard gamePaused != value else { return }
        gamePaused = value
        refreshPause()
    }

    public func setHidden(_ value: Bool) {
        guard hidden != value else { return }
        hidden = value
        refreshPause()
    }

    private func refreshPause() {
        let want = userPaused || gamePaused || hidden
        guard want != paused else { return }
        let now = engine.now
        paused = want
        if want {
            pausedAt = now
            for v in voices + decks where v.active { v.player.pause() }
        } else {
            let shift = now - pausedAt
            if attached { engine.ensureRunning() }
            for v in voices + decks where v.active {
                if !v.loop { v.ends += shift }
                if v.fading { v.fadeStart += shift }
                v.player.play()
            }
            if var fade = musicFade {
                fade.start += shift
                musicFade = fade
            }
        }
        if attached { applyVolumes() }
    }

    private func restartAfterReset() {
        guard attached, !closed else { return }
        let now = engine.now
        for v in voices where v.active {
            if v.loop, let clip = v.clip {
                v.player.stop()
                v.player.scheduleBuffer(v.spatial ? clip.mono() : clip.stereo(), at: nil, options: AVAudioPlayerNodeBufferOptions.loops, completionHandler: nil)
                if !paused { v.player.play() }
            } else {
                v.active = false
            }
        }
        if !musicName.isEmpty, !decks.isEmpty, let clip = decks[deck].clip {
            let d = decks[deck]
            d.player.stop()
            d.player.scheduleBuffer(clip.stereo(), at: nil, options: musicLoop ? AVAudioPlayerNodeBufferOptions.loops : [], completionHandler: nil)
            d.ends = musicLoop ? .infinity : now + clip.duration
            if !paused { d.player.play() }
        }
    }

    public func reapIdle() {
        reap(engine.now)
        stats.activeVoices = activeVoices
        if !hasActivity, !paused { engine.noteIdle() }
    }
}

@inline(__always) func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }
