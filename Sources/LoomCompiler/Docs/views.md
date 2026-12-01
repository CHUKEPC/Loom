# Views

Every view in one index with the topic that documents it, then text, images, shapes, SVG drawings and hosted content. Read the index to find a view.

[Index](#index) · [Text and images](#text-and-images) · [Shapes and drawings](#shapes-and-drawings) · [Hosted content](#hosted-content)

## Index

Each view takes modifiers (`.padding(12)`, `.background(.card)`) or the same properties as labelled arguments. `loomc docs <View>` prints one entry.

| View | Topic | What it is |
|---|---|---|
| `VStack`, `HStack`, `ZStack` | `layout` | Vertical, horizontal and overlapping stacks |
| `Grid`, `Wrap`, `Group`, `ViewThatFits`, `Spacer`, `Divider` | `layout` | Eager grid, wrapping rows, grouping, the first child that fits, flexible space, a separator line |
| `ScrollView`, `Pager` | `lists` | Scroll container with offset and anchors; swipeable pages |
| `List`, `LazyGrid` | `lists` | Lazy keyed rows and cells |
| `Text`, `Span` | `views`, `text` | Text with interpolation; a styled run inside a `Text` |
| `Image` | `views` | Theme image, SF Symbol or host image key |
| `Rect`, `Circle`, `Path`, `Svg`, `MetalView` | `views` | Shapes, SVG path data, SVG drawings, a Metal fill |
| `Media`, `Particles` | `views` | Content the host draws; a particle emitter |
| `Button`, `Toggle`, `Slider`, `StepSlider`, `Segments`, `Progress`, `Spinner` | `controls` | Buttons, switches and values |
| `TextField`, `SearchField`, `TokenField`, `CodeField`, `TimePicker`, `ColorPicker` | `controls` | Native text input and pickers |
| `RadialProgress`, `InfiniteProgress`, `VoiceBlob`, `Waveform`, `StoryRing`, `FireTimer`, `PieChart`, `Chart`, `ChartPreview`, `ChartLegend` | `specialised` | Product views: progress rings, audio, stories, charts |
| `Physics` | `physics` | 2D rigid and deformable bodies |
| `Scene3D`, `Mesh`, `Light`, `Voxels`, `Terrain`, `Model`, `Panel3D` | `scene3d` | 3D scenes |

## Text and images

### Text

`Text("string \(expr)")`

    Text("Hello, \(name)").font(.headline).color(.secondary).lineLimit(2)

Text with interpolation. Font, colour and line height inherit from containers; fonts, truncation, markdown, spans and counters are in the `text` topic. A `Text` box is as wide as its text and wraps when offered less.

### Span

`Text { Span("a"); Span("b").bold() }`

A styled run inside one `Text` paragraph; not a view of its own (the `text` topic, Spans).

### Image

`Image("name")`

    Image("chevron.right").color(.secondary).frame(width: 12, height: 12)

A theme image, else an SF Symbol tinted with the foreground colour; without a frame it takes the image's own size, and `Image("")` shows nothing. A name the host's image source owns (an avatar, a photo) loads asynchronously; give it a `frame`.
- `contentMode("fit" / "fill" / "center" / "stretch")` places it in its frame; `fill` and `center` clip to the frame. `contentMode("slice T L B R")` stretches a theme image as a nine-slice.
- `crossfade()` (or `crossfade(seconds)`) cross-fades a changed name.
- `checkmark("selectedName").selected(on)` overlays a selection checkmark that pops in and out.

## Shapes and drawings

### Rect, Circle

`Rect()`, `Circle()`

Also written `Rectangle`.

Shapes. `.fill`/`.background` colours them, `.cornerRadius` rounds a `Rect`, `.border` strokes them. A full-size `Rect().fill(.overlay)` is a scrim; two `Rect`s in a `ZStack(alignment: .leading)` are a progress bar.

### Path

`Path("M0 0 L10 0 L5 8 Z")`

SVG path data (`M L H V C Q Z`, absolute or relative) scaled to fit its frame, keeping its aspect ratio; filled with `.fill`/`.foreground`, stroked with `.border(color, width)`, partly drawn with `stroke(start:end:)`.
Give it a `.frame`. Each path is fitted by its own bounding box, so paths that must line up (a chart line and its area) need the same box: start both with `M0 0 L0 0` and end with `M<w> <h>`.

### Svg

`Svg("icon.svg")`, `Svg("""<svg viewBox="0 0 24 24">…</svg>""")`

A vector drawing compiled from SVG when the document compiles: inline text starting with `<`, or a file next to the `.loom` source (relative, no `..`). Its size is the SVG's `width`/`height`, else its `viewBox`; a frame with only a width or a height keeps the aspect ratio. `.color(.token)` is SVG `currentColor`, so icons follow the theme; `tint(.token)` recolours the whole drawing.
Paths, basic shapes, groups, `use`, transforms, gradients and clip paths are drawn; scripts, external references, `text`, filters, masks and animations are ignored with a warning. The full list and the limits are in the `metrics` topic, SVG support.

### MetalView

`MetalView("aurora", "accent", "pink", animated: true)`

A rectangle whose pixels a Metal fill function generates (arguments as in `.shader`). Built-ins: `aurora(colorA, colorB, colorC, speed)`, `gradient(colorA, colorB, angle)`. Give it a `.frame`.

## Hosted content

### Media

`Media("kind:id").frame(width: 120, height: 120)`

Content the host draws: the host's media factory turns the name into a native view (an animation, a sticker, a video); the name's format is the host's. Without a host, or for a name the host doesn't know, the box stays empty and shots draw nothing.
The name can follow state (`Media(playing ? "\(id):play" : "\(id):still")`), and the view updates in place. The size comes from `.frame`. A hosted view is native: it paints above Loom's layers, like a text field (the `overlays` topic, rule 5). How hosted views follow animations and clipping: the `hosting` topic.

### Particles

`Particles("fire.sks")`, `Particles(birthRate: 30, …)`

A particle emitter filling its frame; the arguments are those of `particles(…)` (the `surface` topic). Give it a `.frame`.
