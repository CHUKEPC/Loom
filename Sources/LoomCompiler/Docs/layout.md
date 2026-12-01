# Layout

How views get their size and place: stacks and other containers, padding, margins, frames, growing to fill, alignment, the root view, `geometry` and responsive layouts, `offset` and drawing order. Read it when a view is the wrong size or in the wrong place.

[Rules](#rules) · [Containers](#containers) · [Size](#size) · [Alignment and distribution](#alignment-and-distribution) · [Responsive layouts](#responsive-layouts) · [Position and drawing order](#position-and-drawing-order)

## Rules

1. A stack proposes its size to its children, gives fixed children their size first, then shares the rest among flexible ones (`Spacer`, `grow`, `fillWidth`, `fillHeight`).
2. A view without a frame is as big as its content: text as wide as its text, a stack as big as its children plus padding.
3. `padding` is inside the view (its background covers it); `margin` is outside (nothing of the view draws there).
4. `frame(width:height:)` fixes a size; `fillWidth()` / `fillHeight()` take all the space offered; `grow()` takes the space the siblings leave in a stack.
5. The root view is laid out in the viewport: the host's view, or the mock's `width` × `height` (400 × 700 pt by default) in tests and shots.
6. A root view shorter than the viewport is centred vertically. End the root `VStack` with `Spacer()`, or make the root a `ScrollView`.
7. A `ZStack` is as big as its largest child; children are placed by its alignment. A child with `fillWidth()` / `fillHeight()` takes the stack's whole size.
8. `offset`, `scale` and `rotation` move a view after layout: siblings don't move, and taps follow the view where it is drawn.
9. Later siblings draw above earlier ones; `zIndex` changes that without changing layout.
10. `.geometry($size)` writes a view's size into a slot, so the layout can depend on the space it gets.
11. Keep geometry on whole points (`12`, not `12.5`), so nothing blurs at 1×.

```loom
VStack(spacing: 0) {
    Text("Header").font(.headline).padding(16)
    ScrollView { VStack(spacing: 8) { Text("Row") } }.grow()
    Text("Footer").padding(16)
}
```

## Containers

### VStack, HStack, ZStack

`VStack(spacing, alignment: .leading/.center/.trailing)` · `HStack(spacing, alignment: .top/.center/.bottom/.firstBaseline)` · `ZStack(alignment: .topLeading/…)`

    HStack(spacing: 12) { Image("bell").frame(width: 20, height: 20); Text("Alerts"); Spacer(); Toggle(isOn: $on) }

Stacks. The first positional argument is the spacing. `ZStack` overlays its children in document order.

### Grid

`Grid(columns)`

An eager grid with N equal columns (`columns(n)`): every cell is built. For long or keyed grids use `LazyGrid` (the `lists` topic).

### Wrap

`Wrap(spacing)`

Also written `Flow`.

Lays children in rows, wrapping when a row is full: tags, chips.

### Group

`Group { … }`

Groups children without a layer or layout of its own.

### ViewThatFits

`ViewThatFits { HStack { … }; VStack { … } }`

Lays out the first child whose width fits the proposed width, otherwise the last; only that child is rendered.
- Give children a `frame(minWidth:)` to say what "fits" means; "fits" allows 0.5 pt. The chosen child takes the full width only with `maxWidth: "infinity"`.
- The other alternatives do not exist: they are not drawn or hit, and tests do not see them. Ids may repeat across alternatives, but distinct ids make tests clearer.
- A `ScrollView` can be an alternative or contain one: `.grow()` it in a `VStack` and the chosen one fills the space left and stays lazy.

### Spacer

`Spacer()`

Flexible space inside stacks; it never weighs less than `grow(1)`.

### Divider

`Divider()`

A one-pixel separator line in the `separator` colour.

## Size

### padding

`padding(n)` or `padding(h:v:top:bottom:leading:trailing:)` (aliases `horizontal`, `vertical`, `left`, `right`, `all`; single properties `paddingH`, `paddingV`, `paddingTop`, `paddingBottom`, `paddingLeading`, `paddingTrailing`).

Space inside the view. On a view with a fixed `frame(width:)` or `frame(height:)` it is inside that frame, whatever the order: the view keeps the frame's size and its content shrinks. The compiler warns on `.frame(...)` followed by `.padding(...)` on the fixed axis; use `margin` for space outside.

### margin

`margin(n)` or `margin(h:v:top:bottom:leading:trailing:)` (single properties `marginH`, `marginV`, `marginTop`, `marginBottom`, `marginLeading`, `marginTrailing`).

Space outside the view, like a CSS margin that never collapses. The measured size includes it; the frame, background, border and hit area do not. Negative margins pull the view outward.

### frame

`frame(width:height:minWidth:maxWidth:minHeight:maxHeight:)`, or the single properties `width`, `height`, `minWidth`, `maxWidth`, `minHeight`, `maxHeight`.

`"infinity"` means fill. A percentage, `frame(width: "50%")` or `"\(p)%"`, is relative to the size the parent proposes. Percent heights need a parent with a known height; inside a scroll view they are ignored.

### fillWidth, fillHeight, grow

`fillWidth()`, `fillHeight()`, `grow()`, `grow(n)`

    HStack(spacing: 0) { Rect().fill(.accent).grow(0.25); Rect().fill(.card).grow(0.75) }.frame(height: 8)

`fillWidth()` and `fillHeight()` set the maximum to infinity. `grow(n)` takes the free space in a stack, weighted by real numbers: `grow(0.25)` and `grow(0.75)` split 400 pt into 100 and 300.
- Inside a `ScrollView`, a direct child with `fillHeight()` is at least as tall as the viewport below its top; inside a horizontal one it takes the strip's height.
- A `ZStack` child with `fillWidth()` / `fillHeight()` takes the stack's whole width or height, also when the stack is sized by its other children.

### aspect

`aspect(ratio)` fixes width ÷ height. The height comes from the width when the view has an explicit width (`frame(width:)`, also a percentage) or no content height; otherwise the content's height wins. A square tile in a grid cell is `frame(width: "100%").aspect(1)`.

### priority

`priority(n)`: an `HStack` child with a higher priority gets its ideal width before lower-priority siblings share the rest.

### hidden

`hidden(cond)` removes the view from layout while `cond` is true; use `if` to remove it from the tree.

## Alignment and distribution

### align

`align(.leading)` (`alignment`) for a stack's cross axis. `HStack(alignment: .firstBaseline)` lines up the first text baseline of every child; a view without text uses its bottom edge.

### alignSelf

`alignSelf(.trailing)` on a stack or `ZStack` child overrides the parent's alignment for that child: `VStack(alignment: .leading) { Text(message); Text(time).alignSelf(.trailing) }` keeps a bubble as wide as its widest text with the time at the trailing edge.

### justify

`justify(.start/.center/.end/.spaceBetween)` distributes children along a stack's main axis.

### spacing

`spacing(n)` between stack children; the first positional argument of a stack.

### pixelCenter, ceilShares

`pixelCenter()` on a stack centres on device pixels instead of whole points; `ceilShares()` gives every flexible child the rounded-up share of the free space. Both are for matching another renderer pixel for pixel (the `metrics` topic).

## Responsive layouts

### geometry

`.geometry($size)` writes the view's laid-out size into a slot as `["width": w, "height": h, "rootX": x, "rootY": y]` (a `ScrollView` adds its offsets and content size, the `lists` topic). `rootX`, `rootY` are its top-left in the root as laid out; scrolling does not change them.

```loom
state size = ["width": 0, "height": 0]
state selected = 0
state items = [["id": 1, "title": "One"], ["id": 2, "title": "Two"]]
component ListPane() { VStack { for it in slice(items, 0, 50) key it.id { Text(it.title).padding(12).fillWidth().onTap { selected = it.id }.id("item-\(it.id)") }; Spacer() } }
component Detail() { VStack { Text("Item \(selected)").font(.title); Spacer() }.padding(16).fillWidth() }
VStack {
    if size.width >= 700 {
        HStack(spacing: 0) { ListPane().frame(width: 280); Rect().fill(.separator).frame(width: 1).fillHeight(); Detail() }
    } else if selected == 0 {
        ListPane()
    } else {
        VStack { Button("Back") { selected = 0 }.id("back"); Detail() }
    }
}.fillWidth().fillHeight().geometry($size)
```

- A two-pane (master and detail, split view) layout: above 700 pt the list and the detail sit side by side; below it the detail replaces the list and Back returns. A test picks the width with a mock scenario (`"wide": {"width": 900}`) and `scenario("wide")`.
- The value is written after layout; when it changes the layout, the view lays out again in the same update, so the first frame already shows the adapted layout. A size that flips back within a quarter of a second is not written again.
- Give the slot a starting value and put `.geometry` on a view whose size does not depend on what the slot changes: the root, a `.fillWidth()` container, a `ScrollView`.
- `ViewThatFits` picks among fixed alternatives without a slot; `.geometry` keeps one view tree and one set of ids for every width (columns of a grid: the `recipes` topic, Media grid).

## Position and drawing order

### offset, offsetX, offsetY

`offset(x:y:)`, or `offsetX`/`offsetY`

A visual shift that does not affect layout. Taps, hover, menus, drags, tooltips and accessibility frames are where the view is drawn, also outside its parent's frame, unless an ancestor clips (`clip()`) or scrolls. `scale`, `rotation`, `rotation3D` and `transform` map hits the same way.

### zIndex

`zIndex(n)` draws the view above (positive) or below (negative) its siblings without changing layout: a lifted row, `.scale(1.035).shadow(…).zIndex(lifting ? 1 : 0)`, or a container whose drop-down must cover the views after it (the `overlays` topic).
