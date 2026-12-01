# Audio (LoomAudio)

Sound effects, music, positional sound and audio actions. Read it when a document plays sound; the host must link LoomAudio.

```loom
import audio
state level = 1
state speed = 0
state paused = false

Physics {
    Circle().frame(width: 24, height: 24).body(.dynamic).id("hero")
        .sound("builtin:engine", loop: true, volume: 0.6, pitch: 0.8 + speed / 20)
    Rect().frame(width: 40, height: 40).id("coin").sound("builtin:coin", trigger: level)
}
.audio(music: level == 1 ? "builtin:music1" : "builtin:music2", crossfade: 2, paused: paused, listener: "hero")

on collide(a, b, speed) { audio.playOn(a, "builtin:hit", min(1, speed / 400)) }
```

- Audio needs the host to link LoomAudio and call `LoomAudio.install()`; without it the modifiers and actions do nothing.
- `.sound(name, loop: false, volume: 1, pitch: 1, pan: 0, playing: true, trigger:, spatial: true, range:, voices: 4, fade: 0.05)` on a view or 3D node is an emitter. A looping sound plays while `playing` is true and fades out over `fade` seconds when it turns false or the view goes away; `volume` and `pitch` follow state.
  A one-shot plays when the view appears and whenever `trigger` changes. With `spatial` the sound is placed at the view or node relative to the listener; `voices` caps the copies of this sound playing at once.
- `.audio(music:, musicVolume: 1, loopMusic: true, crossfade: 1, volume: 1, effectsVolume: 1, paused: false, listener:, range:, rolloff: 1, spatial: .panning | .hrtf, voices:)` once per document: the music track (a new name crossfades, `""` fades out), bus volumes, pause, the listener element or node id (by default the view centre in 2D and the camera in `Scene3D`),
  the distance at which positional sound is silent, and the voice limit.
- Actions (`import audio`): `audio.play(name, volume?, pan?, pitch?)`, `audio.playAt(name, [x, y] or [x, y, z], volume?, pitch?)`, `audio.playOn(id, name, volume?, pitch?)`, `audio.start(key, name, volume?, pitch?, id?)` starts a keyed loop, `audio.stop(key, fade?)`, `audio.set(key, volume, pitch?)`, `audio.music(name, fade?, volume?, loop?)`, `audio.stopMusic(fade?)`,
  `audio.volume("master" | "music" | "effects", value)`, `audio.pause()`, `audio.resume()`, `audio.stopAll()`, `audio.preload([names])`. Queries: `audio.duration(name)`, `audio.playing(key)`, `audio.voices()`.
- Sounds: the built-in `builtin:blip`, `builtin:coin`, `builtin:jump`, `builtin:hit`, `builtin:laser`, `builtin:explosion`, `builtin:powerup`, `builtin:step`, `builtin:engine`, `builtin:hum`, `builtin:music1` and `builtin:music2`.
  Any other name comes from the host: it registers clips with `LoomAudio.register(name:clip:)` or `LoomAudio.registerPayload(name:data:)`, or loads them on demand through `LoomAudio.soundLoader`.
- Pause: sound pauses with `.audio(paused: true)`, `audio.pause()`, a paused `Physics` or `Scene3D`, and while the view is hidden, and resumes where it was.
- Limits: 4 voices, volume at most 0.5, 8 emitters, built-in sounds only and no music in untrusted documents; 16 voices and 64 emitters in user documents; 32 voices and 256 emitters in app documents.
