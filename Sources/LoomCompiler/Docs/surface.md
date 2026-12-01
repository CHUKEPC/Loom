# Surfaces and effects

Corners, borders, shadows, gradients, blur, masks, shaders, transforms, blend modes, backdrops, glass, particles and replicas. Read it when a view needs more than a background colour; colour tokens are in the `theme` topic.

[Rules](#rules) · [Corners, borders and shadows](#corners-borders-and-shadows) · [Gradients](#gradients) · [Blur, masks and shaders](#blur-masks-and-shaders) · [Transforms and blending](#transforms-and-blending) · [Backdrops and glass](#backdrops-and-glass) · [Emitters and replicas](#emitters-and-replicas)

## Rules

1. `background` fills the view's frame, padding included; `cornerRadius` rounds the fill, the border and the shadow; `clip()` also clips the children.
2. Effects apply to the view and its children together; they do not change layout.
3. Every effect animates with the view's `.animation` or an animated update, like any other property (the `animation` topic).
4. Colours are theme tokens or literals with `opacity:`, `light:` and `dark:` (the `theme` topic).
5. Native views (text fields, hosted media) are not part of a view's rendered content: shaders, masks and blur do not reach them.
6. Exact formulas of these effects are in the `effect-metrics` topic, host hooks in the `hosting` topic.

```loom
VStack(spacing: 12) {
    Text("Card").padding(16).fillWidth().background(.card).cornerRadius(12).shadow(color: .black, radius: 8, y: 2, opacity: 0.12)
    HStack { Text("12").font(.caption).bold().color(.white) }.padding(h: 6, v: 1).background(.red).cornerRadius(9, curve: "drawn")
    Rect().gradient(colors: ["accent", "purple"], angle: 90).frame(height: 60).cornerRadius(12)
    Spacer()
}.padding(16).background(.groupedBackground)
```

## Corners, borders and shadows

### cornerRadius, clip

`cornerRadius(n)` (`radius`, `corner`) rounds the view; `clip()` clips its children to the rounded bounds.
- `cornerRadius(topLeading: 6, topTrailing: 6)` rounds only some corners (`topLeading`, `topTrailing`, `bottomLeading`, `bottomTrailing`; the others take the plain radius, else 0): `.cornerRadius(18).cornerRadius(bottomLeading: 4)` is a bubble with a tail corner. The labelled form is the `corners` property.
- `curve: "continuous"` uses the continuous (squircle) corner curve.
- `curve: "drawn"` draws the filled box as a bitmap whose edges match a filled Core Graphics path, for count badges. Put the background and the drawn corner on a container around the text, as in the example above: on a `Text` itself the fill is not drawn.
- `curve: "path"` rounds with a path even when the radii are equal; its radii are scaled down together only when two corners of one side need more than the side.

### border, borderColor, borderWidth

`border(.token, width)`, or `borderColor`/`borderWidth`; `border()` alone is 1 px in `separator`. Per side: `border(.blue, leading: 4)`, `border(.separator, top: 1, bottom: 1)` (the `borderSides` property), drawn inside the frame. Dashed: `border(.separator, 1, dash: [4, 2])`, following `cornerRadius`.

### shadow, opacity

`shadow(radius)` (`shadow()` is 6) and `opacity(0…1)`. `shadow(color:, radius:, x:, y:, opacity:)` sets the whole shadow (`shadowStyle`; defaults black, radius 6, y radius / 3, opacity 0.18). The shadow follows the rounded rect; `path: false` follows the content's shape instead (a glow).

## Gradients

### gradient

`gradient(colors: ["accent", "purple"], angle: 90, stops: [0, 1], type: "linear" | "radial" | "conic")`

Fills the background with a gradient, following `cornerRadius`. `angle` is in degrees (0 = left to right, 90 = top to bottom); `start: [x, y], end: [x, y]` give the axis in unit coordinates instead (`start: [0, 1], end: [1, 0]` runs corner to corner whatever the aspect ratio). `locations:` is an alias of `stops`.
- `type: "conic"` turns around `center: [x, y]` from `startAngle` (radians).
- `type: "shimmer"` with `colors: [base, shine]` is a loading shimmer: a band sweeps across the view, in step with every other shimmer; `within: [w, h], at: [x, y]` lets separate skeleton blocks share one sweep.
- `type: "wallpaper"` with four colours and `phase:` is an animated wallpaper gradient that morphs when `phase` changes.
- `space: "name"` samples colours a host supplies (the `hosting` topic).
- Colours, stops and the conic angle animate with the `gradientColors`, `gradientStops` and `startAngle` keyframe tracks (the `animation` topic).

## Blur, masks and shaders

### blur

`blur(radius)` blurs the view and its content. A changed radius animates with the view's `animation(…)`, springs included: `.opacity(on ? 1 : 0).blur(on ? 0 : 5).animation(.smooth)`.

### mask

`mask("circle")`, `mask("capsule")`, `mask(image: "name")` keeps only the inside of the shape or the image's alpha; `mask("")` removes it.
- `mask(path: d, stroke: w, cap: "round")` keeps an SVG path in the view's own points (not fitted to the frame), stroked or filled; `fillRule: "evenOdd"` with an outer rect cuts a hole. Its path and width animate with the `path` and `lineWidth` keyframe tracks.
- `mask("shimmer")` sweeps a bright band over text ("thinking"); `mask("thinking")` and `mask("pending")` are softer sweeps for pending values.

### mask (subtree)

`mask { views }` masks the view with the alpha of a whole subtree laid out in the view's frame; modifiers after it apply to the masked result.

### shader

`shader("name", a, b, …, animated: true)` (also `colorEffect`, `distortionEffect`, `layerEffect`) runs a Metal function over the view's rendered content. Up to 8 arguments: numbers, colour tokens or lists of up to 4 numbers; a change redraws without layout.
Built-ins: `identity`, `grayscale(amount)`, `tint(color, amount)`, `shimmer(color, width, period)`, `wave(amplitude, wavelength, speed)`, `ripple([x, y, 1], amplitude, frequency, decay, speed, period)`, `pixellate(cell)`, `glow(color, radius, strength)`, `noise(amount)`.
`animated: true` gives the function a running `time`. App documents can write their own (the `shaders` topic). Without Metal the plain view shows.

### stroke

`stroke(start: 0, end: 1)` draws only that part of a `Path`'s stroke (animate `end` to draw a line); `dash([on, off])`, `lineCap("butt"/"round"/"square")`, `lineJoin("miter"/"round"/"bevel")` and `fillRule("nonZero"/"evenOdd")` style it. With an animation a new path of the same commands morphs into place.

### rasterize

`rasterize(true)` draws an `Svg` as one cached bitmap, `rasterize(false)` as shape layers; by default small solid drawings are layers and the rest bitmaps.

### pathData

`pathData` is the path of a `Path`, set by its first argument; `svg` is the compiled drawing of an `Svg`.

## Transforms and blending

### transform

`transform(matrix: [a, b, c, d, tx, ty])` (affine) or 16 numbers (a 4×4 matrix, row by row) applies a matrix before offset, scale and rotation. `anchor(x: 0…1, y: 0…1)` or `anchor(.leading/.top/.topLeading/…)` is the point scale and rotation happen around.

### rotation3D

`rotation3D(angle, axis: "x"/"y"/"z", perspective: 500)` rotates in 3D after offset, scale and `rotation`; `perspective` is the eye distance in points (0 = none).

### backface

`backface(false)` hides the view when it is turned away (the faces of a flipped card or a cube); `backface(true)` shows the mirrored back.

### cube

`cube(progress: p, direction: "right"/"left", settle: true)` on a container with two children (the outgoing face, then the incoming one, each with `backface(false)`) turns a cube between them; `progress` 0…1 follows a drag, and with `settle` a change to 0 or 1 animates.

### blend

`blend("multiply")` composites the view onto what is behind it: `multiply`, `screen`, `overlay`, `darken`, `lighten`, `colorDodge`, `colorBurn`, `softLight`, `hardLight`, `difference`, `exclusion`, `hue`, `saturation`, `color`, `luminosity`, `linearBurn`, `linearDodge`, `subtract`, `divide`, `sourceAtop`, `sourceIn`, `sourceOut`, `sourceOver`.

### hardEdges

`hardEdges()` turns edge antialiasing off for the view's own layer, so a view that slides to a fractional position keeps hard edges.

### preventsCapture

`preventsCapture()` (or `preventsCapture(cond)`) hides the view from screenshots, screen recordings and window captures while it looks the same on screen, for protected content.

## Backdrops and glass

### backdrop

`backdrop(blur: 20, saturation: 1.8, brightness: 0)` blurs and tints what is behind the view, inside its bounds. `backdrop(material: "window", tint: "#00000040")` uses a system material instead: `"window"`, `"hudWindow"`, `"titlebar"`, `"menu"`, `"light"`, `"dark"`, `"ultraDark"`. `followsWindow: true` shows the flat inactive look while the window is not key (see the `effect-metrics` topic).
`backdrop(material: "variableBlur", blur: 1, fade: "bottom", edgeSize: 80)` blurs fully and fades to none over the last `edgeSize` points (a bar over scrolling content).

### glass

`glass(radius: 20, tint: "accent@0.3", appearance: "dark", shadow: true, border: true, interactive: true, clip: true)` puts liquid glass behind the view's children.
- `radius: 999` is a capsule. `tint` replaces the default tint; `appearance` forces `"light"`, `"dark"` or `"chrome"`.
- `interactive: true` springs and stretches the glass toward the pointer while pressed; `ancestorPress: true` lets a larger tappable parent drive it.
- A glass view never clips its children; `clip: true` clips the glass itself.
- `look: "baked"` draws a static bitmap instead of live glass, for many small shapes (pills, badges).
- The host draws the glass; without one (in tests and shots) it is drawn in software.

### glassGroup

`glassGroup(spacing: 0)` hosts the `.glass` views inside one shared glass container, one backdrop pass for all of them. `spacing: 0` keeps the shapes separate; a positive spacing lets nearby shapes blend and merge. Members must be free of clipping, masks, transforms and opacity between them and the group (the `hosting` topic has the full rules).

## Emitters and replicas

### particles

`particles(birthRate:, lifetime:, velocity:, direction: -90, emissionRange:, scale:, alphaSpeed:, color:, image:, size: 8, x: 0.5, y: 0.5, shape: "point" | "line" | "rectangle" | "circle", cells: [[…], …])` emits particles from the view (angles in degrees, `x`/`y` as fractions of the frame, no `image` = a soft dot);
`cells` gives several particle kinds. The other `CAEmitterCell` names (`lifetimeRange`, `velocityRange`, `spin`, `spinRange`, `scaleRange`, `scaleSpeed`, `alphaRange`, `xAcceleration`, `yAcceleration`, `colorRange`, `width`, `height`, `mode`, `renderMode`) are accepted too.
`particles(style: "spoiler", revealed: r)` is hidden-media dust that fades out when `revealed`. Untrusted documents keep at most 300 live particles.

### replicate

`replicate(count:, x:, y:, rotation:, scale:, delay:, opacity:)` repeats the view's content `count` times, each copy moved, rotated and scaled from the previous one; `delay` offsets each copy's animations (spinners, waves).
