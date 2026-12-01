import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let audioPages: [LoomGalleryPage] = [audioEffects, audioMusic, audio2D, audio3D, audioPause]

    static let audioEffects = LoomGalleryPage(id: "audio-effects", title: "Sound effects", summary: "One-shot effects with volume, pan and pitch; a per-sound voice limit steals the oldest copy. Space plays a coin", source: #"""
title "Audio: sound effects"
// audio.play(name, volume, pan, pitch) plays a preloaded buffer once; .sound(name, trigger:) plays when a value changes
import audio

state volume = 0.8
state pan = 0.0
state pitch = 1.0
state voices = 0
state last = "–"
state hits = 0
state sounds = ["blip", "coin", "jump", "hit", "laser", "explosion", "powerup", "step"]

on start { audio.preload(["builtin:coin", "builtin:laser", "builtin:hit", "builtin:jump"]) }

on key(code) {
    if code == "space" { audio.play("builtin:coin", volume, pan, pitch); last = "coin"; voices = audio.voices() }
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Sound effects").font(.title)
        Text("Built-in sounds are synthesized once into PCM buffers and played by a pool of voices on one AVAudioEngine. Click a sound, drag the sliders, or click here and press Space").font(.caption).color(.secondary)
    }
    Wrap(8) {
        for s in sounds key s {
            Button(s) { audio.play("builtin:" + s, volume, pan, pitch); last = s; voices = audio.voices() }.id("sfx." + s)
        }
    }
    HStack(spacing: 10) { Text("Volume \(fixed(volume, 2))").frame(width: 110); Slider(value: $volume, min: 0, max: 1).frame(width: 240).id("sfx.volume") }
    HStack(spacing: 10) { Text("Pan \(fixed(pan, 2))").frame(width: 110); Slider(value: $pan, min: -1, max: 1).frame(width: 240).id("sfx.pan") }
    HStack(spacing: 10) { Text("Pitch \(fixed(pitch, 2))").frame(width: 110); Slider(value: $pitch, min: 0.5, max: 2).frame(width: 240).id("sfx.pitch") }
    Wrap(8) {
        Button("Rapid fire ×12") {
            for i in range(12) { audio.play("builtin:laser", volume, pan, 0.8 + i * 0.05) }
            last = "laser ×12"
            voices = audio.voices()
        }.id("sfx.burst")
        Button("Footsteps") {
            for i in range(6) { after(i * 0.18) { audio.play("builtin:step", volume, i % 2 == 0 ? -0.4 : 0.4, 0.9 + random(i, 5) * 0.05) } }
            last = "steps"
        }.id("sfx.steps")
        Button("Hit (declarative)") { hits += 1 }.id("sfx.trigger")
        Button("Stop all") { audio.stopAll(); voices = 0 }.id("sfx.stop")
    }
    HStack(spacing: 8) {
        Circle().fill(hits % 2 == 0 ? "#4c8bf5" : "#e5484d").frame(width: 14, height: 14).sound("builtin:hit", trigger: hits, volume: 0.9)
        Text("Last: \(last) · voices playing: \(voices) · hits: \(hits)").font(.caption).monospaced("digits").id("sfx.status")
    }
    Text("A sound keeps at most 4 copies at once (voices: on .sound), so Rapid fire stops its oldest lasers instead of piling up. Apps get 32 voices per view, plugins 16, message widgets 4.").font(.caption).color(.secondary)
}.padding(20).audio(volume: 1)
"""#)

    static let audioMusic = LoomGalleryPage(id: "audio-music", title: "Music and crossfades", summary: "Looping music from state: pick a track and it crossfades; music, effects and master buses", source: #"""
title "Audio: music and crossfades"
// .audio(music:) follows state: a new name crossfades over crossfade: seconds, "" fades out
import audio

state track = 1
state fade = 1.5
state music = 0.8
state effects = 1.0
state master = 1.0
state paused = false
state tracks = ["", "builtin:music1", "builtin:music2", "builtin:hum"]

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Music and crossfades").font(.title)
        Text("Two decks per view: switching tracks fades one out while the other fades in on the audio clock, so a level change never cuts the music. Volumes are mixer buses").font(.caption).color(.secondary)
    }
    Segments(titles: ["Off", "Music 1", "Music 2", "Hum"], selected: track, compact: true).frame(width: 340, height: 28).onChange { track = newValue }.id("music.track")
    HStack(spacing: 10) { Text("Crossfade \(fixed(fade, 1)) s").frame(width: 130); Slider(value: $fade, min: 0, max: 5).frame(width: 220).id("music.fade") }
    HStack(spacing: 10) { Text("Music \(fixed(music, 2))").frame(width: 130); Slider(value: $music, min: 0, max: 1).frame(width: 220).id("music.volume") }
    HStack(spacing: 10) { Text("Effects \(fixed(effects, 2))").frame(width: 130); Slider(value: $effects, min: 0, max: 1).frame(width: 220).id("music.effects") }
    HStack(spacing: 10) { Text("Master \(fixed(master, 2))").frame(width: 130); Slider(value: $master, min: 0, max: 1).frame(width: 220).id("music.master") }
    Wrap(8) {
        Button(paused ? "Resume" : "Pause") { paused = !paused }.id("music.pause")
        Button("Coin over the music") { audio.play("builtin:coin") }.id("music.coin")
        Button("Imperative: Music 2 in 3 s") { audio.music("builtin:music2", 3) }.id("music.imperative")
    }
    ZStack {
        Rect().fill(.surface).cornerRadius(12)
        HStack(spacing: 6) {
            for i in range(16) key i {
                Rect().fill(hsl(200 + i * 8, 70, 55)).frame(width: 10, height: track == 0 || paused ? 6 : 10 + random(i + track * 16, 40)).cornerRadius(3).animation(0.3)
            }
        }
    }.frame(width: 340, height: 80)
    Text(track == 0 ? "Silence" : "Playing \(tracks[track])\(paused ? " (paused)" : "")").font(.caption).monospaced("digits").id("music.status")
}.padding(20).audio(music: tracks[track], crossfade: fade, musicVolume: music, effectsVolume: effects, volume: master, paused: paused)
"""#)

    static let audio2D = LoomGalleryPage(id: "audio-2d", title: "Positional sound in 2D", summary: "Physics bodies carry sounds: collisions click where they happen, a buzzing body pans as you throw it, the listener follows the ear", source: #"""
title "Audio: positional sound in 2D"
// .sound on a body follows it; audio.playOn(id, name) plays at a body; .audio(listener:) puts the ear on an element
import audio
import p2d

state hits = 0
state listen = "ear"

on collide(a, b, speed) {
    if speed > 120 {
        hits += 1
        audio.playOn(a == "" ? b : a, speed > 600 ? "builtin:hit" : "builtin:blip", min(1, speed / 900), 0.8 + random(hits, 8) * 0.05)
    }
}

VStack(spacing: 10, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Positional sound in 2D").font(.title)
        Text("Throw the yellow buzzer: its loop pans left and right and fades with distance from the ear. Collisions click where they happen. Drag the ear to move the listener").font(.caption).color(.secondary)
    }
    Wrap(8) {
        Button("Shake") { p2d.shake(900) }.id("pos2d.shake")
        Button("Toss buzzer") { p2d.toss("buzzer") }.id("pos2d.toss")
        Segments(titles: ["Ear", "Centre"], selected: listen == "ear" ? 0 : 1, compact: true).frame(width: 160, height: 28).onChange { listen = newValue == 0 ? "ear" : "" }.id("pos2d.listener")
        Text("\(hits) hits").font(.caption).monospaced("digits").id("pos2d.hits")
    }
    Physics(gravity: [0, 1400]) {
        for i in range(8) key i {
            Circle().fill(hsl(i * 40, 65, 55)).frame(width: 26, height: 26).offset(x: 40 + i * 64, y: 40 + random(i, 120)).body(.dynamic, restitution: 0.6, drag: true).id("ball\(i)")
        }
        ZStack { Text("bzz").font(size: 10, weight: .bold).color("#3a2a00") }.frame(width: 44, height: 44).background("#ffd166").cornerRadius(22).offset(x: 280, y: 200)
            .body(.dynamic, restitution: 0.4, drag: true).sound("builtin:engine", loop: true, volume: 0.6, pitch: 1.4).id("buzzer")
        ZStack { Text("👂").font(size: 20) }.frame(width: 36, height: 36).background("#2a3142").cornerRadius(18).offset(x: 282, y: 320).body(.kinematic, drag: true).id("ear")
    }.frame(width: 600, height: 380).background(.surface).cornerRadius(14).clip().audio(listener: listen, range: 600).id("pos2d.physics")
}.padding(20)
"""#)

    static let audio3D = LoomGalleryPage(id: "audio-3d", title: "Positional sound in 3D", summary: "Sound sources on Scene3D nodes, heard from the camera: an orbiting engine, a ticking beacon, HRTF or panning. Click first; ← → orbit", source: #"""
title "Audio: positional sound in 3D"
// .sound on a 3D node is a source in an AVAudioEnvironmentNode; the camera is the listener
import audio

state yaw = 0.0
state hrtf = false
state reach = 30.0
state beeps = 0
state orbiting = true

on key(code) {
    if code == "left" { yaw -= 15 }
    if code == "right" { yaw += 15 }
    if code == "space" { audio.playAt("builtin:explosion", [0, 0.5, 0], 0.9) }
}

on start { every(0.8) { beeps += 1 } }

VStack(spacing: 10, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Positional sound in 3D").font(.title)
        Text("Click the scene first · ← → move the camera around (the listener) · Space explodes at the centre. The red engine orbits; the blue beacon ticks from its corner").font(.caption).color(.secondary)
    }
    Wrap(8) {
        Segments(titles: ["Panning", "HRTF"], selected: hrtf ? 1 : 0, compact: true).frame(width: 180, height: 28).onChange { hrtf = newValue == 1 }.id("pos3d.mode")
        Button(orbiting ? "Stop orbit" : "Orbit") { orbiting = !orbiting }.id("pos3d.orbit")
        Text("Range \(round(reach))").frame(width: 80)
        Slider(value: $reach, min: 5, max: 60).frame(width: 160).id("pos3d.range")
    }
    Scene3D(camera: .perspective(fov: 50, position: [sin(yaw * 0.01745) * 12, 6, cos(yaw * 0.01745) * 12], target: [0, 0, 0]), background: "#10141c") {
        Light(.ambient, intensity: 0.45)
        Light(.directional, intensity: 0.9, direction: [-0.4, -1, -0.5])
        Mesh(.plane).size([24, 1, 24]).color("#2a3142")
        Mesh(.cylinder).size([0.6, 1, 0.6]).position([0, 0.5, 0]).color("#9aa3b5")
        Group {
            Mesh(.box).size([1.2, 0.6, 0.8]).position([5, 0.4, 0]).color("#e5484d").sound("builtin:engine", loop: true, volume: 0.8, pitch: 1.1).id("engine")
        }.spin(orbiting ? [0, 40, 0] : [0, 0, 0])
        Mesh(.sphere).size([0.7, 0.7, 0.7]).position([-6, 0.35, -6]).color("#4c8bf5").sound("builtin:blip", trigger: beeps, volume: 0.9).id("beacon")
    }.frame(width: 600, height: 380).cornerRadius(14).audio(range: reach, spatial: hrtf ? "hrtf" : "panning").id("pos3d.scene")
}.padding(20)
"""#)

    static let audioPause = LoomGalleryPage(id: "audio-pause", title: "Pause with the game", summary: "Sounds and music pause where they are with the game loop and when the view is hidden. Click first; Space jumps, P pauses", source: #"""
title "Audio: pause with the game loop"
// Physics(paused:) pauses the world, and the audio of the view with it (also .audio(paused:) and audio.pause())
import audio
import p2d

state paused = false
state score = 0
state jumps = 0

on key(code, down) {
    if down && code == "space" && !paused { p2d.velocity("hero", 0, -720); jumps += 1 }
    if down && code == "p" { paused = !paused }
}

on sensor(s, o) {
    if o == "hero" && s == "coin" { score += 1; audio.playOn("coin", "builtin:coin"); p2d.place("coin", 80 + random(score, 440), 120 + random(score + 7, 120)) }
}

VStack(spacing: 10, alignment: .leading) {
    HStack(spacing: 12) {
        VStack(spacing: 2, alignment: .leading) {
            Text("Pause with the game").font(.title)
            Text("Click the game first · Space jumps · P pauses. Paused audio holds its place: the music and the hum continue from there on resume").font(.caption).color(.secondary)
        }
        Spacer()
        Text("\(score) coins").font(size: 20, weight: "bold").monospaced("digits").id("pause.score")
        Button(paused ? "Resume" : "Pause") { paused = !paused }.id("pause.toggle")
    }
    Physics(gravity: [0, 1500], paused: paused) {
        Rect().fill("#55607a").frame(width: 600, height: 20).offset(x: 0, y: 340).body(.static)
        ZStack { Text("🙂").font(size: 18) }.frame(width: 32, height: 32).background("#4c8bf5").cornerRadius(8).offset(x: 280, y: 300)
            .body(.dynamic, fixedRotation: true).sound("builtin:jump", trigger: jumps, volume: 0.7).id("hero")
        Circle().fill("#ffd166").frame(width: 22, height: 22).offset(x: 290, y: 180).body(.kinematic, sensor: true).sound("builtin:hum", loop: true, volume: 0.25).id("coin")
    }.frame(width: 600, height: 360).background(.surface).cornerRadius(14).clip().id("pause.physics")
    Text(paused ? "Paused: world, sounds and music hold" : "Running").font(.caption).color(.secondary).id("pause.status")
}.padding(20).audio(music: "builtin:music1", musicVolume: 0.5)
"""#)
}
