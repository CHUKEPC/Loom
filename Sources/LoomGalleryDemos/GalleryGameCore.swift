import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let gameCorePages: [LoomGalleryPage] = [gameLoop, gameLayers, gameCamera, gameTilemap, gameSprites, gamePlatformerController, gamePathfinding, gameNavmesh]

    static let gameArt = #"""
pixels tiles(palette: ["g": "#5bbf4a", "G": "#8fe07a", "d": "#7a4b2a", "D": "#5e3a20", "p": "#c98b4f", "P": "#8a5a2e", "s": "#b8c0cc", "S": "#7d8794", "y": "#ffd43b", "Y": "#fff3b0"], size: [64, 8], data: """
gggggggg dddddddd pppppppp .......g g....... ........ ........ ssssssss
gGgggGgg ddDddddd PPPPPPPP ......gd dg...... ........ ..yyyy.. sSsssSss
dgddddgd dddddDdd .P....P. .....gdd ddg..... ...s...s .yYyyyy. ssssssss
ddDddddd dDdddddd .P....P. ....gddd dddg.... ..sss.ss .yYyyyy. SsssSsss
dddddDdd ddddDddd ........ ...gdddd ddddg... ..sss.ss .yYyyyy. ssssssss
dDdddddd dddddddd ........ ..gddddd dddddg.. .sssssss .yyyyyy. ssSsssSs
ddddDddd ddDddddd ........ .gdddddd ddddddg. .sssssss ..yyyy.. ssssssss
dddddddd dddddddd ........ gddddddd dddddddg ssssssss ........ sSssssss
""")
pixels heroArt(palette: ["k": "#1d1d2b", "y": "#ffcf99", "r": "#e5484d"], size: [48, 8], data: """
..kkkk.. ........ ..kkkk.. ..kkkk.. ..kkkk.. k.kkkk.k
.kyyyyk. ..kkkk.. .kyyyyk. .kyyyyk. .kyyyyk. .kyyyyk.
.kykyky. .kyyyyk. .kyykyk. .kyykyk. .kyykyk. .kyykyk.
.kyyyyk. .kykyky. .kyyyyk. .kyyyyk. .kyyyyk. .kyyyyk.
..krrk.. .kyyyyk. ..krrk.. ..krrk.. k.krrk.k ..krrk..
.krrrrk. .krrrrk. .krrrrk. .krrrrk. .krrrrk. .krrrrk.
..k..k.. ..k..k.. .k...k.. ...kk... ..k..k.. .k....k.
..k..k.. ..k..k.. k.....k. ...kk... .k....k. ..k..k..
""")
spritesheet hero(image: "heroArt", frame: 8, clips: [
    "idle": ["frames": [0, 1], "fps": 2],
    "run": ["frames": [2, 3], "fps": 10, "events": ["0": "step", "1": "step"]],
    "jump": ["frames": [4]],
    "fall": ["frames": [5]],
    "wave": ["frames": [0, 4, 0, 4], "fps": 6, "loop": false, "next": "idle", "events": ["3": "waved"]]
])

"""#

    static let gameLevel = #"""
tilemap level(tileset: "tiles", tile: 8, legend: ["#": 0, "%": 1, "=": 2, "/": 3, "(": 4, "^": 5, "c": 6], collision: ["#": .solid, "%": .solid, "=": .oneWay, "/": .slopeRight, "(": .slopeLeft], triggers: ["^": "spikes"], markers: ["@": "spawn"], data: """
...............................................................
...............................................................
...............................................................
.................c.c.c.........................................
................=====...........c.c............................
................................=====.............c............
.....@......c.......................................====.......
...........####...............................####.............
..........#%%%%#......^^...........c.c.c.....#%%%%.......c.....
....../###%%%%%%(....####....=====......../##%%%%%....####.....
#######%%%%%%%%%%####%%%%####.....#########%%%%%%%####%%%%#####
%%%%%%%%%%%%%%%%%%%%%%%%%%%%%^^^^^%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
""")

"""#

    static let gameLoop = LoomGalleryPage(id: "gamecore-loop", title: "Game loop", summary: "Fixed-step physics with interpolation, on fixedTick on game time, slow motion and pause; identical at 60 and 120 Hz.", source: #"""
title "Game loop"
import p2d
state scale = 1
state paused = false
state ticks = 0
state time = 0

on fixedTick(dt) {
    ticks += 1
    time = p2d.time()
}

VStack(spacing: 10, alignment: .leading) {
    Text("Fixed-step game loop").font(.title)
    Text("Physics steps at a fixed 120 Hz and draws interpolated frames; on fixedTick runs 30 times per second of game time. Slow motion scales game time, pause stops it, and the same inputs give the same results on a 60 Hz or a 120 Hz display.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button(paused ? "Resume" : "Pause") { paused = !paused }.id("loop.pause")
        Button("Slow motion") { scale = 0.2 }.id("loop.slow")
        Button("Normal") { scale = 1 }.id("loop.normal")
        Button("Fast") { scale = 2 }.id("loop.fast")
        Button("Reset") { p2d.reset() }.id("loop.reset")
        Spacer()
        Text("×\(scale) · \(ticks) fixed ticks · \(round(time * 10) / 10) s").font(.caption).color(.secondary).monospaced("digits")
    }
    Physics(gravity: [0, 900], paused: paused, timeScale: scale, tickHz: 30) {
        for i in range(24) key i {
            Circle().fill(hsl(i * 37 % 360, 70, 58)).frame(width: 24, height: 24).offset(x: 24 + (i % 12) * 30, y: 10 + floor(i / 12) * 34).body(.dynamic, shape: .circle, restitution: 0.55).id("ball\(i)")
        }
        Rect().fill(.secondary, opacity: 0.5).frame(width: 180, height: 12).cornerRadius(6).offset(x: 40, y: 170).rotation(14).body(.static)
        Rect().fill(.secondary, opacity: 0.5).frame(width: 180, height: 12).cornerRadius(6).offset(x: 220, y: 240).rotation(-14).body(.static)
    }.frame(height: 340).fillWidth().background(.card).cornerRadius(12).clip().id("loop.physics")
}.padding(16)
"""#)

    static let gameLayers = LoomGalleryPage(id: "gamecore-layers", title: "Collision layers", summary: "Named layers with collidesWith in 2D and 3D: ghosts pass through players, coins only sense the player, rays filter by layer.", source: #"""
title "Collision layers"
import p2d
import g3d
state sensed = 0
state sensed3d = 0
state rayHit = ""

on sensor(zone, other) { if zone == "coins" { sensed += 1 } }
on sensor3d(zone, other) { if zone == "gate" { sensed3d += 1 } }

VStack(spacing: 12, alignment: .leading) {
    Text("Collision layers").font(.title)
    Text("Orange players collide with the ground and each other, blue ghosts collide only with the ground and fall through players, and the green zone only senses players. The same layer names work in Scene3D.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button("Drop again") { p2d.reset() }.id("layers.reset")
        Button("Ray: ghosts only") { let h = p2d.raycast(200, 0, 200, 300, ["ghost"]); rayHit = h == nil ? "nothing" : h.id }.id("layers.ray")
        Spacer()
        Text("zone sensed \(sensed) players · ray hit \(rayHit)").font(.caption).color(.secondary)
    }
    Physics(gravity: [0, 900], layers: ["player", "ghost", "ground", "zone"]) {
        Rect().fill(.secondary, opacity: 0.5).frame(width: 400, height: 14).offset(x: 0, y: 236).body(.static, layer: "ground")
        Rect().fill(.green, opacity: 0.25).frame(width: 400, height: 60).offset(x: 0, y: 176).body(.sensor, layer: "zone", collidesWith: ["player"]).id("coins")
        for i in range(6) key i {
            Rect().fill(.orange).frame(width: 34, height: 34).cornerRadius(8).offset(x: 150 + (i % 2) * 20, y: 10 + i * 40).body(.dynamic, layer: "player", collidesWith: ["player", "ground", "zone"], drag: true).id("p\(i)")
        }
        for i in range(6) key i {
            Circle().fill(.blue, opacity: 0.8).frame(width: 30, height: 30).offset(x: 185 + (i % 2) * 14, y: -30 + i * 40).body(.dynamic, shape: .circle, layer: "ghost", collidesWith: ["ground"], drag: true).id("g\(i)")
        }
    }.frame(height: 250).fillWidth().background(.card).cornerRadius(12).clip().id("layers.physics")
    Text("3D: the gate senses only the orange crates; blue crates ignore orange ones").font(.headline)
    Scene3D(camera: .perspective(fov: 45, position: [0, 7, 11]), layers: ["player", "ghost", "ground", "zone"], background: "#18202c") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, direction: [-0.4, -1, -0.3], intensity: 0.9)
        Mesh(.box).size([12, 0.5, 6]).position([0, -0.25, 0]).color("#3d5a73").body3d(.static, layer: "ground")
        Mesh(.box).size([12, 1.5, 6]).position([0, 0.75, 0]).color("#4cd964").body3d(.sensor, layer: "zone", collidesWith: ["player"]).visible(false).id("gate")
        for i in range(5) key i {
            Mesh(.box).size(0.8).position([-2 + i, 2 + i * 0.6, 0]).color("#ff9f43").body3d(.dynamic, layer: "player", collidesWith: ["player", "ground", "zone"]).id("c\(i)")
            Mesh(.box).size(0.7).position([-1.8 + i, 4 + i * 0.6, 0.2]).color("#54a0ff").body3d(.dynamic, layer: "ghost", collidesWith: ["ground", "ghost"]).id("d\(i)")
        }
    }.frame(height: 260).cornerRadius(12)
    Text("gate sensed \(sensed3d) crates").font(.caption).color(.secondary)
}.padding(16)
"""#)

    static let gameCamera = LoomGalleryPage(id: "gamecore-camera", title: "Game camera", summary: "Follow camera with smoothing, dead zone, look-ahead, level bounds and trauma shake, in 2D and 3D.", source: gameArt + gameLevel + #"""
title "Game camera"
import p2d
import g3d
state smooth = 0.15
state dead = true
state look = true

VStack(spacing: 12, alignment: .leading) {
    Text("Game camera").font(.title)
    Text("Click the level and run with the arrows or A/D, jump with Space. The dashed box is the dead zone: the camera only moves when the hero leaves it, leads in the running direction and stops at the level edges.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button(dead ? "Dead zone on" : "Dead zone off") { dead = !dead }.id("camera.dead")
        Button(look ? "Look-ahead on" : "Look-ahead off") { look = !look }.id("camera.look")
        Button("Smooth \(smooth)") { smooth = smooth == 0 ? 0.15 : (smooth == 0.15 ? 0.5 : 0) }.id("camera.smooth")
        Button("Shake") { p2d.cameraShake(0.7) }.id("camera.shake")
        Button("Big shake 3D") { g3d.cameraShake(1) }.id("camera.shake3d")
    }
    Physics(gravity: [0, 1100], bounds: false, world: [1008, 192], camera: .follow("hero", smoothing: smooth, deadZone: dead ? [96, 48] : [0, 0], lookAhead: look ? [0.25, 0] : [0, 0], zoom: 1.25, shake: 14)) {
        Tilemap("level", scale: 2)
        Sprite("hero", scale: 2).offset(x: 80, y: 90).body(.platformer, speed: 200, jumpHeight: 60).id("hero")
    }.frame(height: 240).fillWidth().background("#9fd8ff").cornerRadius(12).clip().id("camera.physics")
    Scene3D(camera: .follow("ball", offset: [0, 5, 7], smoothing: smooth, deadZone: dead ? [2, 0, 2] : [0, 0, 0], lookAhead: look ? 0.3 : 0, bounds: [[-8, 0, -8], [8, 0, 8]], shake: 0.35), background: "#18202c") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, direction: [-0.4, -1, -0.3], intensity: 0.9)
        Mesh(.box).size([20, 0.5, 20]).position([0, -0.25, 0]).color("#3d5a73").body3d(.static)
        for i in range(8) key i {
            Mesh(.box).size([1, 0.6, 1]).position([-7 + i * 2, 0.3, -2 + (i % 3) * 2]).color("#7d8fb3").body3d(.static)
        }
        Mesh(.sphere).size(0.8).position([0, 1, 0]).color("#ffcc66").body3d(.dynamic, velocity: [4, 0, 2.5], restitution: 0.4).id("ball")
    }.frame(height: 220).cornerRadius(12)
    Button("Kick the ball") { g3d.push("ball", 6 - random() * 12, 2, 6 - random() * 12) }.id("camera.kick")
}.padding(16)
"""#)

    static let gameTilemap = LoomGalleryPage(id: "gamecore-tilemap", title: "Tilemaps", summary: "ASCII and Tiled (.tmj JSON) maps from a pixel-art tileset: merged colliders, one-way platforms, triggers, chunked cached rendering and live tile edits.", source: gameArt + gameLevel + #"""
title "Tilemaps"
import p2d
state dig = true
state tiled = false
state balls = [0, 1, 2]
state next = 3
state spiked = 0
state info = ""

tilemap castle(tiled: """
{"width": 12, "height": 6, "tilewidth": 8, "tileheight": 8, "orientation": "orthogonal",
 "tilesets": [{"firstgid": 1, "image": "tiles", "imagewidth": 64, "imageheight": 8, "tilewidth": 8, "tileheight": 8, "columns": 8, "tilecount": 8,
   "tiles": [{"id": 7, "properties": [{"name": "collision", "type": "string", "value": "solid"}]},
             {"id": 2, "type": "oneWay"},
             {"id": 3, "objectgroup": {"objects": [{"x": 0, "y": 0, "polygon": [{"x": 0, "y": 8}, {"x": 8, "y": 0}, {"x": 8, "y": 8}]}]}}]}],
 "layers": [{"type": "tilelayer", "name": "walls", "width": 12, "height": 6, "data": [
   8,0,0,0,0,0,0,0,0,0,0,8,
   8,0,0,0,0,0,0,0,0,0,0,8,
   8,0,0,3,3,3,0,0,0,0,0,8,
   8,0,0,0,0,0,0,0,0,0,4,8,
   8,0,0,0,0,0,0,0,0,4,8,8,
   8,8,8,8,8,8,8,8,8,8,8,8]},
   {"type": "objectgroup", "name": "spawns", "objects": [{"id": 1, "name": "drop", "type": "spawn", "x": 40, "y": 8, "width": 8, "height": 8}]}]}
""")

on sensor(zone, other) { if zone == "spikes" { spiked += 1 } }
on tap(x, y) {
    if dig {
        let t = p2d.tile(x, y)
        p2d.setTile(x, y, t == 0 ? 8 : 0)
        info = "tile \(t) → \(t == 0 ? 8 : 0) at \(floor(x)), \(floor(y))"
    } else {
        balls = balls + [next]
        next += 1
    }
}

VStack(spacing: 12, alignment: .leading) {
    Text("Tilemaps").font(.title)
    Text("The level is ASCII rows over a pixel-art tileset: grass and dirt merge into a few box colliders per 16×16 chunk, planks are one-way, slopes are polygons and spikes are triggers. Click to dig or build (setTile rebuilds one chunk), or switch to dropping balls. The second map is imported from Tiled JSON: stone walls, a one-way shelf and polygon slopes.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button(dig ? "Click digs" : "Click drops balls") { dig = !dig }.id("tilemap.mode")
        Button("Reset balls") { balls = [0, 1, 2]; p2d.reset() }.id("tilemap.reset")
        Button(tiled ? "Show the ASCII level" : "Show the Tiled import") { tiled = !tiled; balls = [0, 1, 2]; p2d.reset() }.id("tilemap.source")
        Spacer()
        Text("\(info) · spikes hit \(spiked)").font(.caption).color(.secondary)
    }
    Physics(gravity: [0, 900], bounds: false, world: tiled ? [288, 144] : [1008, 192], camera: .follow("ball0", smoothing: 0.3)) {
        if tiled {
            Tilemap("castle", scale: 3)
        } else {
            Tilemap("level", scale: 2)
        }
        for b in balls key b {
            Circle().fill(hsl(b * 53 % 360, 75, 60)).frame(width: 14, height: 14).offset(x: tiled ? 40 + b * 70 : 40 + (b * 97) % 900, y: 0).body(.dynamic, shape: .circle, restitution: 0.3).id("ball\(b)")
        }
    }.frame(height: 192).fillWidth().background(tiled ? "#2c3442" : "#9fd8ff").cornerRadius(12).clip().id("tilemap.physics")
}.padding(16)
"""#)

    static let gameSprites = LoomGalleryPage(id: "gamecore-sprites", title: "Sprite animation", summary: "Sprite sheets from a pixel atlas: named clips with fps, looping, next clips, frame events and flipping.", source: gameArt + #"""
title "Sprite animation"
import p2d
state clip = "idle"
state flip = false
state speed = 1
state steps = 0
state waves = 0
state ended = ""

on spriteEvent(name, id, current) {
    if name == "step" { steps += 1 }
    if name == "waved" { waves += 1 }
}
on spriteEnd(id, current) { ended = current }

VStack(spacing: 12, alignment: .leading) {
    Text("Sprite animation").font(.title)
    Text("spritesheet hero cuts an 8×8 grid from a pixels atlas into clips. run fires a step event on every frame, wave plays once, fires waved on its last frame and continues with idle.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        for c in ["idle", "run", "jump", "fall"] key c {
            Button(c) { clip = c }.id("sprites.\(c)")
        }
        Button("wave") { p2d.play("big", "wave", true) }.id("sprites.wave")
        Button(flip ? "Face right" : "Face left") { flip = !flip }.id("sprites.flip")
        Button("Speed ×\(speed)") { speed = speed == 1 ? 0.25 : (speed == 0.25 ? 3 : 1) }.id("sprites.speed")
    }
    Text("\(steps) steps · \(waves) waves · last ended: \(ended)").font(.caption).color(.secondary).monospaced("digits")
    Physics(gravity: [0, 0], bounds: false) {
        Sprite("hero", clip: clip, flip: flip, speed: speed, scale: 16).offset(x: 20, y: 10).id("big")
        for i in range(6) key i {
            Sprite("hero", clip: ["idle", "run", "jump", "fall", "run", "idle"][i], speed: 0.5 + i * 0.3, scale: 4).offset(x: 180 + (i % 3) * 48, y: 20 + floor(i / 3) * 60).id("small\(i)")
        }
    }.frame(height: 160).fillWidth().background(.card).cornerRadius(12).id("sprites.physics")
}.padding(16)
"""#)

    static let gamePlatformerController = LoomGalleryPage(id: "gamecore-platformer", title: "Platformer controller", summary: "A .body(.platformer) hero on a tilemap: coyote time, jump buffer, variable jump height, slopes, one-way planks, a moving lift, spikes and coins.", source: gameArt + gameLevel + #"""
title "Platformer controller"
import p2d
state coins = 0
state deaths = 0
state info = ""
state airJumps = 0

on fixedTick(dt) {
    let h = p2d.controller("hero")
    if h != nil {
        info = "\(h.state) · grounded \(h.grounded) · vx \(round(h.vx)) vy \(round(h.vy))"
        if p2d.tile(h.x, h.y) == 7 {
            p2d.setTile(h.x, h.y, 0)
            coins += 1
        }
    }
    let lift = p2d.body("lift")
    if lift != nil {
        if lift.x > 960 { p2d.velocity("lift", -60, 0) }
        if lift.x < 860 { p2d.velocity("lift", 60, 0) }
    }
}
on sensor(zone, other) {
    if zone == "spikes" && other == "hero" {
        deaths += 1
        p2d.cameraShake(0.6)
        p2d.place("hero", 80, 90)
        p2d.velocity("hero", 0, 0)
    }
}
on land(id, speed) { if speed > 700 { p2d.cameraShake(0.3) } }

VStack(spacing: 10, alignment: .leading) {
    Text("Platformer controller").font(.title)
    Text("Click the level. ← → or A/D run, Space / ↑ jumps (hold for higher), ↓ + Space drops through planks. Jumps still work just after leaving a ledge (coyote time) and a press just before landing is kept (jump buffer).").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button(airJumps == 0 ? "Double jump off" : "Double jump on") { airJumps = airJumps == 0 ? 1 : 0 }.id("platformer.double")
        Button("Respawn") { p2d.place("hero", 80, 90); p2d.velocity("hero", 0, 0) }.id("platformer.respawn")
        Spacer()
        Text("coins \(coins) · deaths \(deaths) · \(info)").font(.caption).color(.secondary).monospaced("digits")
    }
    Physics(gravity: [0, 1100], bounds: false, layers: ["hero", "ground"], world: [1008, 192], camera: .follow("hero", smoothing: 0.12, deadZone: [80, 40], lookAhead: [0.2, 0], zoom: 1.25)) {
        Tilemap("level", scale: 2, layer: "ground")
        Rect().fill("#c98b4f").frame(width: 48, height: 8).cornerRadius(3).offset(x: 860, y: 70).body(.kinematic, layer: "ground", velocity: [60, 0]).id("lift")
        Sprite("hero", scale: 2).offset(x: 80, y: 90).body(.platformer, layer: "hero", collidesWith: ["ground"], speed: 200, jumpHeight: 60, airJumps: airJumps).id("hero")
    }.frame(height: 240).fillWidth().background("#9fd8ff").cornerRadius(12).clip().id("platformer.physics")
    HStack(spacing: 8) {
        Button("◀") { p2d.input("hero", -1, false) }.id("platformer.left")
        Button("Stop") { p2d.input("hero", 0, false) }.id("platformer.stop")
        Button("▶") { p2d.input("hero", 1, false) }.id("platformer.right")
        Button("Jump") { p2d.input("hero", 0, true) }.id("platformer.jump")
    }
}.padding(16)
"""#)

    static let gamePathfinding = LoomGalleryPage(id: "gamecore-pathfinding", title: "A* pathfinding", summary: "p2d.path runs A* over a tilemap grid with diagonal moves, no corner cutting and line-of-sight smoothing.", source: gameArt + #"""
title "A* pathfinding"
import p2d
tilemap maze(tileset: "tiles", tile: 8, legend: ["#": 7], collision: ["#": .solid], data: """
##############################
#....#.........#.............#
#....#..####...#....######...#
#....#..#......#.........#...#
#.......#..#####..####...#...#
#####...#.........#......#...#
#.......#######...#..#####...#
#...#.............#..........#
#...#####..########..######..#
#.........................#..#
##############################
""")
state route = []
state diagonal = true
state build = false
state goal = [440, 140]
state info = ""

on tap(x, y) {
    if build {
        let t = p2d.tile(x, y)
        p2d.setTile(x, y, t == 0 ? 8 : 0)
    } else {
        goal = [x, y]
    }
    let found = p2d.path(24, 24, goal[0], goal[1], diagonal)
    route = found ?? []
    info = found == nil ? "no path" : "\(count(route)) corners"
}

VStack(spacing: 12, alignment: .leading) {
    Text("A* pathfinding").font(.title)
    Text("Click a floor tile to route there from the top-left corner, or switch to building walls; the path is smoothed to the fewest corners with a clear line between them.").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button(build ? "Click builds walls" : "Click sets the goal") { build = !build }.id("path.mode")
        Button(diagonal ? "Diagonal moves" : "4-way moves") {
            diagonal = !diagonal
            route = p2d.path(24, 24, goal[0], goal[1], diagonal) ?? []
        }.id("path.diagonal")
        Spacer()
        Text(info).font(.caption).color(.secondary)
    }
    Physics(gravity: [0, 0], bounds: false) {
        Tilemap("maze", scale: 2)
        for p, i in route key i {
            Circle().fill(.orange).frame(width: 10, height: 10).offset(x: p[0] - 5, y: p[1] - 5)
        }
        Circle().fill(.green).frame(width: 12, height: 12).offset(x: 18, y: 18)
        Circle().stroke(.red, width: 2).frame(width: 14, height: 14).offset(x: goal[0] - 7, y: goal[1] - 7)
    }.frame(width: 480, height: 176).background(.card).cornerRadius(12).id("path.physics")
}.padding(16)
"""#)

    static let gameNavmesh = LoomGalleryPage(id: "gamecore-navmesh", title: "3D navmesh", summary: ".navmesh() turns the tops of boxes and planes into a navigation mesh; click to walk a character along g3d.navPath.", source: #"""
title "3D navmesh"
import g3d
state route = []
state arrived = 0
state info = "Click a platform"

on tap3d(id, x, y, z) {
    let from = g3d.position("hero")
    let found = g3d.navPath(from[0], from[1] - 0.9, from[2], x, y, z)
    route = found ?? []
    info = found == nil ? "not reachable" : "\(count(route)) corners"
    if found != nil { g3d.navigate("hero", x, y, z, 4) }
}
on arrive3d(id) { arrived += 1 }

VStack(spacing: 12, alignment: .leading) {
    Text("3D navmesh").font(.title)
    Text("Platforms marked .navmesh() join into a walkable mesh where their edges meet and steps stay under 0.35 units. Clicking routes the character with a funnel-smoothed path and g3d.navigate walks it there; the far island is not connected.").font(.caption).color(.secondary)
    Text("\(info) · arrived \(arrived) times").font(.caption).color(.secondary)
    Scene3D(camera: .follow("hero", offset: [0, 9, 9], smoothing: 0.25), background: "#18202c") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, direction: [-0.4, -1, -0.3], intensity: 0.9)
        Mesh(.box).size([6, 0.4, 6]).position([0, -0.2, 0]).color("#3d5a73").body3d(.static).navmesh()
        Mesh(.box).size([2, 0.4, 6]).position([4, -0.2, 0]).color("#4b6a85").body3d(.static).navmesh()
        Mesh(.box).size([6, 0.4, 6]).position([8, -0.2, 0]).color("#3d5a73").body3d(.static).navmesh()
        Mesh(.box).size([6, 0.4, 2]).position([8, -0.2, -4]).color("#4b6a85").body3d(.static).navmesh()
        Mesh(.box).size([6, 0.6, 6]).position([8, 0, -8]).color("#5c7fa0").body3d(.static).navmesh()
        Mesh(.box).size([4, 0.4, 4]).position([-6, -0.2, -8]).color("#6b5a73").body3d(.static).navmesh()
        Mesh(.box).size([1, 1.5, 1]).position([8, 0.75, 1]).color("#7d8fb3").body3d(.static)
        for p, i in route key i {
            Mesh(.sphere).size(0.25).position([p[0], p[1] + 0.15, p[2]]).color("#ff9f43")
        }
        Mesh(.box).size([0.6, 1.8, 0.6]).position([-1, 1.2, 1]).color("#ffcc66").body3d(.character).id("hero")
    }.frame(height: 360).cornerRadius(12)
}.padding(16)
"""#)
}
