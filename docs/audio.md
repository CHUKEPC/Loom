# Loom audio

Sound effects, music and positional sound for Loom documents and games: the `.sound` and `.audio` modifiers and `audio.*` actions, the engine behind them, trust limits, the `LoomAudioPayload` format and how plugin sounds are decoded.
Read it when a document plays sound, when you tune voices or spatial audio, or when a host supplies sounds. The syntax summary is the [audio](../Sources/LoomCompiler/Docs/audio.md) topic (`loomc docs audio`).

Related pages: [Game core](game-core.md) (game loop and pause), [Loom3D](loom3d.md) (the camera as listener), [Security model](security.md) (trust levels).

`LoomAudio` is a SwiftPM target in this package built on `AVAudioEngine`; `LoomAudioPayload` is the PCM payload format that untrusted audio is decoded into; it depends only on the bounds-checked byte readers of the dependency-free `LoomWireBytes` module. The host installs it once with `LoomAudio.install()`, next to `Loom2D.install()` and `Loom3D.install()`.

## Syntax

```swift
import audio
state level = 1
state paused = false
state speed = 0

Physics {
    Circle().frame(width: 24, height: 24).body(.dynamic).id("hero")
        .sound("builtin:engine", loop: true, volume: 0.6, pitch: 0.8 + speed / 20)
    Rect().frame(width: 40, height: 40).id("coin").sound("builtin:coin", trigger: level)
}
.audio(music: level == 1 ? "builtin:music1" : "builtin:music2", crossfade: 2, paused: paused, listener: "hero")

on collide(a, b, speed) { audio.playOn(a, "builtin:hit", min(1, speed / 400)) }
on key(code, down) { if code == "space" && down { audio.play("builtin:jump", 0.8, 0, 1 + random() * 0.1) } }
```

- `.sound(name, loop:, volume:, pitch:, pan:, playing:, trigger:, spatial:, range:, voices:, fade:)` on any view or 3D node is an emitter. With `loop: true` it plays while `playing` is true and stops with a `fade` when it turns false or the view goes away; `volume` and `pitch` follow state every frame. Without `loop` it is a one-shot played when the view appears and every time `trigger` changes. `spatial: true` (the default) places it at the view or node relative to the listener; `voices` caps how many copies of this sound play at once (4 by default, the oldest is stolen).
- `.audio(music:, musicVolume:, loopMusic:, crossfade:, volume:, effectsVolume:, paused:, listener:, range:, rolloff:, spatial: .panning | .hrtf, voices:)` once per document configures it: the music track (changing the name crossfades over `crossfade` seconds, `""` fades it out), master, music and effects bus volumes, pause, the listener element or 3D node id, the distance at which positional sound is silent, the attenuation curve and the voice limit (clamped to the trust limit).
- `import audio` actions: `audio.play(name, volume?, pan?, pitch?)`, `audio.playAt(name, [x, y] | [x, y, z], volume?, pitch?)`, `audio.playOn(id, name, volume?, pitch?)`, `audio.start(key, name, volume?, pitch?, id?)` (a keyed loop, restarted by the same key), `audio.stop(key, fade?)`, `audio.set(key, volume, pitch?)`, `audio.music(name, fade?, volume?, loop?)`, `audio.stopMusic(fade?)`, `audio.volume("master" | "music" | "effects", value)`, `audio.pause()`, `audio.resume()`, `audio.stopAll()`, `audio.preload([names])`. Queries: `audio.duration(name)` (seconds or `nil` until loaded), `audio.playing(key)`, `audio.voices()`.
- Sound names: `builtin:blip`, `builtin:coin`, `builtin:jump`, `builtin:hit`, `builtin:laser`, `builtin:explosion`, `builtin:powerup`, `builtin:step`, `builtin:engine`, `builtin:hum` (effects, synthesised once and cached) and `builtin:music1`, `builtin:music2` (8 s loops) work everywhere. User documents and plugins also use the sounds of their package (`LoomView.sounds`, see [Plugin audio](#plugin-audio)); app-trusted documents also use clips registered with `LoomAudio.register(name:clip:)` / `LoomAudio.registerPayload(name:data:)` and the host's `LoomAudio.soundLoader`.

## Engine

- One shared `LoomAudioEngine` owns the `AVAudioEngine`. Each `LoomView` that uses audio gets a `LoomAudioSession` with its own mixer on a bus of the engine's main mixer: an effects mixer, a music mixer with two decks, and an `AVAudioEnvironmentNode` for positional voices. Nodes are connected lazily and source first (player, then its mixer, then the session mixer), which keeps a running engine from rendering half-connected graphs.
- Clips are preloaded into 48 kHz `AVAudioPCMBuffer`s (`LoomAudioClip`); a mono and a stereo variant are made once on demand. `LoomAudioLibrary` caches them by scope and name (LRU, 128 MiB). Payloads up to 384 KiB are converted inline, larger ones on a background queue; a one-shot that arrives more than 350 ms late is dropped instead of playing out of time.
- Voices are pooled `AVAudioPlayerNode`s scheduled with `scheduleBuffer` at the engine's next render time, so a sound starts within one IO buffer. Mono voices go through the environment node (pitch via the voice's rate, position in 2D or 3D); stereo voices through the effects mixer (pan via the player's pan). When the session is at its voice limit the oldest voice of the same sound, then the oldest voice overall, is stolen; per-sound limits (`voices:`) are applied first.
- Music: two decks alternate; a new track starts on the idle deck and both ramp over the crossfade. Ramps, fades, emitter positions and the listener are applied by the session's per-frame `update()`, which runs on the view's frame clock only while something plays, fades or moves, and allocates nothing (the test measures 8000 updates with moving voices). The built-in tracks resolve their notes per eighth-note block at 120 BPM. Each block contains 12,000 frames at 48 kHz, and the oscillators and envelopes use the original sample clock.
- Positional sound: in 2D views (`Physics`, ordinary views) the listener is the `listener:` element or the view's centre; a voice is panned by its horizontal offset and attenuated with a smoothstep curve to `range` (the view's larger side by default). In `Scene3D` the listener is the camera (its eye, forward and up), or the `listener:` node, and voices use the environment node's 3D position with inverse-distance rolloff (`spatial: .hrtf` switches to HRTF rendering).
- Pause: `.audio(paused: true)`, `audio.pause()`, a paused `Physics` / `Scene3D`, and the view being hidden or off screen all pause the session's players; one-shot end times and fades are shifted so they resume where they were. The engine stops itself 4 s after the last session goes idle and restarts on demand or after a configuration change (a device switch).
- `LoomAudio.muted` silences every session (the editor and screenshot tools set it).

## Limits

| | untrusted | user | app |
|---|---|---|---|
| Voices per view | 4 | 16 | 32 |
| Maximum volume | 0.5 | 1 | 1 |
| Emitters (`.sound`) | 8 | 64 | 256 |
| Music | no | yes | yes |
| Sources | builtins | builtins, package sounds | builtins, package sounds, registered, loader |

Decoded payload limits (`LoomAudioLimits`): `standard` 32 MiB file, 600 s, 240 MiB PCM; `plugin` 2 MiB file, 60 s, 24 MiB PCM; `untrusted` 512 KiB, 8 s, 4 MiB. Names are 1–200 bytes without `/`, `\` or a leading dot; names that failed to load are remembered so a missing sound costs one lookup.

## Payload format

`LoomAudioPayload` (TGA1) is the only audio data the engine accepts from outside the app: a 16-byte little-endian header (magic `TGA1`, version 1, 1 or 2 channels, a zero byte, sample rate 8000–48000, frame count) followed by planar Float32 samples. `decode(_:limits:)` rejects bad magic, versions, formats, truncated or trailing bytes, payloads over the limits and any sample that is not finite or exceeds ±4. The container helpers (`LoomAudioContainer.sniff`, `matches(_:fileExtension:)`, `looksExecutable`) recognise WAV, CAF, M4A (`ftyp` with an audio brand) and ADTS AAC by their bytes.

## Plugin audio

A plugin package may contain `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Each file must be at most 2 MiB, sniff as its extension's container and not look executable; a package carries at most 32 sounds and 6 MiB of audio (48 MiB decoded). Using sounds needs the `audio` permission in the manifest.

The files are never decoded in the process that plays them. At import the host sends each one to a sandboxed decode service with no network and no file access. The reference host's service opens the file from memory with AudioToolbox (`AudioFileOpenWithCallbacks` + `ExtAudioFile`), accepts only PCM, AAC and ALAC streams, checks the declared length before decoding, converts to at most two channels of Float32 at up to 48 kHz and replies with a TGA1 payload; it decodes one file at a time (at most 4 queued), with a 10 s watchdog that exits the process. The host decodes the reply again with `LoomAudioPayload.decode(_:limits: .plugin)` before storing it, so a compromised service can only produce a valid, bounded PCM buffer.

At runtime the package's payloads are the view's `sounds` (`LoomAudioAssetSource`); a plugin without the `audio` grant gets no sound source, and its `audio.*` calls and `.sound` / `.audio` modifiers are rejected at validation.

## Tests and benchmark

- `swift test --filter LoomAudioTests` at the repository root: payload format and fuzzing, the engine in offline manual rendering (voices, limits, stealing, pan, pitch, 3D attenuation, crossfades, pause and hide, allocation-free updates, sessions created while the engine runs), the plugin (emitters, triggers, trust, listener, pause with the game loop), the compiler and the gallery pages.
- `swift run -c release loomaudiobench` at the repository root renders an offline engine with N voices and reports the per-frame `update()` cost, the render cost and steady-state allocations.
- Demo gallery ([tools/demo.md](tools/demo.md)), Audio section: **Sound effects**, **Music and crossfades**, **Positional sound in 2D**, **Positional sound in 3D**, **Pause with the game**.

## Rules and pitfalls

- The host must call `LoomAudio.install()`; without it `.sound`, `.audio` and `audio.*` do nothing.
- `.audio(...)` configures the whole document; use it once.
- A one-shot `.sound` plays when the view appears and whenever `trigger` changes; it does not replay on re-render. A looping `.sound` plays while `playing` is true.
- Trust limits clamp silently: untrusted documents get 4 voices, volume at most 0.5, 8 emitters, built-in sounds only and no music; voices past the limit steal the oldest voice of the same sound, then the oldest overall. `.audio(voices:)` can only lower the limit.
- Package sounds need the `audio` permission; without it a plugin's audio calls and modifiers fail validation.
- Sound names are 1–200 bytes without `/`, `\` or a leading dot. A name that failed to load is remembered and stays silent; `audio.duration(name)` returns `nil` until a clip has loaded, and a one-shot that arrives more than 350 ms late is dropped.
- Sound pauses with the view: hidden or off-screen views, a paused `Physics` or `Scene3D`, `.audio(paused: true)` and `audio.pause()` all pause it and resume where it was.
- 2D spatial sound pans by horizontal offset from the listener and fades out at `range` (default the view's larger side); in `Scene3D` the listener defaults to the camera.
