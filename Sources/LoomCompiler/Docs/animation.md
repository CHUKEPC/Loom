# Animation

How changes animate: the model, curves and timing, enter and exit transitions, lists, size and content changes, shared elements, colour, transforms, keyframe timelines, motion driven by a gesture or the scroll position, Reduce motion and limits, and what tests see. Read it before you animate anything.

[Model](#model) · [Curves and timing](#curves-and-timing) · [Enter and exit](#enter-and-exit) · [Lists and structure](#lists-and-structure) · [Size changes](#size-changes) · [Content changes](#content-changes) · [Shared elements](#shared-elements) ·
[Colour](#colour) · [Transforms](#transforms) · [Timelines](#timelines) · [Gesture- and scroll-driven motion](#gesture--and-scroll-driven-motion) · [Reduce motion, limits and cost](#reduce-motion-limits-and-cost) · [Testing](#testing)

## Model

1. Nothing animates implicitly. A change outside the three sources below lands at once: a resize, a value from a source, a row reused for another item.
2. **An animated update:** `withAnimation(0.3) { … }` in an action animates every change the block makes, on every view that shows it.
3. **A view's animation:** `.animation(…)` on a view animates every change of that view, also changes the host makes. It wins over the update's curve for that view.
4. **Enter and exit:** `.transition(…)` on a view inside an `if` or a keyed `for` animates its appearance and removal. It plays when the update is animated or the view has its own `.animation`; otherwise the view appears at once.
5. Frame, position, size, opacity, transforms, colours, corner radius, border, shadow and blur animate. A change of text needs `contentTransition`; a change of structure needs a `transition`; a timeline needs `keyframes`.
6. Animations start from what is on screen, so an interrupted change stays continuous.
7. Everything runs in Core Animation on the render server; a running animation costs no main-thread work.
8. Tests see end states only.
9. Exact timings of the named transitions, content transitions and keyframe tracks are in the `effect-metrics` topic.

| To animate | Write |
|---|---|
| One state change, everywhere it shows | `withAnimation(0.3) { x = … }` |
| Every change of one view | `.animation(duration: 0.3, curve: "easeOut")` on the view |
| A view appearing or leaving | `.transition(.fade)` and an animated update |
| Rows inserted, removed or moved | the change in `withAnimation`, `.transition` on the row |
| A section that opens and closes | `.clip()` and `.animation` on the container, `.transition` on the children |
| A `Text` changing its string | `.contentTransition("textMorph")` or `"push"` on the `Text` |
| Children swapped in a container | `.contentTransition("fade")` on the container |
| A view moving between two places | `matchedGeometry("id")` on both |
| Colour only | `.colorAnimation(duration: 0.25)` |
| A pulse, a shake, a sequence | `.keyframes(…)` |

## Curves and timing

### animation

`animation(seconds)` · `animation(.spring)` · `animation(duration: s, curve: "easeOut", delay: d)` · `animation(spring: response, bounce: b)` · `animation(stiffness: k, damping: c, mass: m)`

    Circle().fill(.accent).frame(width: 24, height: 24).offset(x: on ? 120 : 0).animation(duration: 0.3, curve: "easeOut")

- `animation()` is 0.25 s. Named curves: `.spring`, `.bouncy`, `.smooth`, `.snappy`, `.interactive`, `.easeIn`, `.easeOut`, `.easeInOut`, `.linear`.
- Springs take either `spring: response, bounce:` or the physical `stiffness:, damping:, mass:`. `springDuration: s, duration: d` plays `s` seconds of the spring in `d`; a playback duration of 0 disables the animation for that update.
- `cubicBezier(x1, y1, x2, y2)` is a custom curve wherever a curve name goes (`curve: cubicBezier(0.3, 1.4, 0.6, 1)` overshoots); `"cubic-bezier(…)"` works too.
- `delay` counts from the update, so staggered views keep exact spacing. Every argument can be an expression: `.animation(duration: 0.3, delay: i * 0.05)` staggers rows by index.
- A shared component takes the curve as a parameter (`component Box(x, m = nil) { … .animation(m) }`) instead of a fixed duration.

### withAnimation

`withAnimation(duration) { actions }` (`animate`): the changes inside animate with that duration (0.25 s by default), on every view without its own `.animation`. Using both on one view is not needed.

## Enter and exit

### transition

`transition(.fade / .pop / .slide / .bounce / .slideLeading)` · `transition("in|out")`

    if open { Text("Details").padding(12).background(.card).cornerRadius(8).transition(.fade) }

- How a view appears and disappears in `if` and keyed `for` changes. The timing comes from the view's `animation(duration:curve:)`, else the update's; without either the view appears at once.
- `"in|out"` names the two sides: appear `grow`, `springGrow`, `softGrow`, `fade`; exit `shrink`, `springShrink`, `softShrink`, `fade`. Either side may be empty (`"|shrink"`: exit only).
- Suffixes on a side: `/0.2` its own duration, `@0.5` its start or end scale, `+blur6` a blur, `+x20` a slide along x on exit: `"grow@0.9|shrink@0.9"`, `"fade|shrink@0.01+x20"`.
- `/0.25/easeOut` after a side's duration gives that side its own curve (`linear`, `easeIn`, `easeOut`, `easeInOut`, `spring`), so the two sides can differ while the view's `animation(duration:curve:)` covers both: `"fade/0.25/easeOut|fade/0.25/spring"` fades in easeOut and out on the soft spring. A side without a curve keeps today's timing.
- `slideRight`, `slideLeft`, `slideBottom` and `slideTop` (also `slideRightFade` and so on) on either side slide the view from or to that edge without a fade; `@distance` sets the travel in points (the view's own width or height by default) and `/0.4/spring` plays the soft spring: `"slideRight/0.4/spring|slideRight/0.4/spring"`. Hosted `Media` slides with its owner the same way.
- A `.fade` view with its own `animation(duration:curve:)` fades with that timing also in an update without `withAnimation`.
- The same `animation` moves the kept siblings to their new places.

## Lists and structure

Inserted, removed and moved rows of a keyed `for` (in a `List`, `LazyGrid` or stack) animate when the change is made inside `withAnimation` and the row has a `.transition`; the other rows slide to their new places. `"grow@0.9|shrink@0.9"` grows a new row from 0.9 scale and shrinks a removed one to 0.9 while it fades ([Enter and exit](#enter-and-exit)).

```loom
state items = [["id": 1, "t": "One"], ["id": 2, "t": "Two"]]
state next = 3
VStack(spacing: 8) {
    Button("Add") { withAnimation(0.25) { items = [["id": next, "t": "Row \(next)"]] + items; next += 1 } }.id("add")
    ScrollView {
        List(spacing: 0) {
            for it in items key it.id {
                Text(it.t).padding(12).fillWidth().background(.card).transition("grow@0.9|shrink@0.9")
                    .onTap { withAnimation(0.25) { items = filter(items, x => x.id != it.id) } }.id("row-\(it.id)")
            }
        }
    }.grow()
}
```

- Rows that appear because the user scrolls never animate.
- `meta structuralAnimation = 0.2` is read by the app's screen host, which then animates structural changes of every update. The engine itself does not read it (the default is no structural animation), so write `withAnimation` and `.transition` for motion that must work everywhere.
- A row without a stable key is re-created instead of moved (the `lists` topic, for).

## Size changes

**Expand and collapse.** Animate the change, clip the container and give it `.animation`, so its height animates and the new rows fade in:

```loom
state open = false
state lines = [["id": 1, "title": "Keyboard"], ["id": 2, "title": "Cable"]]
VStack(spacing: 0, alignment: .leading) {
    HStack { Text("Items").font(.headline); Spacer(); Image("chevron.right").rotation(open ? 90 : 0).animation(0.25) }
        .padding(12).fillWidth().onTap { withAnimation(0.25) { open.toggle() } }.id("toggle")
    if open {
        VStack(spacing: 0, alignment: .leading) {
            for line in slice(lines, 0, 50) key line.id { Text(line.title).padding(h: 12, v: 8) }
        }.transition(.fade).id("rows")
    }
}.fillWidth().background(.card).cornerRadius(10).clip().animation(0.25)
```

**A progress fill.** Two `Rect`s; the fill's width is a percentage and its own `.animation` animates every change, also one the host makes:

```loom
state step = 1
VStack(spacing: 12) {
    ZStack(alignment: .leading) {
        Rect().fill(.track).fillWidth().frame(height: 8).cornerRadius(4).id("track")
        Rect().fill(.accent).frame(width: "\((step + 1) * 25)%", height: 8).cornerRadius(4).animation(duration: 0.35, curve: "easeInOut").id("fill")
    }.fillWidth().accessibilityLabel("Progress").accessibilityValue("Step \(step + 1) of 4")
    Button("Next step") { step = min(step + 1, 3) }.id("next")
}.padding(16)
```

A frame change animates like any property: `.frame(height: open ? 200 : 80).animation(.smooth)`.

## Content changes

### contentTransition

`contentTransition("push" | "pushUp" | "fade" | "textMorph")` on a `Text` · `contentTransition("fade" | "pushFromLeft" | "pushFromRight" | "moveInFromTop" | "flip")` on a container

    Button { Text(following ? "Following" : "Follow").contentTransition("textMorph").id("label") }.onTap { following.toggle() }

- On a `Text` it animates a change of the text. `"push"` slides the new text in from the top (`"pushUp"` from the bottom), `"fade"` cross-fades, `"textMorph"` moves every letter the new text keeps to its new place while the others fade. The first text does not animate. `.contentTransition(m ? "textMorph" : "")` animates only some changes.
- Put it on the `Text`: on a title-form `Button("…")` it lands on the button, nothing morphs, and the compiler warns; use `Button { Text(…) }.onTap { … }`.
- On a container it animates a swap of its children (an `if`/`else` branch, a child whose `.id` changes); `"flip"` turns the old children away like a card. The push draws outside the container, so clip a parent: `ZStack { ZStack { page }.contentTransition("pushFromRight") }.clip()`.

## Shared elements

### matchedGeometry

`matchedGeometry("id")` (`matched`): when a view with this id disappears and another with the same id appears in one animated update, the new view moves and resizes from the old one's frame, and the old one goes at once.

```loom
state viewing = 0
state items = [["id": 1, "hue": 20], ["id": 2, "hue": 200]]
func open(id) { withAnimation(0.3) { viewing = id } }
ZStack {
    HStack(spacing: 8) {
        for it in slice(items, 0, 6) key it.id {
            if viewing != it.id { Rect().fill(hsl(it.hue, 45, 62)).frame(width: 80, height: 80).matchedGeometry("media-\(it.id)").onTap { open(it.id) }.id("tile-\(it.id)") }
            else { Rect().fill(.surface).frame(width: 80, height: 80) }
        }
    }
    if viewing != 0 { Rect().fill(hsl(first(items, x => x.id == viewing).hue, 45, 62)).fillWidth().aspect(1).matchedGeometry("media-\(viewing)").onTap { open(0) }.id("viewer") }
}
```

The tile and the full-screen viewer share `"media-\(id)"`, so the photo grows out of its tile and shrinks back when `viewing` changes in `withAnimation`; the tile draws a placeholder while it is open. The `recipes` topic (Media grid) has the whole screen with a grid, keys and tests.

## Colour

### colorAnimation

`colorAnimation(duration: s, curve: "easeOut", delay: d)` gives the fill and border colour a curve of their own, with the same arguments as `animation`: `Rect().animation(.spring).colorAnimation(duration: 0.25)` springs the geometry while the colour cross-fades. Without `animation`, only the colours animate.

## Transforms

### scale, rotation

`scale(s)`, `scale(x: sx, y: sy)` and `rotation(degrees)` transform the view about its `anchor` without changing layout: `Rect().anchor(.leading).scale(x: on ? 1 : 0)` grows from the leading edge. With `.animation` they animate; `offset(x:y:)` moves the view the same way (the `layout` topic). `rotation3D` and `transform` are in the `surface` topic.

## Timelines

### keyframes

`keyframes(opacity: [...], scale: [...], rotation: [...], x: [...], y: [...], times: [...], duration: s, repeat: true | n, autoreverse: true, delay: d, curve: "easeInOut", restart: value, since: t)`

    Image("bell").keyframes(rotation: [0, -15, 15, -10, 0], times: [0, 0.2, 0.5, 0.8, 1], duration: 0.5, restart: shakes).id("bell")

- All tracks of one call share one timeline; `times` are 0…1 key times (evenly spaced without them), `rotation` is in degrees, `x`/`y` translate. When it ends the view shows its own values again, so end on them.
- Tracks: `opacity`, `scale`, `scaleX`, `scaleY`, `rotation`, `x`, `y`, `width`, `height`, `blur`, `shadowOpacity`, `background`, `foreground` (`color`); stroke tracks `strokeStart`, `strokeEnd`, `lineDashPhase`, `lineWidth`; `path` for a path mask or a `Path`; `gradientColors`, `gradientStops`, `startAngle` on a gradient; `reveal: [from, to]` shows a `Text` glyph by glyph.
- `curve` sets one curve for every segment, `curves: [...]` one per segment, `<track>Curve:` one per track (`opacityCurve:`, `strokeEndCurve:`).
- `repeat: true` repeats forever, `repeat: n` n times; `autoreverse` plays back and forth.
- `restart: value` replays the timeline whenever `value` changes: `shakes += 1` in an action shakes the bell again. A changed argument also restarts it, and removing `keyframes` stops it.
- `since: t` anchors the timeline at a media-clock time (from a library), so a row created later joins it in phase.
- Every track takes up to 128 keyframes.

### speed, timeOffset, beginTime

`speed(s)`, `timeOffset(t)` and `beginTime(t)` set the view's animation clock: `speed(0)` freezes it, `timeOffset` moves it, `beginTime` holds its animations for `t` seconds.

### scrub

`scrub(by: progress)` (or `scrub(progress)`) drives the view's `keyframes` from a 0…1 value instead of time: `ScrollView(offset: $y)`, then `.keyframes(…).scrub(by: clamp(y / 200, 0, 1))`.

## Gesture- and scroll-driven motion

State that follows the pointer or the scroll position changes on every event, so it must not animate: write it directly, and settle with `withAnimation` when the gesture ends.

    state pos = 0
    Circle().fill(.accent).frame(width: 44, height: 44).offset(x: pos)
        .onDrag { if ended { withAnimation(0.3) { pos = abs(pos) > 80 ? (pos > 0 ? 160 : -160) : 0 } } else { pos = dx } }

- Updates during an `onDrag` render without animation, even on a view with `.animation`; the release update uses the view's curve.
- A header that collapses as the list scrolls is a function of `ScrollView(offset: $y)` (the `lists` topic); it follows the scroll with no animation.
- A timeline scrubbed by a value: `scrub(by:)` above.

## Reduce motion, limits and cost

### motion.reduced

`motion.reduced()` is a source that is true while the system's Reduce motion setting is on:

    import motion
    state reduce = false from motion.reduced()
    Text(title).contentTransition(reduce ? "fade" : "push")

`textMorph` already cross-fades while Reduce motion is on; other motion follows the document's choice.

### Limits

Untrusted documents: animation and keyframe durations up to 10 s and 100 repeats, at most 300 live particles, 64 replicas, blur and backdrop radius 30. App and user documents have far higher caps.

### Cost

Curves, springs, transitions, keyframes, text morphs and counters run in Core Animation: nothing runs on the main thread while they play and nothing stays allocated after them. A change of state still re-evaluates what reads it, so avoid driving a timeline from a slot that changes every frame; use `keyframes` or `scrub` instead.

## Testing

Tests see end states only. `advance(ms)` moves the test clock for timers and mock replies, not Core Animation, and `element(id).frame` reads the target value at once, so assert where a view ends up (a fill at 75 % of its track), not the motion. `loomc shot` draws the end state too.
