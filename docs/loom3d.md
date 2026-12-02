# Loom3D

How the Loom3D Metal engine runs `Scene3D { … }`: installation, the node model, the renderer, the clock and input, composite transforms, `Panel3D`, terrain and the trust limits.
Read it when a 3D document renders, costs or reacts differently than expected, or when you embed Loom3D in a host. The syntax (`Scene3D`, `Mesh`, `Light`, `Voxels`, `Terrain`, `Panel3D`, `g3d.*`) is in the [scene3d](../Sources/LoomCompiler/Docs/scene3d.md) topic (`loomc docs scene3d`).

Related pages: [Loom3D physics](loom3d-physics.md) (`.body3d`, `.joint3d` and the solver), [3D models](3d-models.md) (`Model`, skeletal animation, glTF), [Game core](game-core.md) (fixed-step loop, collision layers, follow camera rig, navmesh, custom physics), [Physics in Loom](physics.md) (deformables, fields, events).

## Example

```swift
voxels hopper(palette: ["w": "#f4efe6", "o": "#ff9f43", "k": "#222222"], size: [3, 3, 2], data: """
www www
wkw www
.o. .o.
""", scale: 0.2)

import g3d
state x = 0
on key(code) { if code == "right" { x += 1 } }
on tick(dt) { if g3d.hit("hero", "car") != nil { x = 0 } }

Scene3D(camera: .follow("hero", offset: [1, 7, 6], smoothing: 0.15), background: "#a8dcff", fog: [12, 30]) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.8, direction: [-0.4, -1, -0.5])
    Mesh(.plane).size([40, 1, 40]).color("#7bc96f")
    Voxels("hopper").position([x, 0, 0]).animation(0.12).id("hero")
    for i in range(6) key i {
        Mesh(.box).size([1.6, 0.8, 0.9]).position([i * 4, 0.4, -2]).move([3, 0, 0], wrap: [-12, 12]).color("#e5484d").tag("car")
    }
}.frame(height: 480)
```

The cars move with `.move` on the scene clock, so the document does no work per frame except the `g3d.hit` check in `on tick`.

## Installation and isolation

- `Loom3D` is its own SwiftPM target in this package. It depends on LoomCore, LoomUI, Loom3DPhysics, LoomModelPayload, LoomDeformables and LoomGame; among the library targets only LoomFuzz (the model fuzz targets of `loomc fuzz`) depends on it. A host that wants 3D links it and calls `Loom3D.install()` once at launch; it plugs in through the same `LoomPlugins.register` point as Loom2D. A scene creates a physics world only when a node has `.body3d`.
- LoomCore knows only data: `PropKey.scene3d` (the camera, background and fog record of a `Scene3D(camera:)`) and `PropKey.node3d` (one record per node), stored in `Style`'s rare effects box; the `g3d` library declaration, whose pure functions forward to `LoomStandardLibrary.pluginQueries` (empty until Loom3D installs them); and a `voxels` top-level declaration in the compiler. Documents without 3D decode and run exactly as before.
- Layout and the renderer stop at a `Scene3D`: layout gives it the proposed size and doesn't visit its children, and the renderer doesn't walk them, so 3D nodes are elements without frames or layers. The cost for other documents is one node-kind comparison in each.
- `.name(args)` (an enum case with arguments) compiles to a record `["case": "name", "_0": first positional, label: value…]`, which cameras, materials and terrain sources use.

## Nodes

- `Mesh`, `Light`, `Voxels` and `Terrain` compile to `rect` nodes and a 3D `Group` to a `zstack` node, each with one `node3d` record built from its arguments and its 3D modifiers (`position`, `rotation`, `scale`, `size`, `material`, `color`, `move`/`wrap`, `spin`, `tag`, `castShadow`, `receiveShadow`, `visible`). Other modifiers (`id`, `animation`, `hidden`, `onTap`) stay ordinary properties. The record is one expression, re-evaluated only when the state or loop item it reads changes.
- `LoomScenePlugin` keeps a `Node3D` per element and a flat array of nodes in depth-first order with parent indices. After every render it visits only the scene's touched children: a changed record is re-applied, and a structural change (new or removed children, a hidden element) rebuilds the array.
- `.animation(d)` on a node tweens position, rotation and scale from the shown value to the new one over `d` seconds (cubic in-out) on the scene clock. `.move(v, wrap:)` and `.spin` are evaluated from the scene clock (`position + v·t`, wrapped), so traffic, logs and trains cost no document work.
- Every frame (or once after a change), `Scene3DModel.update` computes local and world matrices, the instance matrix (world · size) and a world box per drawable node, and unions children's boxes into their groups (for `g3d.hit` on groups).

## Renderer

- One `CAMetalLayer` per scene, added to the scene element's layer. The device, queue, pipelines (main pass with 4x MSAA, shadow pass), depth state and comparison sampler are created once per process, on first use.
- **Batching.** Nodes are grouped by (mesh, material kind) into batches, rebuilt only when a node's mesh or material changes. Per frame, visible nodes are counted per batch, prefix-summed, and written straight into the frame's buffer: 512 bytes of uniforms followed by 80-byte instances (matrix, RGBA8 colour, material and shadow flags, roughness and metalness). One `drawIndexedPrimitives` per batch per pass. Buffers are triple-buffered behind a semaphore that never blocks (a frame with no free buffer is skipped) and grow geometrically, so a steady scene allocates nothing.
- **Culling.** A node's world box is tested against the six frustum planes (with a 2-unit margin while shadows are on, so casters just outside still shadow the view).
- **Model batching.** Visible copies of a model asset share its ordered submesh batches. The renderer counts accepted model nodes once per asset and puts each node's instance at the same offset within each of its submesh batches. A node's tint, material override, and bone matrices are applied per instance.
- **Shading.** Vertex colour (voxel palette, ambient occlusion in alpha) × instance colour. Unlit, lambert (hemisphere ambient, the directional light, up to 4 point lights) and PBR-lite (normalised Blinn-Phong specular from roughness, metalness tints the reflection, Schlick fresnel). Linear distance fog.
- **Shadows.** The first directional light renders a 1024² `depth32Float` map with an orthographic box around the camera's target, sized from the view and snapped to whole texels so it doesn't shimmer when the camera moves; 4 hardware-filtered comparison taps.
- **Memory.** The MSAA colour and depth targets are memoryless on Apple GPUs (private elsewhere). Drawables plus the shadow map are capped by trust (24 / 96 / 256 MB) by lowering the layer's scale.
- **No Metal.** Without a Metal device (or with `Loom3D.forceNoMetal`) the scene shows "3D needs Metal". `Loom3D.headless = true` runs scenes without a renderer, for tests.

## Clock and input

- The clock is `LoomView.loomFrames`, the shared visible-only display link. It runs while something moves, tweens, a follow camera is catching up, a body is awake, or the document has `on tick`, and stops otherwise; a change then draws one frame at once.
- Per frame: advance the scene clock (`dt` clamped to 0.1 s), update transforms, run `on tick(dt)` (every frame for app documents, at most 60 per second for user documents, 30 for untrusted) whose state changes sync before drawing, move the follow camera (exponential smoothing), draw.
- `on key(code, down)` comes from the view's key events; a document with key handlers takes focus when its scene attaches or is clicked. `on tap3d(id, x, y, z)` comes from a ray through the click: mesh bounds in local space, terrain surface intersections, and the ground plane `y = 0` when nothing is hit.
- **Watchdog.** A scene whose frames take longer than the budget (4 / 8 / 12 ms by trust) 30 times in a row is paused until its `Scene3D` arguments change.

## Composite transforms

Several plugins can run in one view, so a view can be a Loom2D body, sit in a `Panel3D` and run `.animation` at once.

- Each plugin declares `needs` (`.transforms` for layer transforms, `.hitMapping` for taps and hover), a `transformOrder` (Loom2D bodies 100, Loom3D panels 200) and whether it `ownsPose` (a body owns `.offset` and `.rotation`, which only seed it).
- A `LoomTransformComposer` is built only when some plugin needs transforms or hit mapping. Without one, stack culling and the renderer are unchanged; the renderer's only extra cost is one nil check per `applyTransform`.
- The final transform is `local · contribution(order 100) · contribution(order 200) …` (Core Animation concatenation order: local first). `local` is the element's scale, rotation3D and matrix, plus offset and rotation when no contributing plugin owns the pose. Plugins that write transforms every frame call `LoomView.composedTransform(element, from: self, t)`, which substitutes their fresh value and asks the other transform plugins for theirs.
- `.animation` on an element with a contribution is tweened by the composer (matrix entries interpolated with the element's curve: named timings, cubic béziers and springs), not by a Core Animation animation, so per-frame writes keep working.
- Hit testing maps the point through the inverse of the composed transform about the element's centre: affine transforms by the 2×2 inverse, projective ones by solving the plane homography (a point behind the camera misses).

## Panels

`Panel3D(.layers | .texture, width:, depth:)` places ordinary Loom views in a scene.

- It compiles to a `zstack` with a `node3d` record (`kind: "panel"`; only position, rotation, scale, move, spin, tag, visible, shadows and material are taken as 3D modifiers) and a `panel3d` record (mode, width, depth). A `Scene3D` that contains panels is marked, so layout and the renderer look for panels only in those scenes.
- Layout sizes each panel with a proposal of 320 × ∞ and places it at the scene's origin; the renderer walks panels (not other 3D nodes) into the scene's layer.
- After every camera update each panel gets `viewport · viewProj · world · diag(u, −u, u)` (u = world units per point) as a `CATransform3D` about the layer's centre.
- **`.layers`** panels get that transform as their layer transform (composed with their own local transform); a panel with a corner behind the camera is hidden. `depth: .auto` casts a ray from the eye to the panel's centre against the nodes' boxes: a hit before the centre puts the panel under the Metal layer (the Metal clear is made transparent and a backdrop of the scene's background is added); others sit above it, ordered far to near. `.front` and `.back` force a side. Panels under the scene, hidden or occluded refuse taps.
- **`.texture`** panels draw their layers with `CALayer.render(in:)` into one of two `IOSurface`s per panel (ping-pong, so the GPU never reads the one being written), wrapped as `MTLTexture`s without a copy. A panel is redrawn when something inside it changed, and from the presentation tree for 0.45 s after, so toggles and presses animate. Total texture memory is capped (8 / 32 / 64 MB by trust) by lowering the scale. Each panel is one draw of a unit card with the scene's lighting, shadows (it also casts into the shadow map) and fog; `.material(.unlit)` turns lighting off. Taps use the same projective mapping as `.layers` panels.
- A `Physics` container inside a panel is a surface in 3D: body transforms compose under the panel's projection, and pointer input is mapped back through it. A `Scene3D` inside a body moves with its layer, and `tap3d` maps through it the same way.

## Terrain

`Terrain(size: [columns, rows], cell:, height:, style:, step:, colors:, steep:)` is a heightfield grid centred on the node's local XZ plane; the arguments are in the language reference.

- **Samples.** Each instance reads one dense row-major `Float` array including both outer edges. Height sources are `.flat(h)`, authored rows `.grid([[…], …])` and seeded fractal value noise `.noise(seed:, amplitude:, scale:, octaves:)`. Equal source arguments share the initial array copy-on-write. Noise uses single-precision arithmetic and fixed-width wrapping integer operations, so the same seed gives bit-identical heights on arm64 and x86_64.
- **Smooth style.** Indexed vertices per tile, each cell split along the same diagonal as the physics heightfield; colours interpolate between height stops and blend towards `steep:` with slope.
- **Block style.** Each column takes its lower-X, lower-Z sample rounded to a multiple of `step:`. Equal, AO-compatible tops are joined greedily, and a wall is emitted only where a neighbour is lower. Vertex alpha carries four ambient-occlusion levels.
- **Chunks.** Geometry is built per 32×32-cell chunk. Each chunk is culled against the camera individually. Full smooth chunks are packed into shared vertex buffers (10 bytes per vertex) drawn as instances of one triangle strip; on Apple7-family GPUs and later the fragment shader fetches and interpolates the vertices itself, elsewhere the same data goes through the ordinary vertex pipeline with identical output. CPU mesh staging is released after upload.
- **Shadows.** With an unchanged light and shadow map, rigid terrain scenes redraw shadow depth only in the region where casters moved. Geometry, light or shadow-target changes invalidate the cached depth.
- **Sculpting.** `g3d.sculpt(id, x, z, radius, amount)` applies a circular world-XZ brush with smooth falloff. Picking, surface queries and collision see the edit at once; only the chunks whose samples, normals or AO depend on it are rebuilt, over the following frames. Edits survive re-evaluation and transform changes; changing a `Terrain(...)` argument resets the instance.
- **Background preparation.** Noise and authored grids above 4,096 cells fill on a serial background queue; small grids and constant fills are prepared synchronously. Simulation and `on tick` start once all admitted terrain samples and static bodies are ready, and surface queries return `nil` until then. Mesh builds use immutable sample snapshots on at most two concurrent batches of two workers each. Smooth chunks copy contiguous height rows with a clamped border for normal sampling. A scene installs at most 32 chunks per display tick.
- **Physics.** `.body3d()` or `.body3d(.static)` creates one static body with one native heightfield shape per 32×32-cell tile, reading the instance's samples ([Loom3D physics](loom3d-physics.md#narrowphase)). Sculpting refits the tile bounds in place and wakes nearby bodies. Block collision interpolates the quantised samples, so a ball rolls up the visible steps as ramps. Other body types on a terrain produce a compiler warning and use static collision.
- **Queries.** `g3d.height(x, z, id)` returns world Y and `g3d.normal(x, z, id)` the geometric unit normal; both default to the first admitted terrain and return `nil` outside it. Picking traverses the grid in distance order, including visible step walls; `on tap3d` receives the nearest world point, `g3d.pick(x, y, true)` the hit as a record, and `g3d.pick(x, y)` the id.

## Limits

| Trust | Nodes | Triangles drawn | Terrain cells per axis | Drawables + shadow map | Panel textures | Frame budget | `on tick` |
|---|---|---|---|---|---|---|---|
| untrusted | 500 | 100k | 128 | 24 MB | 8 MB | 4 ms | 30/s (and 30 fps) |
| user | 5000 | 1M | 256 | 96 MB | 32 MB | 8 ms | 60/s |
| app | 20000 | 4M | 512 | 256 MB | 64 MB | 12 ms | every frame |

- The combined cell budget across terrains in a scene is the square of the per-axis limit. Terrain chunks count towards the node limit and visible triangles towards the draw limit.
- Terrain inputs: cell spacing and block step 0.01…100, elevations −1024…1024, noise amplitude 0…1024, scale 0.01…65536, octaves 1…8, at most 16 colour stops. Literal sizes and authored grid dimensions are checked at compile time; runtime values clamp to the view's trust, and non-finite inputs use finite defaults.
- Voxel models are at most 64 per side and 60 colours, checked by the compiler and again when a model decodes at run time; parameters are clamped and non-finite values ignored. `Loom3DTests.testRandomNodeValuesNeverCrash` fuzzes the node values.

## Demos and tests

- The Demo gallery ([tools/demo.md](tools/demo.md)) has Loom3D pages including **A 3D scene** (lights, shadows, PBR, a voxel model and a procedural terrain), **Camera controls**, **Lighting and shadows**, **Materials**, **Picking and hit tests in 3D**, **Joints and motors in 3D**, **Text and emoji on 3D panels**, **3D with native views** and **Stress: bodies and nodes**.
- `Tests/Fixtures/demos/games/mossling.loom` is a complete voxel lane-hopping game in one file: six voxel models declared at the top, a 30-row window of lanes generated by pure functions of the row and a seed and streamed as the player advances, and traffic, rafts and trams that are `.move` nodes, so per frame the document only advances the hop and checks `g3d.hit`. `Loom3DTests.testMosslingGameStepIsDeterministic` plays it twice headless with the same keys and compares every state slot.
- `swift test --filter Loom3DTests` runs the engine's scene, panel, terrain, physics-integration and model tests.

## Rules and pitfalls

- The host must call `Loom3D.install()`. Without it, or without a Metal device, a `Scene3D` is an empty view (or shows "3D needs Metal").
- A `Scene3D` needs a size: give it `.frame(...)` or put it where its stack proposes one.
- Children of a `Scene3D` get no layout or layers; 2D modifiers on them (other than `id`, `animation`, `hidden`, `onTap`) have no effect. Put views in a `Panel3D`.
- World units, Y up, the default camera looking towards −z; rotations are in degrees applied x, then y, then z.
- Moving things with `.move` and `.spin` is free; moving them from `on tick` costs a document evaluation per frame. `on tick` keeps the clock running, and it runs at most 30 / 60 times per second below app trust, so scale motion by `dt`. Use `on fixedTick` for deterministic logic ([Game core](game-core.md)).
- At most 4 point lights; only the first directional light casts shadows.
- Limits clamp silently: a scene past its node or triangle budget draws less, oversized drawables and panel textures render at a lower scale, and a scene over its frame budget for 30 frames pauses until its `Scene3D` arguments change.
- `.layers` panels are never cut by a mesh (they are wholly over or under the scene) and take no shadows or fog; use `.texture` when the panel must be depth-tested and lit.
- Terrain surface queries return `nil` until background preparation of a large terrain has finished.
