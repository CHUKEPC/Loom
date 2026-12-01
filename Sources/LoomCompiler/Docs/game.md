# Game core (Loom2D and Loom3D)

The fixed-step game loop, collision layers, game cameras, pixel art, tilemaps, sprite sheets, platformer controllers and pathfinding. Read it when a `Physics` or `Scene3D` becomes a game.

Games use a fixed-step loop, collision layers, a game camera, tilemaps, sprite sheets, a platformer controller and pathfinding. The full guide is the [game core guide](../../../docs/game-core.md).

```loom
import p2d
pixels tiles(palette: ["g": "#5bbf4a", "d": "#7a4b2a"], size: [16, 8], data: """
gggggggg dddddddd
gggggggg dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
""")
pixels heroArt(palette: ["r": "#e53935", "k": "#222222"], size: [32, 8], data: """
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
.rrrrrr. .rrrrrr. .rrrrrr. .rrrrrr.
.rkrrkr. .rkrrkr. .rkrrkr. .rkrrkr.
.rrrrrr. .rrrrrr. .rrrrrr. rrrrrrrr
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
.rrrrrr. .rrrrrr. .rrrrrr. .rrrrrr.
.r....r. ..r..r.. .r...r.. r......r
.k....k. .k....k. ..k.k... k......k
""")
spritesheet hero(image: "heroArt", frame: 8, clips: ["idle": ["frames": [0]], "run": ["frames": [1, 2], "fps": 10], "jump": ["frames": [3]], "fall": ["frames": [3]]])
tilemap level(tileset: "tiles", tile: 8, legend: ["#": 0, "=": 1], collision: ["#": .solid, "=": .oneWay], markers: ["@": "spawn"], data: """
.@..........
......===...
############
""")
on land(id, speed) { if speed > 400 { p2d.cameraShake(0.4) } }
Physics(gravity: [0, 900], layers: ["hero", "ground"], world: [96, 24], camera: .follow("hero", deadZone: [16, 8])) {
    Tilemap("level", layer: "ground")
    Sprite("hero").offset(x: 8, y: 0).body(.platformer, layer: "hero", collidesWith: ["ground"], speed: 80, jumpHeight: 24).id("hero")
}.frame(height: 200)
```

In `pixels` data `.` is a transparent pixel and whitespace is ignored. `tilemap` data rows use the `legend` and `markers` characters (`.` is empty), so `############` is a row of solid ground tiles.

- Input capture: a game's keys reach `on key(code, down)` once the player clicks the game, which gives it keyboard focus; Esc gives focus back and still runs `on key("escape")`.
  Add `.onLook { yaw = yaw + dx * 0.2 }` to the game view for mouse look: the click then also locks the pointer (the cursor hides and the mouse turns the camera) and `locked` tells the game whether it is captured.
  While captured, scrolls and pinches over the game go only to its `onScroll`, `onSwipe`, `onMagnify` and `onRotate`. The host shows a "Press Esc to exit" notice by itself; don't draw one. See `onLook` in input.
- Loop: `Physics(timeScale:, tickHz:, paused:)` and `Scene3D(timeScale:, tickHz:, paused:)`; `on fixedTick(dt)` runs on fixed game time before physics steps; `p2d.time()` / `g3d.fixedTime()`. Results are identical on 60 Hz and 120 Hz displays.
- Layers: `Physics(layers: [names])` / `Scene3D(layers:)`, `.body(layer:, collidesWith:)` / `.body3d(layer:, collidesWith:)`; sensors and character controllers respect them; raycasts and shape casts take an optional `layers` last argument.
- Camera: `Physics(world: [w, h], camera: .follow(id, smoothing:, deadZone: [w, h], lookAhead: [sx, sy], lookAheadSmoothing:, bounds: [x, y, w, h], zoom:, shake:, shakeDecay:))` or `.fixed(at: [x, y])`; `Scene3D(camera: .follow(id, offset:, smoothing:, deadZone: [x, y, z], lookAhead:, bounds: [[x, y, z], [x, y, z]], shake:, shakeDecay:))`;
  `p2d.cameraShake(amount)`, `g3d.cameraShake(amount)`, `p2d.camera()`.
- Assets (top level, constants): `pixels name(palette:, size:, data:)`, `spritesheet name(image:, frame:, columns:, margin:, spacing:, clips:)`, `tilemap name(tileset:, tile:, columns:, margin:, spacing:, legend:, collision:, triggers:, markers:, data: | layers:, collides:)` or `tilemap name(tiled: "map.tmj")`.
- Views inside `Physics`: `Tilemap(name, scale:, layer:, collidesWith:, friction:, draw:, collide:)` and `Sprite(sheet, clip:, flip:, speed:, playing:, scale:)`. A sprite can carry any `.body`. Both compile to the element's `game` property (the asset constant plus these options).
- Platformer: `.body(.platformer, speed:, acceleration:, airControl:, jumpHeight:, coyote:, buffer:, slope:, airJumps:, snap:, fallGravity:, lowJumpGravity:, maxFall:, keys:)`; `p2d.input(id, move, jump, down?)`, `p2d.controller(id)`, `on land(id, speed)`, `on jump(id)`.
- Sprites: `p2d.play(id, clip, restart?)`, `on spriteEvent(name, id, clip)`, `on spriteEnd(id, clip)`.
- Tiles: `p2d.tile(x, y, layer?)`, `p2d.setTile(x, y, tile, layer?)` (tile numbers as `p2d.tile` returns them: legend index + 1, 0 for empty), `p2d.objects(type?)`, `p2d.path(x1, y1, x2, y2, diagonal?)`; tile triggers run `on sensor(triggerName, id)`.
- 3D navmesh: `.navmesh()` on scene nodes; `g3d.navPath(x1, y1, z1, x2, y2, z2)`, `g3d.navNearest(x, y, z)`, `g3d.navigate(id, x, y, z, speed?)`, `on arrive3d(id)`.
