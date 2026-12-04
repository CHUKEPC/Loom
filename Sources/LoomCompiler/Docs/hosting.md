# Hosting

How a host embeds documents: native views over and under Loom's layers, click routing, hosted media that follows animations, host switches on `LoomView`, host text layouts, gradient spaces, hosted glass and glass groups, and the text menu. Read it when you write the Swift side of a host; a document author needs only the reference topics.

[Native views and click routing](#native-views-and-click-routing) · [Hosted media](#hosted-media) · [Host text](#host-text) · [Glass](#glass) · [Other host hooks](#other-host-hooks)

## Native views and click routing

### aboveNatives details

`aboveNatives()` (or `aboveNatives(cond)`) draws the view and its subtree above every native view of the screen (hosted `Media`, text fields, search fields, native scroll hosts). Without it, Loom layers always draw under native views, so a bottom panel over a hosted native block is hidden.
- **How it draws.** The subtree's layers move into one extra layer-backed view that the screen keeps above its native subviews, created only while such a view is shown. Native views inside the subtree move into that view too.
  The nearest `clip()` ancestor still clips it (with its corner radius), and the view goes away when the subtree is removed or hidden (an animated removal fades it out first). Ancestors' opacity, transforms and masks don't apply to it.
- **Text fields.** Native fields inside the subtree move into the raised view with it. A sheet that holds its own fields does not need the modifier; a dialog that must cover a sheet's fields does.
- **Clicks.** Clicks over the subtree's painted parts (anything with a background, border, shadow, effect or `onTap`, and every leaf view) go to the screen; clicks anywhere else, including the subtree's transparent stacks and spacers, reach the native views below.
- **In scrolls.** Inside a `ScrollView` or `List` the modifier is ignored: scrolled content keeps drawing under natives, so put the panel outside the scroll: `ZStack(alignment: .bottom) { ScrollView { … }; SelectPanel().aboveNatives() }`.
  A host whose page scrolls natively (a view with `nativeScrolling` and responsive scrolling, or `mediaFollowsScroll`) can opt in with `LoomView.aboveNativesInScrolls = true`: then an `aboveNatives()` subtree inside one vertical `ScrollView` (not a `List`, a horizontal scroll or a scroll inside another scroll,
  which still ignore it) draws in a raised view inside that scroll's native container, above the scroll's hosted views, and scrolls with the rows: `ScrollView { ZStack(alignment: .topLeading) { Media("avatar").frame(width: 100, height: 100); EditButton().aboveNatives() } … }` keeps Loom buttons and pills over a hosted view in the same page. Clicks follow the same painted rule;
  the nearest `clip()` inside the scroll clips it, and the scroll's viewport clips it like the rows.
- **Document-order lifting over media.** When the screen opts in with `LoomView.liftsContentOverMedia` and `LoomView.mediaFollowsScroll`, document order works without the modifier inside a vertical `ScrollView`: a view declared after a hosted `Media` in the same row (a later sibling of the media or of one of its ancestors,
  below the lazy row) whose frame overlaps the media's frame draws above it, for example a time pill in `ZStack(alignment: .bottomTrailing) { Media(…); TimePill() }`. It draws in its own layer-backed view inside the scroll's media container, above the hosted views and below the host's `mediaScrollOverlay`, at content coordinates. Not lifted: content declared before the media;
  content that doesn't overlap it; siblings up to and including the last later sibling that is or holds a `Media` (only content after the last media at a level is lifted, and that media lifts it too where it overlaps); content under an ancestor in the row with `pressScale`, opacity below 1, scale, rotation or a transform (those would not apply to the lifted copy);
  rows that are a single `Media`. A lifted view moves like the hosted views (snapped, or eased over the update's animation), and its ancestors' opacity, transforms and masks don't apply to it; the nearest `clip()` ancestor inside the scroll still clips it.
  There are two planes only: a `Media` declared after lifted content still draws under it, and a `Media` inside a lifted subtree stays with the scroll's other hosted views. The environment variable `TG_LOOM_SCROLL_MEDIA_ORDER=0` turns document-order lifting off.
- **Click-through.** With `LoomView.passesThroughUnpainted` (opt-in; give the view a clear `backgroundToken`) a click over no painted and no interactive element reaches the view under the `LoomView` (the same painted rule, plus any `onTap`, `onDrag`, `onPress`, `onScroll`, `onMagnify`, `onRotate`, `onDoubleTap`, `onMenu`, drop handler, scroll or list;
  `Media` slots and spacers don't count), so a row-wide document over a native view does not take that view's clicks or context menu. Drag-and-drop destinations are not guaranteed to follow this hit test. A `ScrollView` or `List` keeps every click in its frame, so a scroll-rooted page passes nothing through.

### belowNatives details

`belowNatives()` (or `belowNatives(cond)`) is the mirror of `aboveNatives()`: the view and its subtree draw in a layer plane under every hosted native view, including natives the host sank below the document with a negative `zPosition`.
Use it for a window backdrop or material that must sit under native video views, which an ordinary first child cannot do because it draws over them.
- **How it draws.** The subtree renders into its own anchor layer inside one `LoomBelowView`, a layer-backed subview created on first use and removed when the last such view leaves. Its layer sits at `LoomView.belowPlaneZ` (-1000), under the document and under any host `zPosition` above that. A document without the modifier creates nothing.
- **Clipping and motion.** The nearest `clip()` ancestor clips it (with its corner radius), as for `aboveNatives()`. Ancestors' opacity, transforms and masks don't apply to it, and its frame follows the view's laid-out frame.
- **Clicks.** The plane never takes a click: a click over it reaches the `LoomView`, so `onTap`, hover and menus of the subtree work as usual, and natives above it keep theirs.
- **Where it is ignored.** Inside a `ScrollView`, `List`, `HList` or lazy container, and inside an `aboveNatives()` or `belowNatives()` ancestor, the view draws in place. A view with both modifiers keeps `aboveNatives()`. Hosted native views inside a `belowNatives()` subtree are not lowered: they stay in the screen's native stack above the plane.
- **Glass.** A `.glass(...)` view in the plane draws its material there, under the natives.

### hitThrough details

`hitThrough()` (or `hitThrough(cond)`) makes the view and everything under it event-less for the click routing of raised and pass-through views: a click over its painted parts reaches the native views below an `aboveNatives()` subtree, and a `passesThroughUnpainted` view lets it through (for example an edge fade drawn over a native list).
Taps, hover and menus of Loom elements are not affected: give the view no handlers.

### Text interaction overlays

In an app-trusted document, `meta textInteractionOccluder = "overlay-id"` blocks pointer text selection, links, spoilers and implicit text menus when the element with that ID comes first in pointer hit order. Use it on an overlay with its own pointer action. Explicit `.onMenu` targets keep the same pointer ordering as without the occluder.
A container whose pointer ordering must honour its children's z-index can use `meta hitTestDepthContainer`.

### Text menu

**Text menu.** Right click or Control-click on a `Text` shows the host's text menu (`LoomUIContext.textMenu`).
- **Which texts:** a text with its own `onLink` (headers, footers, linked texts) gets it anywhere in its text box. A `selectable()` text without one gets it only over a link or while it holds a selection; elsewhere its `onMenu` container's menu shows. Other texts never get it.
- **What it acts on:** with no selection in the text, the word under the pointer (the whole link over a link) is what the menu copies. A selectable text also selects and draws it. Past the end of a line the whole text is used.
- **Precedence:** a text's own `onMenu` wins over the text menu, and the text menu wins over its containers' `onMenu`.
- **Copy:** the menu's Copy and Cmd+C go through `LoomUIContext.copyText` when the host sets it.

### Rendered-text find

All find APIs run on the main thread. `LoomView.renderedTextSnapshot(maximumGlyphs:)` reads the existing renderer without performing layout. The immutable snapshot contains separate UTF-16 `segments`, a `generation`, and `omissions`; `isComplete` is false when content is not yet realized, work exceeds the glyph budget, or a rendering mode cannot be represented safely. Do not present an incomplete snapshot as a whole-document result.

`snapshot.matches(query)` performs literal, case-insensitive search independently in each segment. Hidden ancestors, transparent runs, concealed spoilers, inline replacements, clipped-away glyphs and truncation tokens are excluded. Glyph-cluster geometry preserves ligatures, composed characters and bidirectional runs. Scroll clipping affects `view.rects(for: match)` rather than the searchable text of an already-rendered row. Rectangles use the view's flipped coordinates and are clipped to its viewport. Custom host text, masks, rounded clipping, shader text and animated text modes can produce `unsupportedContent`; they are not approximated by searching the document's raw string.

`setFindHighlights(_:selected:color:selectedColor:)` and `clearFindHighlights()` manage an independent, viewport-limited overlay. They never alter ordinary selection or copy state. `reveal(match)` scrolls the actual match. Snapshot creation replaces the previous generation and clears its highlights. Rendering, scrolling, text replacement, recycling, theme changes and spoiler revelation invalidate snapshots; `isCurrent(snapshot)` and result operations reject stale IDs. `onRenderedTextInvalidated` coalesces notifications onto the next main-queue turn. Rebuild the snapshot and overlays there; never cache glyph rectangles across updates.

For an app-trusted lazy vertical list, `makeTextSearch(in:query:projection:)` starts an opt-in `LoomLazyTextSearch`. Call `advance(maximumRows:)` on successive main-queue turns, or `cancel()`. Each batch stops after at most 64 rows and checks an 8 ms deadline between rows. Each row has a 2,048-element limit; a search has a 1,048,576-glyph and 16,384-result limit. A single row is not preempted during layout. `status` distinguishes `searching`, `complete`, `incomplete`, `invalidated` and `cancelled`; only `complete` is a whole-list result.

The search projects one row at a time through the production runtime, layout and renderer, retaining only logical matches, not all rows or layouts. It does not activate sources, actions, native controls, live host libraries or row-resource bindings. `LoomTextFindProjection` explicitly supplies read-only localization, pure-function and image lookups when needed; these callbacks must be deterministic and side-effect-free, and return nil for unsupported requests. No live host callback is inherited automatically. Resource-bound rows, unsupported controls or effects and exhausted budgets yield `incomplete`. Nested horizontal tables and fixed-frame media slots are supported; hosted native text is not searched. Existing revealed spoiler state is copied only from a matching live text layer; recycled spoilers remain concealed.

While a lazy search is alive, only the row containing ordinary selection is protected from recycling. Cancellation, invalidation and deallocation release that protection; no historical selected rows accumulate. Hidden host views, interaction-hidden content, inactive fit alternatives and lists inside pagers are rejected rather than projected. Logical matches survive viewport recycling, not relevant content, width, theme, row reordering or reveal-state changes. `search.reveal(match)` realizes and validates the selected row before returning a fresh rendered match. `search.renderedMatch(_:in:)` maps a logical result to a current snapshot without realizing it. An opaque `location(of:)` can be used with a replacement search's `match(at:)` to preserve the same row, text path and UTF-16 range across a rebuild. A host should still handle failure when the text changed or disappeared.

### Menus and drags in the host

`onMenu { actions }`: runs on right click, Control-click and VoiceOver "show menu" over the view; the nearest one under the pointer wins, and Control-click never taps. While it runs, `LoomView.menuEvent` holds the triggering event, so the host can show a menu at it.

The host can change the drag threshold with `LoomView.dragThreshold` (opt-in, default 3): `0` starts the drag on the first moved pixel, so a 1 pt press-move-release is a drag, not a tap.

### Pointer lock and input capture

A document with `onLook` locks the pointer by itself on a click (see `onLook` in input); the host only adds what the engine can't know:
- **Notice.** Set `LoomView.inputCaptureHint` to the localized "Press Esc to exit" text. The engine shows it as a pill at the top of the view when the lock starts and fades it after 2.5 s; `showInputCaptureHint()` shows it again, for example when the host gives a game keyboard focus, and losing focus hides it. Without a text the pointer never locks, so a lock always comes with the notice.
- **Window routing.** If the window routes events before the view (a chat list's swipe-to-reply or back navigation), offer the view mouse moves, drags, scrolls, magnify, rotate and swipe while it is first responder: `routeCapturedPointer(event)` takes them while the pointer is locked.
  Without a lock, `capturesGesture(event)` says whether the document has an `onScroll`, `onSwipe`, `onMagnify` or `onRotate` under the event; latch that answer at a gesture's first event and send the gesture with `deliverCapturedGesture(event)`, which reaches only those handlers and never scrolls anything.
- **Release.** The engine releases on Esc, focus loss, key, occlusion, sheet, app and window changes, menus and modals, and when the view leaves the window or stops playback. `releasePointerLock()` and `LoomView.releaseActivePointerLock()` release it from the host; `pointerLocked` tells whether this view holds it. Only one view holds the lock at a time.

## Hosted media

### Media hosting

Content the host draws: the host's media factory (`LoomView.media`) turns the name into a native view, for example an animation or a sticker player; the name's format (schemes, suffixes) is the host's. Without a factory, or for a name the factory doesn't know, the box stays empty. The element's `.color(...)` reaches the factory, so a host can tint with it.
The name can follow state (`Media(playing ? "\(id):play" : "\(id):still")` with `.onHover { playing = hovering }`), and the factory updates the view in place. Rigid; the size comes from `.frame`. Never flattened into a row bitmap.
Inside a rounded clipping container (`.cornerRadius(r).clip()`) the view is masked to the container's rounded rect when it reaches a corner, unless the host view has its own layer mask. `.padding` insets the hosted view (and the host's measured width) from the element's frame.
A host control that returns true from `followsAncestorMotion` (default false; every other hosted view is left as it is) follows the animations that its ancestors' layers run while it is placed at the final frame: `x`/`y` and scale keyframes (with their `since:` start), a spring or eased `offset`/`scale` change (not a press scale or a swipe reveal, which have their own handling,
and not a rotation), the settle spring of a `Pager` or horizontal `ScrollView`, and, with `followsAncestorOpacity` (also default false), opacity keyframes and changes.
Loom copies them (additively, scale pivoting on the ancestor's centre) onto the view's own layer, or onto the scroll container for the scroll view's own and its ancestors' animations, when they start, so hosted content fades, slides and springs with its drawn row, with no per-frame work;
when several ancestors animate opacity at once only the innermost is followed, and a view that is moving on its own frame animation ignores the ancestors' translation and scale while it moves.
A control with `followsAncestorOpacity` also takes the static `.opacity` of itself and its ancestors (the host view's layer opacity, and the scroll container's for the scroll view and its ancestors), and, inside a scrolled container,
an `"in|out"` transition on it or an ancestor appears the view when the drawn row appears (not for rows realized by scrolling) and fades it out when the row leaves; its moves in a container stay immediate.

### Host switches and control protocols

- **Hosted media.** Hosted `Media` views take the same appear, exit and move from the nearest view at or above them with an `"in|out"` transition: with `Media(m).transition("springGrow|springShrink").animation(duration: 0.2)` the native view springs in, shrinks about its centre and fades before it is removed, and slides to its new frame.
  A media view re-created by a theme or document change doesn't animate.
- **Host switches for hosted views (opt-in).** `LoomView.nativesFollowPaintOrder` keeps the screen's own hosted views stacked in the document's paint order (keyed siblings that swap places swap their views too, without re-creating them; a new view goes under a later sibling).
  `LoomView.nativeMovesFollowCurve` moves a hosted `Media` view on the curve of its `"in|out"` owner: a spring `animation(mass:stiffness:damping:springDuration:duration:)` becomes Core Animation spring animations on the view's position and bounds; a zero duration and drag-tracking updates move it at once.
  A host that starts a flush with `LoomRuntime.animateNextFlush(_ duration:, curve:)` makes every structural move of that flush (siblings sliding to their new place, hosted `Media` views) use the given `LoomCurve` instead of the default easeOut, stretched to the longest duration requested for that flush.
- **Host control protocols.** A host control that conforms to `LoomNativeMotionControl` gets every move as `move(to:curve:)` (the owner's curve, the structural easeOut, or nil for an immediate move) and lays out its own layers on it.
  A host control that conforms to `LoomHostFramedControl` (opt-in per hosted view: the screen's media factory returns such a control for the `Media` names it wants to own) keeps the frame its host gives it: Loom never sets its frame, never animates its appear, move or exit and never masks it to a rounded ancestor, so the host's own frame code and transitions stay as they are.
  Loom still creates it, updates it, stacks it (with `nativesFollowPaintOrder`) and removes it at once with its element, and calls `slotChanged(_ frame:)` with the rect its layout gives the `Media` (after `.padding`, in the `LoomView`'s coordinates, or the scroll document's inside a natively hosted `ScrollView`) when the view is created and whenever that rect changes;
  the default implementation ignores it.

### Particles engine

A particle emitter filling its frame. Arguments are those of `particles(…)`. Core Animation (CAEmitterLayer) by default, on the render server; `Particles("name.sks")` (an Xcode particle file in the host's bundle) or `engine: "spritekit"` runs SpriteKit in a hosted view that pauses when hidden, culled or occluded and is released when it leaves. Give it a `.frame`.

## Host text

### Host text layouts

**Host text.** With app trust supplied to the text system, a single span record can name a pre-shaped layout, for example `Text(spans: [["text": "Fallback", "host": "chat/message", "gen": 42]])`. Supply the final glyph origins with the pen offset, focus offset, the 4-point upward shift for big emoji, cutout shifts, and RTL quote shifts already included.
Register with `LoomHostText.shared.register` using the palette of the LoomView that draws the text (`loomView.theme.identity`). Always push `gen` with the host span record. Use the generation returned by `register` so Loom processes the push even when every other field is identical.
If `LoomHostTextLayout.init` returns `nil`, for example after an edit adds custom emoji, register a layout with `supported: false` and push its `gen`, or unregister the id and push a span without `host`. Leaving the old registration in place keeps its generation on screen.
On a palette switch, re-register every host id for the new palette before assigning the theme, with no layout pass between registration and theme assignment. Missing, unsupported or evicted registrations, layouts for a different palette, and trust below `.app` use the span's fallback text.

### Native fonts

A host can register exact AppKit fonts for named text styles through `LoomTheme.nativeFonts`. A matching style at its registered size uses the native font and standard-resolution smoothing. Other styles and sizes keep regular Loom font resolution.

## Glass

### Hosted glass

- **Hosted glass.** When the host sets `LoomUIContext.makeGlass`, the glass is the host's native glass view: its layer sits first in the view's own layer, so the children draw above it and the view's clip, mask, opacity, transform, scrolling and animations carry it, while the view stays a subview of the LoomView hidden from hit testing (real window, key state and appearance).
  The native view decides the glass modes (for example liquid glass, a blur fallback, a solid fill). Without a glass factory (for example in tests) the glass is cloned Core Animation layers of an `NSGlassEffectView` (or a 20 pt backdrop blur before macOS 26). It is stored as a `backdrop` record.

### glassGroup rules

`glassGroup(spacing: 0)` hosts the `.glass` views under the view in one shared glass container (the host's `LoomUIContext.makeGlassGroup`, for example an `NSGlassEffectContainerView` with liquid glass): one backdrop pass for all of them instead of one per glass, as Apple recommends for many glass shapes,
and the members' effect views sit in the container instead of a host view each. Hosts without `LoomUIContext.makeGlassGroup` ignore groups.
- The container's layer is first in the view's own layer, so every member draws below everything inside the view.
- A member joins only when it is not `clip:`, not masked, not `interactive`, and has no hidden, faded, transformed (beyond translation), clipping, masked or animating layer between it and the group.
- `spacing: 0` keeps the look of separate glass: shapes never blend. A member that overlaps an earlier one (closer than 0.5) goes to a second container above the first (up to three), so glass drawn over other glass (a price pill on a glass card) stays above it, and a member under earlier content of the group stays standalone.
- A `pressScale` on an ancestor springs the pooled glass about the pressed view's centre over 0.3 s while its frame stays put.

`glassGroup(spacing: 5)` is the blending mode for any positive spacing. Nearby shapes blend and overlapping shapes can merge into one. Eligible descendants share one container above the group's own hosted glass and paint layers and below its children. The nearest enclosing group owns the membership. Loom visits a nested group's children separately.
The shared container stacks members in document order, in Liquid Glass and in the blur fallback, so order overlapping members in the document the way they should stack.
- A member declares `glass`. A member and each intervening element must be free of clipping (including clipping corner shapes and glass `clip: true`), masks (including `mask: group` and `maskContent`), shaders, opacity below 1, opacity or transform keyframes, scale, rotation, matrix transforms, anchors and cube transforms. Layout translation with offsets is allowed.
  Interactive glass can join the group. Glass descendants of an interactive member stay standalone and follow their ancestor's press. An intervening non-interactive glass ancestor is allowed when it is also a member of the same group.
- Declared backgrounds (including clear), gradients, shimmer, wallpaper, non-glass backdrops or materials, blur, blend modes, borders, dashed strokes, shadows, hover or press backgrounds, rasterization, particles, replication, paths, raised routing and physics exclude an element and its descendants. Background, blur and shadow opacity keyframes also exclude them.
  Scrolls, lists and pagers also exclude them. Rect, circle, divider, image and SVG elements block their descendants. A document with an active transform composer uses standalone glass for positive-spacing groups.
- Transient animations, press feedback, and theme refresh preserve blending membership. A press leaves placement unchanged. Both kinds of group apply ancestor `pressScale` to the member's glass as a transform.
  Retiring and exiting members leave the container immediately even if their content animates out, unless the member's glass says `fadesOut: true`: then it stays in the container, out of membership, placement and presses, fades with its exit (`transition("|fade/0.2")`, the view's own fade, or the update's animation) and leaves when the fade ends.
  A render during a spacing-zero press can still move a member back to standalone glass under the spacing-zero animation eligibility rules.
- Coincident native shapes with ambiguous layer matches keep local control feedback and skip the pooled glass transform. A shape that joins mid-press starts unpressed. An appearance replacement replays the held press when the new ghost resolves to a native layer.
  Placement while held retains the current press transform until the next press event, which uses the held frame and anchor if a delayed placement is pending.
- Placement in blending groups uses group coordinates aligned to whole device pixels. A joining member starts at the displayed position and bounds and follows an active geometry animation on the member or an ancestor below the group. Joining ignores running transform animations. Later geometry changes follow a newly started position or bounds curve, including its delay.
  An animated `.offset` translation goes through `renderMotion` and places the glass immediately at the model frame. An interrupted placement restarts at the displayed glass frame. Structural row motion, additive residuals, and non-unit layer or animation speeds use immediate placement.
  When multiple eligible geometry curves run together, the placement uses the one with the latest end time.
- A placement that follows a Core Animation spring uses the cubic Bézier (0.5, 1.133, 1, 1) over the spring response `2π·sqrt(mass/stiffness)`. Non-merging mode always uses 0.22 s ease-out for animated placements.
- A host can press a member's glass directly with `LoomView.pressGlass(id:transform:motion:)`, so child controls keep their own press feedback.

### Several ScrollViews in one view

`firstScroll()`, `scrollPosition()`, `setScrollPosition(_:)` and `setScrollInsets(top:bottom:)` act on the first vertical ScrollView in document order. A document with several (the tabs of a `Pager`, a list and a side panel) gives each an `.id` and reaches it by that id.
- `scrollElement(id:)` finds the vertical ScrollView with that id (nil when there is none); the answer is cached until the document adds or removes a ScrollView. `scroll(id:toOffset:animated:)` moves it; `scroll(_:toOffset:animated:)` takes the element.
- `scrollPosition(of:)` and `scrollPosition(id:)` read the first visible row key and its offset; `setScrollPosition(_:in:)` and `setScrollPosition(_:inScrollWithID:)` hold it for that ScrollView only, so rows merged above one list keep its place while another list holds its own. The hold ends when that ScrollView is scrolled by the user or by `scroll(…)`.
- `.contentInsets(top:bottom:)` and `.scrollerInsets(top:bottom:)` on a ScrollView inset it from the document (the `lists` topic); a ScrollView with its own `.contentInsets` ignores `setScrollInsets`, which still applies to the first ScrollView without them.
- `addScrollObserver` and `addLiveScrollObserver` report every ScrollView; compare `element.style.id` to pick yours.
- `nativesFollowAncestorScale = true` makes hosted natives follow a static `.scale` of an ancestor (a pinch that scales a page): a native, or the media container of a ScrollView, is placed at its unscaled frame and gets a layer transform equal to the scale about the ancestor's anchor, so its pixels scale instead of its frame.
  A scale of a view between a native and its ScrollView is not followed. Off by default.

## Other host hooks

### Gradient spaces

`gradient(space:"name", samples: 8)` fills the element with a vertical gradient whose colours the host gives in its own coordinates.
`LoomView.setGradientSpace("name", offset:, color:)` registers a function from a y in the host's space to a colour, and the element's `samples` colours (2 to 64) are that function at `offset + top + height * i / (samples - 1)`, where `top` is the element's top in the LoomView, evenly spaced from top to bottom.
`setGradientSpaceOffset("name", offset)` moves the space (call it on every scroll step of a host table) and resamples only the bound gradients, without a document update or render; a render resamples the gradients whose element moved or resized, and `removeGradientSpace("name")` clears them. Without a registered space the element is clear.
The view keeps the function, so capture the host weakly. Scrolls inside the document do not resample.

### Row thumbnails

- `mask("row")` marks a row container. While a coloured `mask("thumb")` icon is inside it, the element renders as one masked group over the nearest ancestor background, 1 pt deeper than its frame, and the icon is a 16-bit bitmap in the window's colour space, so Core Animation dithers it like a native row thumbnail.
  In an sRGB window nothing is dithered, so the icon stays 8-bit and the row is not grouped; otherwise it costs nothing.
- A `LoomImageSource` image gets the same treatment when the source returns true from `drawsRowThumbInWindowSpace(name)` (default false), so a host source delivers plain images and the engine converts them; the conversion follows window colour-space changes.
