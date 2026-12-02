# Architecture

How the engine is put together: the pipeline from source to layers, the modules, the host profile, the value model, and what a host provides when it embeds a `LoomView` (context, theme, images, native controls, navigation). It also covers scrolling, sticky headers, swipe actions, list animations and the runtime limits. Read it before embedding Loom in an app or changing engine behaviour; the language itself starts at [start.md](../Sources/LoomCompiler/Docs/start.md), and the Swift side of a host is detailed in the [hosting](../Sources/LoomCompiler/Docs/hosting.md) topic.

## Pipeline

```
source.loom ──LoomCompiler──▶ Document ──encoded()──▶ .loomb bytes
                                  ▲                          │
                                  └──── Document(data:) ◀────┘  (bounded, validated)
Document ──LoomRuntime──▶ Element tree ──LayoutEngine──▶ frames ──Renderer──▶ CALayers
              ▲ state slots, actions                                   (LoomView hosts)
```

- **Compile.** `LoomCompiler.compile(source, prelude:, libraries:, trust:)` parses the language, inlines components, resolves module imports and checks every library call against the document's trust. The result is a `Document`: a tree of nodes with props, an expression table and action bytecode. Literal properties are folded directly. Dynamic properties reuse the emitted instructions when fold analysis found a runtime dependency before evaluation and produced no new helper expressions.
- **Encode and decode.** `document.encoded()` writes the compact binary `.loomb`; `Document(data:limits:)` reads it back and validates every index, jump target, depth and size against `DecodeLimits`. The binary holds no native code, only data the runtime interprets.
- **Run.** `LoomRuntime` holds the state slots, evaluates expressions with dependency tracking, runs actions and handlers, and builds the `Element` tree, including lazy rows.
- **Lay out and render.** `LayoutEngine` computes frames; `Renderer` maps elements to Core Animation layers. `LoomView` (an `NSView`) hosts the result and owns input, scrolling, native controls and accessibility.

## Modules

| Module | Role |
|---|---|
| `LoomCore` | Values, bytecode, the binary codec and its limits, the reactive runtime, layout. No AppKit. |
| `LoomCompiler` | Lexer, parser and code generator; library declarations and profiles; the embedded docs (`Sources/LoomCompiler/Docs`). |
| `LoomUI` | `LoomView`, the renderer, the CoreText text system, themes, images, native controls, accessibility, `LoomNavigationView` and `LoomSectionView`. |
| `LoomNavigation` | `LoomNavigationController`, a generic stack of screens over `LoomNavigationStage`. |
| `LoomTools` | The editor, the Demo gallery, developer commands and the `loom_*` agent tools. |
| `LoomCommandLine`, `loomc` | The command line ([tools/cli.md](tools/cli.md)). |
| `Loom2D`, `LoomDeformables` | 2D rigid bodies and deformable bodies for `Physics { }` ([physics.md](physics.md), [loom2d.md](loom2d.md)). |
| `Loom3D`, `Loom3DPhysics`, `LoomGLTF`, `LoomModelPayload` | Metal 3D scenes, 3D rigid bodies, glTF import and the model payload ([loom3d.md](loom3d.md), [loom3d-physics.md](loom3d-physics.md), [3d-models.md](3d-models.md)). |
| `LoomGame` | Fixed-step clock, game camera and the other game primitives ([game-core.md](game-core.md)). |
| `LoomAudio`, `LoomAudioPayload` | Sound effects, music, positional sound and the audio payload ([audio.md](audio.md)). |
| `LoomAssetServer`, `LoomCMSVerifierServer`, `LoomServiceSandbox`, `LoomAssetClient`, `LoomAssetWire`, `LoomPayloadTransport` | Parsing of plugin archives, metadata, stored values and signatures in a sandboxed helper process, the app-side client and the wire formats between them ([security.md](security.md)). |

Nothing in `LoomCore` or `LoomUI` depends on the physics, 3D or audio modules (`LoomCore` uses only the game data types of `LoomGame`, such as pixel art and tilemaps); they register themselves with the runtime when a host installs them (for example `Loom2D.install()`).

## Host profile

`LoomHostProfile` is everything host-specific the compiler and the tools need, installed once at startup as `LoomHostProfile.current`:

- `name`, the `prelude` (the host's components, as Loom source), `preludeDocs` and `libraries()` (every library the compiler checks calls against: the engine's and the host's);
- `docs`: extra documentation topics by name, such as a host's UI guidelines. `loomc docs`, `loom docs` and the `loom_docs` agent tool list them after the engine's topics, serve `<topic> <heading>` sections and include them in `search`; `export-profile` writes them to `docs/<topic>.md`;
- `tooling` (`LoomHostTooling`): where the developer tools find the host's sources and strings in a checkout (`sourceDirectories`, `localizationDirectory`, `stringsPath`, `themeOverridePath`, `hostSourceDirectories`), the editor's assistant tooltip and the library the Demo gallery's message finder reads.

`LoomHostProfile.engine` is the default: no prelude, only engine libraries, and tooling that names no host. `loomc` runs it unless a host wraps `loomc` with its own profile or passes `--profile <dir>`; `loomc export-profile <dir>` and `LoomHostProfileFile` write and read a profile as data, and `profile.with(tooling:)` keeps a loaded profile's tooling separate from its prelude and libraries.

## Embedding a view

```swift
import LoomCompiler
import LoomCore
import LoomUI

let source = """
state count = 0
VStack(spacing: 8) {
    Text("\\(count)").font(.title).id("value")
    Button("Add") { count += 1 }.id("add")
}.padding(16).background(.surface)
"""
let document = try LoomCompiler.compile(source, trust: .user)
let view = LoomView(document: document, theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 200), trust: .user)
view.onEmit = { name, args in print(name, args) }
view.runtime.set("count", .int(5))
```

- State slots are the document's contract with its host: the host sets them through `view.runtime.set(_:_:)` and reads events from `emit(...)` through `onEmit`. The view redraws on the next main-queue turn; `updateNow()` applies pending changes at once (tests).
- `LoomView`'s `trust` defaults to `.untrusted`. Pass the same trust you compiled at.
- A host that runs third-party documents compiles them out of process and never accepts bytecode from outside its bundle or its own compiler; see [security.md](security.md) and the [Devkit](../Devkit/README.md#hosting-documents).

## Values and records

A `Value` is plain data: nil, bool, int, double, string, list or record. A record is a `LoomRecord`: a `LoomShape` (the sorted key list, interned process-wide with a numeric id) and the values in key order.

- Field reads go through a per-instruction inline cache of (shape id, index), so reading `item.title` across a list of rows of one shape is an index after the first row.
- `["a": x, "b": y]` literals compile with their shape resolved at decode time, so building a record is one array.
- Hosts that return many rows should build them with a pre-registered `LoomShape.builder([...])` and `make(values)` in the declared order; declaring the keys sorted makes `make` zero-copy. `Value.record([String: Value])` is the convenient initializer for small or one-off results.
- `LoomRecord` keeps a dictionary-like API (`r["k"]`, `keys`, `count`, iteration, `merging`, `dictionary`). Equality compares shapes and values.
- `Document.meta` is a `LoomRecord` of the document's `meta key = value` lines.

## Context, theme and strings

Documents never read globals. Everything environmental comes from the `LoomUIContext` the host builds once and hands to every view:

- the theme (`LoomTheme`: colour tokens, fonts, `isDark`, an image registry);
- `localize(key)` for `l10n` keys;
- factories for native controls, media, glass and hosted layers;
- optional services such as `copyAttributedText` for rich Copy.

The image registry (`LoomThemeImages`) can prefetch the constant image names of a document (`LoomThemeImages.names(in:)`) on a background queue while the host sets up the screen, so the first layout has every image without main-thread rasterisation.

### Theme switch

- Every `LoomTheme` has an `identity` (a hash of its colours, fonts and `isDark`). Setting the same theme again does nothing.
- With the same fonts, a switch runs one colour pass over the layers that resolved a colour token, inside one `CATransaction` with actions off: no new context, layout, text shaping or render walk. Shaped text keeps its lines and redraws its runs in the new colours; native controls get the new theme in place.
- A font change takes the full path (relayout and render).
- `LoomView.update(theme:)` takes a context whose theme alone changed.

### Copying text

Cmd+C and the text menu's Copy pass the selection to `LoomUIContext.copyAttributedText` when the host sets it: the shaped runs' fonts, strikethrough and underline, and `.link` set to each link's target. Without it, `copyText` gets the plain string.

## Images

- **Image sources.** A `LoomImageSource` (`LoomView(..., images:)`) serves images that load asynchronously. `Image(name)` asks the source first; the source claims the names it owns (`handles`, for example `avatar:<id>`), other names go to the theme registry. `loadImage` may deliver at once from a cache (the image is in the first frame) and again later (a photo after a placeholder; `animated` cross-fades for 0.2 s). A request is cancelled when the layer is recycled or the name changes, and late deliveries for an old request are dropped. A theme switch keeps each image until its replacement arrives.
- **Changing registry images.** `LoomImageNames.watch(name)` / `unwatch(name)` mark names whose registry image can change. `invalidate(names)` (any thread) reconfigures only the live layers that show those names, in one transaction, with no render pass or layout; `forget(names)` only drops cache entries. A watched image keeps its row out of list flattening.
- **Image pipeline.** `LoomImagePipeline` is an image source with per-prefix loaders: `pipeline.register("photo:") { name, size, scale, deliver in …; return cancel }`. A loader delivers decoded images in stages (`deliver(thumbnail, false)`, then `deliver(full, true)`) from any thread, and `LoomImagePipeline.background { }` runs work on the pipeline's worker threads. The element's `contentMode`, `cornerRadius` and `blur` reach the loader as `LoomImageOptions` and are drawn into the bitmap off the main thread; a baking loader (`register(_:baking:)`) draws them itself. One load per name, size, scale and options is shared by every element; loads start on the next run-loop turn and are cancelled when their last element goes away. Deliveries reach the main thread in batches, one transaction per batch.
- In a flattened list row, source images are separate layers on top of the row's bitmap.
- **Zooming into a viewer.** `LoomView.interactionView(id:)` returns a proxy view over an element (with `copy()` as its snapshot) and `setInteractionHidden(_:id:)` hides the element while a viewer is open.

## Native controls

`LoomUIContext.nativeControls` names node kinds the host renders with its own AppKit views, and `makeNativeControl` creates them. Loom keeps the element's frame in its layout and places the native view over it, updates the view from the element, and routes value changes to the binding or the nearest `onTap`.

- **Text fields.** `measureNativeControl` measures a field (a growing field is as tall as its text; `TextField(…).lineLimit(n)` grows up to n lines, also in Loom's own field when the host maps no `.textField`), `frame(for:)` places a control inside its element, and `LoomNativeTextInput` gives `LoomView` the responder, `shake()` and Return (`onSubmit`). With `previewNativeControl`, a field shows a host-drawn bitmap until it is first focused, and the real view is created then and kept. `LoomView.focusField(id:)` puts the caret in a field, `shake(id:)` signals failed validation, and `hasTextInput` answers without creating fields.
- **Hosted layers.** `LoomView(…, layers:)` (or `hostedLayers`) makes a host layer (`LoomHostedLayer`) for a `Media` element inside Loom's layer tree; `hostedLayerFilter` decides which elements are offered to it.
- **Natives that follow scrolling.** Native views inside a vertical scroll (switches, sliders, fields, media) live in one container per scroll at content coordinates. The container is clipped to the scroll's frame, its document view takes the content layer's position and size whenever `ScrollLayer.apply` sets them (in the same transaction), and it carries the content's animations: the glide, springs and blends. So natives move with their rows in every frame of a drag, wheel step, glide, rubber band, programmatic scroll or anchoring shift, with no per-frame main-thread work during a glide, and a scroll step moves one view instead of every hosted view. `hostedViewsFollowScroll` is on by default; a host that turns it off places natives in the view itself from the model offset, where they don't follow a glide and aren't clipped by the scroll. `mediaFollowsScroll` also renders media without layers. `retainsFollowedMedia` hides leaving media in place for hosts that pool their views. `renderMargins` sets how far beyond the viewport rows are created and kept.
- **Loom content above natives.** Native views draw over the `LoomView`'s layers. A subtree marked `aboveNatives()` renders into a raised layer-backed subview kept above them; hit testing returns the `LoomView` only over that subtree's painted elements, so natives below keep their clicks. `aboveNativesInScrolls` extends this to a subtree inside one vertical `ScrollView`.
- **Host-owned frames.** A control conforming to `LoomHostFramedControl` keeps the frame its host gives it and receives `slotChanged(_:)` with the element's rect instead.
- **Click pass-through.** With `passesThroughUnpainted`, a click on the `LoomView` that hits no painted or interactive element returns nil from `hitTest`, so the view below gets it. `takesClick(at:)` is the same test for hosts. A view marked `hitThrough()` and its subtree take no clicks in this test or in the `aboveNatives()` hit test.
- **Pausing loops.** `pausesWhenInactive` freezes endless animations (repeating keyframes, spinners) while the window is not key and resumes them where they stopped.

## Scrolling

Every `ScrollView` scrolls on layers; there is no `NSScrollView` behind a Loom scroll.

- **Overscroll is a real offset.** A trackpad drag past an edge sets the offset below 0 or past the maximum, so scroll observers, `.loadMore`, anchoring and hosted views all see the stretch. Release springs back critically damped. `.elastic("top"|"bottom"|"none")` limits the edges per scroll, and `scrollElasticity = .none` turns it off for the view.
- **Input.** Steady wheel deltas are coalesced and applied once per display frame; began, ended and momentum events apply at once. Line scrolls move 24 pt per line. Page Up/Down, Home/End and Space/Shift-Space page the first scroll when nothing is focused. With `routesKeys` on, a key goes first to the focused control, then to a focused text field, then to the document's `on key(name, modifiers)` (arrows, Escape, Page Up/Down, Home/End, Return, Delete, Forward Delete and Space, with modifiers; the `input` topic).
- **Scroller.** An overlay scroller, hidden at rest, that takes knob drags, track paging and option-click jumps; `LoomView.scrollerInsets` insets its track.
- **Programmatic scrolls.** `scroll(_:toOffset:animated:)` without a timing function runs a critically damped spring that settles within the duration. `LoomView.autoscroll(_:with:)` scrolls toward a drag that leaves the scroll. A document scrolls with `scroll.to(id, anchor)` and `scroll.toOffset(id, offset)` (`import scroll`), which run after the action's changes are laid out and realise a lazy row first.
- **Observing.** `addLiveScrollObserver` reports a gesture's start and end; `visualScrollOffset(of:)` gives the presented offset. A document reads the offset with `ScrollView(offset: $y)`, and a view's size and top-left in the root (`width`, `height`, `rootX`, `rootY`; on a scroll also its offsets and content size) with `.geometry($g)`, written in the same update as the scroll or layout.
- **Accessibility.** A scroll whose content overflows is an `AXScrollArea` with its visible children.
- `shouldScroll` lets the host drop events (for example during a live swipe).
- **Momentum on the render server, with NSScrollView's physics.** Trackpad scrolling uses ports of the classes a real `NSScrollView` uses, checked bit for bit against vectors recorded from them: the stretch under the finger is `ScrollRubberBandModel` (its rubber band filter, 0.075, in whole points), the release velocity is `ScrollGestureVelocityModel` (its scroll wheel monitor), and when the finger lifts the whole glide is planned at once in `LoomScrollMomentum` (its default momentum: a quartic to a whole-point destination and, at an edge, its bounce, which also snaps back a stretched release).
  The plan is a discrete `CAKeyframeAnimation`, one value per display frame, on the scroll's content layer, its pinned headers and its native views' container, issued a short window ahead (`glideLookahead`, 0.25 s, ramped in over the first frames) and reissued as the window runs out, so the render server moves the content and a busy main thread doesn't stutter it.
  Each display frame the main thread only writes the matching model offset, so scroll observers, `.loadMore`, anchoring and lazy rows (realised ahead of the window) see the real position.
  Content that changes above the viewport rebases the plan without a jump.
  A new trackpad touch or wheel event, or a programmatic scroll, stops the glide at the presented position, and the system's momentum end freezes it as `NSScrollView` does; a stretched edge then snaps back or follows the finger. There is one glide engine (`LayerScrollGlide.swift`); the system's momentum events are not followed. `LOOM_MOMENTUM_LOG=1` logs the momentum events.
- Dragging and wheel steps run on the main thread; only the momentum after release runs on the render server.

How lists keep what the user sees in place is in [list-stability.md](list-stability.md).

## Navigation, sections and pages

Every screen is its own document with its own runtime and responder, so navigation moves whole views:

- **`LoomNavigationView`** is a push/pop stack. Each page is the screen, a backdrop and a rounded clip; one spring on `position` moves the pages and the backdrop fades on the same spring. Swipe back starts from a horizontal trackpad swipe in the back direction (`scrollInverted` is set by the host from the system preference; `shouldBeginSwipe` can veto it) and pops past a quarter of the width. Hosts that receive events another way call `handleSwipeEvent(_:)` or drive `beginInteractivePop` / `updateInteractivePop(delta:)` / `endInteractivePop(commit:)`. `setHeader(_:slot:height:realHeight:animated:)` stacks header views above every page.
- **`LoomSectionView`** pages between sibling screens. A drag locks to horizontal on its first delta and switches when faster than 180 pt/s or past 0.35 of the width.
- **`Pager(selection:) { pages }`** is the same paging inside one document, for pages that share a runtime. Only the selected page and the page being dragged to or from are rendered; other pages keep their elements and scroll offsets. Nothing runs at rest.

## Sticky headers

`.sticky(cond)` on the top element of a lazy `for`'s row makes it a section header that pins at the top of the scroll view, pushed up by the next header; `.sticky("fixed")` pins without being pushed.

- The runtime keeps the sorted indexes of sticky rows without realising rows, evaluating the row template's top-level `sticky` props per item; only an edited range is re-evaluated on incremental updates. Keep the condition to the item's own fields.
- The real row is moved to its pinned place (no copy), drawn above other rows, and hit-tested first. The pinned row is realised even when its natural place is far above the viewport.
- Cost: one binary search and one row re-walk per scroll event; nothing per frame or at rest.
- Sticky headers are vertical only.

## Horizontal lists

`List(.horizontal)` is the lazy list along x inside a `ScrollView(.horizontal)`. Realisation, prefetch, incremental edits and animations are shared with vertical lists; sticky headers are vertical only.

## Swipe actions

`.reveal(leading:, trailing:) { … }` (with `onReveal`) adds swipe actions to a row. A horizontal trackpad swipe that begins over the row starts a session that slides the row and reveals its buttons, with springs, rubber banding, an armed state past the threshold and a fill on a full swipe. The motion is simulated on the main thread and handed to Core Animation as keyframes, so nothing runs while the row settles. Starting a swipe on another row closes the open one. The buttons are drawn above the row's parent, so a row may paint its own opaque background; only the optional `surface:` highlight is drawn under the row, so a row that uses `surface:` must not paint an opaque background.

## List update animations

An update that changes a `for`'s rows is structural and animates with the host's structural animation (`meta structuralAnimation`, 0.2 s by default; 0 applies updates at once):

- existing rows move and resize on ease-out (or on the `LoomCurve` a host passes to `LoomRuntime.animateNextFlush(_:curve:)` for that flush); a flattened row that only moved keeps its bitmap, pinned to its top edge;
- inserted rows fade in; removed rows fade out while the gap closes; moves slide;
- rows that enter because of a scroll, and a list's first population, don't fade.

The cost scales with the change, not the list: the old and new items are compared from both ends, only the edited range is keyed, and row offsets after it move by one vectorised add. Anything unexpected (a key that reads the index or state, several distant edits) falls back to a full keyed diff. Rows that slide entirely outside the viewport move without animation.

### Resources owned by a realised lazy row

An app-trusted host can call `LoomView.bindLazyRowResources(to:prepare:retire:)` on the main thread with a lazy `for` element before any of its rows are realised. The `for`'s key must depend only on the raw item and constants (no state, outer locals, indexes or calls).

- `prepare` runs synchronously before the realised row's descendants are evaluated, with the row's lifetime and raw item. It must return before rendering, dispatching actions or mutating the view, and must not retain the view.
- A lifetime belongs to one physical row. Updates and moves that keep the row keep its lifetime; a newly realised row gets a fresh one, even when it reuses a removed row's key.
- `retire` runs once on the main thread after the removed row has been detached or frozen for its exit animation.
- When replacing a document, pass the binder to `update(context:document:bindLazyRowResources:)` so it runs on the new runtime before sources start. Set `rowHeightHint` first so a populated list can compute offsets without creating rows.

## Reveal and flash

`LoomView.reveal(id:animated:flash:)`, and `ui.reveal(id)` from a document, scroll an element into view and optionally flash it:

- The element is centred in the viewport minus the bottom inset; a row in the top half, or taller than the viewport, scrolls to the top; the offset is clamped to the content.
- Within one viewport the scroll is a 0.35 s spring; further away the content starts one viewport from the target and eases in over 0.35 s. A user scroll or a new reveal cancels it.
- The flash is a layer in the `focus` colour token whose opacity springs to 0.5 and back. Inside a card it is clipped by the card.
- `ui.reveal` waits for an id that does not exist yet (data arriving later) and retries after each update on the next run-loop turn, then drops it. A scroll, a new reveal or a new document drops it too:

```swift
state focus: String = ""
on appear() { if focus != "" { ui.reveal(focus) } }
```

## Safety and limits

`Document(data:)` validates the magic and version, every index (strings, state, expressions, actions, nodes), jump targets, that the node graph is a tree, depth, and every collection and string size against `DecodeLimits`. The VM has no I/O: actions change state slots, call declared library functions or `emit` an event, and the host decides what an event may do. Images come only from the theme registry, SF Symbols, plain bundle names (no `/`, `..` or `~`) or host image sources.

`LoomRuntimeLimits` (`Sources/LoomCore/Limits.swift`) bounds what a document can make the app do: expression and action steps, string and value sizes, live elements, continuous evaluation time, native views, bitmap sizes and geometry. Hosts read `LoomRuntime.exceeded`. The full table, with the trust levels each limit applies at, is in [security.md](security.md#runtime-limits).

Fuzz targets and how to run them are in [security.md](security.md#fuzzing).

## Rules and pitfalls

- A document never reads globals or the clock directly; everything comes from state slots, the context and declared libraries.
- `.loomb` is a build artifact compiled from source by your own compiler. Never load bytecode from outside the app bundle.
- Compile and render at the same trust; a `LoomView` defaults to `.untrusted`.
- Nothing animates by default: a change animates only under `withAnimation`, a view's own `animation`/`transition`, or the host's structural animation.
- Give every `for` over records a stable `key`; without it rows lose their state and moves don't animate.
- Code that changes layers while a list scrolls should go through `LoomView.performOnScrollFrame(_:)` and pool removed layers ([performance.md](performance.md)).
- Native views always draw above Loom layers unless the Loom subtree is marked `aboveNatives()`.
