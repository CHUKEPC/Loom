# Input

Pointer actions and the values they receive, pointer feedback, keys and the order they are routed in, focus, text input, keyboard selection in a list, and drag and drop. Read it when a view reacts to the user.

[Rules](#rules) · [Pointer actions](#pointer-actions) · [Pointer feedback](#pointer-feedback) · [Keys](#keys) · [Focus](#focus) · [Text input](#text-input) · [Keyboard selection in a list](#keyboard-selection-in-a-list) · [Drag and drop](#drag-and-drop)

## Rules

1. An action modifier runs a block: `.onTap { … }`, `.onDoubleTap`, `.onLongPress`, `.onHover`, `.onDrag`, `.onMagnify`, `.onRotate`, `.onPress`, `.onScroll`, `.onSwipe`, `.onMenu`, `.onLink`, `.onChange`, `.onDrop`. The block can read the values in the table below as plain names.
2. The deepest view with a handler under the pointer gets the event; `.disabled(true)` turns a view's handlers off.
3. Keys go to the focused control first (Space and Return activate it, arrows move a slider), then to a focused text field, then to the document's `on key(name, modifiers)`.
4. `on key` gets a key only while no text field has the keyboard; use `on fieldKey` for keys typed into a field (host only).
5. Tab and Shift-Tab move focus through buttons, tappable views, toggles, sliders and text fields in document order; Escape clears focus.
6. A text field writes its binding on every edit and runs `.onChange`; Return runs its `.onTap`.
7. Updates during a drag render without animation, so a view follows the pointer; the release update animates with the view's curve.
8. Tests drive taps, menus, keys, focus, typing, scrolling and swipes; they cannot drag, hover or drop. Put the work in a `func` or an `on` handler that a test can call with `handle`.

| Action | Runs | Values |
|---|---|---|
| `onTap` (`action`) | on mouse up, Space or Return when focused | `x`, `y` in the view, `rootX`, `rootY` in the document, when the block reads them |
| `onDoubleTap` | on the second click's mouse up | `x`, `y` in the view |
| `onLongPress` | after a 0.35 s hold without moving | none |
| `onHover` | when the pointer enters and leaves | `hovering` |
| `onDrag` | while dragging (after 3 pt) and once on release | `dx`, `dy` since mouse down, `ended`, `x`, `y` of the mouse-down point |
| `onPress` | on mouse down (`pressed` true) and on mouse up or cancel (`pressed` false) | `pressed`, `x`, `y` in the view |
| `onScroll` | on every trackpad or wheel scroll event over the view | `dx`, `dy`, `phase`, `momentum`, `x`, `y` in the view, `t`, `precise`, `modifiers` |
| `onMagnify` | on every trackpad pinch event over the view | `magnification` (change since the last event), `ended`, `x`, `y` in the view, `cancelled` |
| `onRotate` | on every trackpad rotation event over the view | `degrees` (change since the last event, counterclockwise positive), `ended`, `x`, `y` in the view, `cancelled` |
| `onSwipe` | at the end of a horizontal trackpad swipe over 50 pt | `direction`: 1 next, -1 previous |
| `onMenu` | on right click, Control-click, VoiceOver "show menu" | `x`, `y` in the view, `rootX`, `rootY` in the document |
| `onLink` | on a click on a `markdown()` link | `url` |
| `onChange` | when a control or a written slot changes | `newValue` |
| `onDropHover`, `onDrop` | while a drag hovers, on drop | `hovering`, `kinds`, `files`, `text` |

## Pointer actions

### onTap

`onTap { actions }` (alias `action`)

Runs on mouse up over the view, and on Space or Return while the view has focus. A drag never taps. On a control it runs with the control's own action: `TextField` runs it on Return, and `Toggle(value:)` runs it when it has no `.onChange`.
A block that reads `x`, `y` gets the click point in the view and `rootX`, `rootY` in the document, as in `onMenu` (a name the document defines keeps its meaning); a keyboard or VoiceOver activation and `tap("id")` use the view's centre. Text fields and `Segments` pass their own values and have no pointer position.

### onDoubleTap

`onDoubleTap { actions }`: runs on the mouse up of a double click, with `x`, `y` the click point in the view; `onTap` still runs on each click.

### onLongPress

`onLongPress { actions }`: runs when the view is held for 0.35 s without moving more than 2 pt; the mouse up that follows does not tap.

### tapOnPress

`tapOnPress()`: runs `onTap` on mouse down instead of mouse up.

### onHover

`onHover { actions }`: runs with `hovering` true when the pointer enters the view and false when it leaves: `.onHover { playing = hovering }`.

### onDrag

`onDrag { actions }`

    state pos = 0
    Circle().fill(.accent).frame(width: 40, height: 40).offset(x: pos)
        .onDrag { if ended { withAnimation(0.3) { pos = 0 } } else { pos = dx } }

Runs while the mouse drags over the view, after it moved 3 pt, with `dx`, `dy` (the translation since mouse down), `ended` (true once, on release) and `x`, `y` (the mouse-down point in the view). Follow the pointer with state the drag writes, and settle on `ended`. A drag never taps.

### onPress

`onPress { actions }`: runs with `pressed` true when the mouse goes down on the view, and once with `pressed` false when it comes up or the press is cancelled (the view leaves the window, or another press begins).
`x`, `y` are the pointer in the view; a cancelled press reports the last pointer position the view saw.
The false call comes after a drag on the same view, after a long press and after a release outside the view. A Control-click opens the context menu instead of starting a press. If something else swallows the mouse up, the press ends when another press begins or the view leaves the window.
It runs alongside `onTap`, `onDrag` and `onLongPress` on the same view and does not change them. The deepest view with the handler under the pointer gets it, and `disabled` turns it off.
`loomc test` cannot press; put the work in a `func` or an `on` handler that a test can call with `handle`.

### onScroll

`onScroll { actions }`: runs for every trackpad or wheel scroll event over the view and consumes it, so nothing under it scrolls for that event.
`dx`, `dy` are `scrollingDeltaX` and `scrollingDeltaY` of the event: points when `precise` is true (a trackpad), lines for a mouse wheel. `x`, `y` are the pointer in the view, `t` is the event timestamp in seconds and `modifiers` is the list of held keys as in `on key` (`"shift"`, `"cmd"`, `"option"`, `"ctrl"`).
`phase` is "began", "changed", "ended" or "cancelled" for a trackpad gesture and "" for a plain wheel. `momentum` is true for the inertial events that follow a finger lift.
The deepest view with the handler under the pointer at "began" gets the whole gesture and its momentum, even when the pointer leaves it; once such a gesture ends, its momentum events are swallowed until the momentum ends, even if the view is gone. Leaving the window ends a live gesture with phase "cancelled". A plain wheel looks for the view under the pointer on every event.
A gesture that began over no handler is left to the normal scrolling, and so are its momentum events. Documents without `onScroll` behave exactly as before.
`loomc test` cannot scroll this way; put the work in a `func` or an `on` handler that a test can call with `handle`.

### onMagnify, onRotate

`onMagnify { actions }` and `onRotate { actions }`: the deepest view with the handler under the pointer when a trackpad pinch or rotation begins gets every event of that gesture.
`onMagnify` runs with `magnification` (the change since the previous event, as `NSEvent.magnification`: scale by `1 + magnification`) and `ended`.
`onRotate` runs with `degrees` (the change since the previous event, counterclockwise positive) and `ended`. `ended` is true on the final event of the gesture.
Both also get `x`, `y`, the pointer in the view, and `cancelled`, true on the last event when the system cancelled the gesture (`ended` is true then too).
Both are opt-in, run alongside an `onDrag` on the same view, never tap, and update without animation like a drag.
`loomc test` cannot send them; put the work in a `func` or an `on` handler that a test can call with `handle`.

### onLook

`onLook { actions }`: mouse look for games (pointer lock). A click on the view locks the pointer: the click also gives the document keyboard focus and the cursor hides and stays where it was.
Every mouse move or drag then runs the block with `dx`, `dy` (points the mouse moved since the last call, positive `dy` is down) and `locked` true, at most once per frame. The locking click runs nothing else; later clicks run `onTap` and `onPress` at the lock point, so a game can shoot.
The block also runs once with `dx`, `dy` 0 and `locked` true when the lock starts, and once with `locked` false when it ends, so a game can pause or show "click to play".
The lock ends on Esc (the document still gets `on key("escape")`), when the document loses keyboard focus, the window stops being key or visible, a sheet, menu or modal opens, the app is deactivated,
on a right click, Control-click or Command shortcut, and when the view or the handler's view leaves the screen or is disabled.
While it is locked, scroll, swipe, pinch and rotation go to the document's `onScroll`, `onSwipe`, `onMagnify` and `onRotate` and never scroll anything else.
A document cannot lock the pointer from a timer, an action or a key: only a click with no modifier on the view, in the key window of the active app, starts it, and a control above the view at the click takes the click instead. The host shows its "Press Esc to exit" notice when the lock starts.
`loomc test` cannot lock the pointer; put the look math in a `func` or an `on` handler that a test can call with `handle`.

### yieldsToControls

`yieldsToControls()` (or `yieldsToControls(cond)`) on a view with `onDrag`, `onPress`, `onScroll`, `onMagnify` or `onRotate` makes that handler step aside when a control draws above the view at the pointer.
A control is a button, a view with `onTap`, `onLongPress` or `onPress`, a slider, a segmented control, a toggle, a text field or a scroll view or list. A control inside the view does not count.
A drag, press, pinch or rotation that starts over such a control is not armed, so the control tracks it as usual. For `onScroll` only a scroll view or list above the view counts, and the event then scrolls it normally.
"Above" means later in document order; inside a depth-ordered container `zIndex` is honoured, and elements in a `belowNatives()` plane are still compared by document order.
A disabled control without onTap does not count; a disabled view with onTap, a text field, a scroll view or a list still does.
Without the modifier a handler claims the gesture whatever is above it.

### takesFocus

`takesFocus(false)` on a view keeps a click on it from making the `LoomView` the first responder, so a text field being edited elsewhere keeps its focus. A control drawn above the view still takes focus when it is the one clicked.
`takesFocus(true)` is the default. Documents that never use the modifier do no extra work on a click.

### onSwipe

`onSwipe { actions }`: a horizontal trackpad swipe over the view runs the block when the gesture ends after more than 50 pt, with `direction` 1 (content moved left, next) or -1. Vertical gestures and mouse wheels scroll as usual.

### onMenu

`onMenu { actions }`: runs on right click, Control-click and VoiceOver "show menu"; the nearest view with one wins, and Control-click never taps. `x`, `y` are the pointer in the view and `rootX`, `rootY` in the whole document, so a menu drawn by the document opens at the pointer (the `overlays` topic).
A name the document already defines (a state `x`) keeps its meaning. Tests: `menu("id")` at the centre, `menu("id", x: 30, y: 10)`. In a host, `ui.menu` opens at the click.

### onLink

`onLink { actions }`: runs when a link of a `markdown()` text inside the view is clicked, with `url`: `onLink { emit("link", url) }`. Without one, the document's `on link(url)` handler runs.

### onScrub

`onScrub { actions }` on a `Slider(lineWidth:)` runs with `phase` (`"start"`, `"move"`, `"end"`, `"hover"`) and `value` while the bar is pressed, dragged or hovered (the `metrics` topic, Slider).

### disabled

`disabled(cond)`: dims a control and turns its handlers off; a disabled `Button` does not hover, press or tap, and tests report it as `element(id).disabled`.

### hitThrough

`hitThrough()` (or `hitThrough(cond)`): clicks over the view reach the native views below a raised overlay (the `hosting` topic); taps, hover and menus of Loom views are not affected.

### blocksPaging, swallowsScroll

`blocksPaging()` (or `blocksPaging(cond)`) on a view drawn over a `Pager`: a horizontal swipe that starts over it
(or over anything inside it) does not page the `Pager` under it, so a tab strip over the pages keeps its own wheel handling.
Put it on the strip itself, not on a wider container, so margins around the strip still page.
The flag counts only when the topmost drawn view under the pointer is the flagged view or inside it;
a drawn decoration above it (even a `hitThrough` one) hides the flag there. Other documents behave as before (`lists`, Pager).

`swallowsScroll()` (or `swallowsScroll(cond)`) on the root view of an overlay that covers other content, such as the `ZStack` of a preview card.
While the topmost drawn view under the pointer is that root or anything inside it, the wheel and trackpad scroll stop there.
Scroll views, `Segments` strips, reveal rows and pagers below do not move.
A sibling drawn over a flagged rect hides it, so flag the root that contains the fill-size content, not one background rect.
The decision is made for each event, not latched for a gesture. A gesture already paging a `Pager` finishes first.

### reveal edge

A row with swipe actions inside a `Pager` blocks the pager's swipe over its whole width, so tabs of rows could not be swiped.
`.reveal(leading: […], trailing: […], edge: 60) { … }` lets the row claim a horizontal swipe only within 60 pt of its leading or trailing side (the `metrics` topic, Swipe action options).
A swipe that starts farther in pages the `Pager`; while a row with `edge` is open the `Pager` waits. `edge` may be state; without it nothing changes. Outside a `Pager` it still limits where a swipe starts the reveal.

## Pointer feedback


### hoverColor, pressColor

`hoverColor(.token)` and `pressColor(.token)`: the background while hovered and while pressed (rows use `.highlight`). With `animation(s)` the change animates.

### pressOpacity, pressScale

`pressOpacity(x)`: the opacity a pressed view dims to (default 0.6; `1` gives no feedback). `pressScale(s)`: the view springs to scale `s` while pressed instead of dimming (`0.97` shrinks).

### hoverImage, pressImage

`hoverImage("name")` and `pressImage("name")` on an `Image`: the image shown while the enclosing button is hovered or pressed; `hoverTint(.token)` and `pressTint(.token)` tint an image or colour a text instead.

### cursor

`cursor("pointingHand")`: the pointer shape over the view: `arrow`, `pointingHand`, `iBeam`, `crosshair`, `openHand`, `closedHand`, `resizeLeftRight`, `resizeUpDown`, `operationNotAllowed`, `dragCopy`, `contextualMenu` and the other `NSCursor` names. The deepest view with a cursor wins.

### tooltip

`tooltip("Full name.pdf")` (alias `help`): the system help tag shown after the hover delay.

## Keys

### on key

`on key(name, modifiers) { actions }`

    on key(name, modifiers) {
        if name == "escape" && open { withAnimation(0.2) { open = false } }
        else if name == "down" && contains(modifiers, "shift") { extendTo(sel + 1) }
        else if name == "down" { sel = min(sel + 1, count(rows)) }
    }

- Names: `"left"`, `"right"`, `"up"`, `"down"`, `"escape"`, `"pageUp"`, `"pageDown"`, `"home"`, `"end"`, `"return"`, `"delete"`, `"forwardDelete"` and `"space"`; `modifiers` (optional) is a list of `"shift"`, `"cmd"`, `"option"`, `"ctrl"`.
- The app's screen host adds `"search"` (Cmd+F), `"tab"`, `"cmd0"`…`"cmd9"` (Cmd+0…9), `"cmdR"` (Cmd+R) and `"cmdT"` (Cmd+T). Other keys, letters and shortcuts are the host's.
- **Order.** A key goes first to the focused control (Space, Return and Escape on a focused control, Left and Right on a focused slider), then to a focused text field, then to `on key`. `loomc`, the editor and a `LoomView` with `routesKeys` route keys this way; the app's screen host routes them with its own priorities (before `meta done` and before a focused text field).
- **Passing.** In a host the screen takes every key `on key` receives unless the handler calls `ui.pass()`; call it for every key the handler does not act on, so Backspace still edits a field.
- **Tests.** `key("down")`, `key("shift+down")`, `key("shift+tab")` send a key as the user would; after `focus("id")` the focused control gets it first.

### on fieldKey, on paste

Host only. `on fieldKey(name, id, send)` runs before `on key` while one of the screen's text fields has focus, with the field's `id` and `send` true when Return matches the user's send key; `on paste(id, text)` runs on a paste into a field. Each takes the key or paste unless it calls `ui.pass()`. Tests call them with `handle("fieldKey", args: ["return", "composer", true])`.

While a `.secretField` has the keyboard, `on paste` gets an empty `text`: the host reads the clipboard itself.

### on swipe

Host only. `on swipe(direction)` runs on a three-finger swipe anywhere in the window (`direction` -1 previous, 1 next); two-finger swipes reach `onSwipe` instead.

## Focus

Tab and Shift-Tab move focus through buttons, tappable views, toggles, sliders and text fields in document order, with a focus ring; Space or Return activates the focused control, the arrows move a focused slider, and Escape clears focus. A host can focus a field with `ui.focus(id)`; tests use `focus("id")`.

## Text input

`TextField("placeholder", text: $slot)`, `SearchField`, `TokenField`, `CodeField` (the `controls` topic)

    TextField("Message", text: $draft).lineLimit(5).fillWidth().onTap { sendDraft() }.id("composer")

- Each edit writes the binding and runs `.onChange` with `newValue`; Return runs `.onTap`. A correction written into the slot in `onChange` replaces the field's text with the caret at the end.
- `.lineLimit(n)` with n ≥ 2 wraps and grows the field up to n lines; Shift-Return and Option-Return add a line.
- `.allow("[0-9.,]")` rejects edits that don't match, `.secure()` hides the text, `.limit(n)` caps its length.
- `.secretField("name")` keeps a password or code out of state: no `text:` / `code:` binding, `onChange` gets only `kind` and `length`, `onTap` no arguments, and the host receives the text through `LoomView.bindSecretField` (the `controls` topic).
- Tests type with `type("id", "text")` (appends), and press Return with `focus("id")` then `key("return")`.

## Keyboard selection in a list

Move a selection with the arrow keys: keep the selected id in a slot, step through the list's ids in `on key`, and scroll the row into view; `scroll.to` creates a lazy row first:

```loom
import scroll
state rows = map(range(300), i => ["id": i + 1, "title": "Row \(i + 1)"])
state sel = 1
func step(by) {
    let i = clamp(findIndex(rows, r => r.id == sel) + by, 0, count(rows) - 1)
    sel = rows[i].id
    scroll.to("row-\(sel)", "nearest", false)
}
on key(name) {
    if name == "down" { step(1) }
    else if name == "up" { step(-1) }
    else if name == "return" { emit("open", sel) }
}
ScrollView {
    List(spacing: 0) {
        for r in rows key r.id {
            Text(r.title).padding(h: 16, v: 12).fillWidth().background(sel == r.id ? .surface : .card).onTap { sel = r.id }.id("row-\(r.id)")
        }
    }
}.grow().id("list")
```

A test: `tap("row-17")`, five `key("down")`, then `expect(state("sel") == 22 && element("row-22").visible)`. Over a filtered list, step through the filtered list instead of `rows`.

## Drag and drop

### dropKinds

`dropKinds("files,image,text")` makes a view with `onDropHover` or `onDrop` a drop destination for those kinds (default all three).

### onDropHover

`onDropHover { actions }`: runs with `hovering` true when a drag that carries an accepted kind enters the view and false when it leaves or drops. Every accepting view under the pointer is targeted, so a screen-wide target and the card under the pointer both react. `kinds` lists what the drag carries; below `app` trust `files` and `text` stay empty until the drop.

### onDrop

`onDrop { actions }`: the innermost accepting view under the pointer takes the drop, with `kinds`, `files` (paths), `text` and `pasteboard` (the drag pasteboard's name, for a library). Native text fields take drags over themselves.
