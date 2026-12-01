# Testing

Tests, mock files, scenarios, the element tree and headless screenshots: every command, what an `expect` may contain, how lazy rows and overlays behave in tests, and what the runner cannot see. Read it before you write `<screen>.test.loom` or `<screen>.mock.json`.

[Rules](#rules) · [Files](#files) · [Commands](#commands) · [What expect can contain](#what-expect-can-contain) · [Lazy rows and scrolling](#lazy-rows-and-scrolling) · [What a test cannot see](#what-a-test-cannot-see) · [Reading failures and the element tree](#reading-failures-and-the-element-tree) · [Mock files and scenarios](#mock-files-and-scenarios) · [Screenshots](#screenshots)

## Rules

1. Tests live in `<screen>.test.loom` next to the screen, not in the screen file. Each `test "name" { … }` runs in a fresh view of the screen, at the mock's viewport (400 × 700 pt by default).
2. A test body is a list of commands; `let`, `if`, `for` and assignments are not allowed.
3. Commands act as the user would: a `tap` needs a visible element inside the viewport, a `type` an enabled text field with a binding.
4. `expect(…)` takes a small expression language, not the document's: literals, operators, built-ins without lambdas, `state(…)` and `element(…)`. Document functions are not available.
5. Rows of a lazy list exist only near the viewport; scroll before you read a far row.
6. Time moves only with `advance(ms)`: timers, debounces and mock replies run then. Animations do not play; geometry reads the end value at once.
7. `expectEvent` counts only events that reach the host; an `emit` with a document handler runs the handler instead.
8. What the user does with a gesture a test cannot make (a reorder drag, a drop) goes through an `on` handler that the test calls with `handle`.
9. Large data goes in the mock file, not in a `state` initialiser and not in extra slots.
10. Run `loomc test` at the trust the document will run at (`--trust user` for overrides and plugins, `--trust untrusted` for widgets).

## Files

`loomc new screen screens/my.screen` writes three files into `screens/`:

- `my.screen.loom`: the screen.
- `my.screen.test.loom`: its tests; `loomc test my.screen.loom` (or a folder) runs them, `--filter text` only those whose name contains the text.
- `my.screen.mock.json` (or `my.screen.mock.loom`): its state, viewport and scenarios for tests and shots.

For this screen:

```loom
state text = ""
state status = "idle"
VStack(spacing: 8) {
    TextField("Message", text: $text).onTap { emit("send", text) }.id("input")
    Button("Send") { emit("send", text) }.disabled(text == "").id("send")
}
```

a test file reads:

<!-- fragment -->
```loom
test "send disables when empty" {
    set(text: "")
    expect(element("send").disabled)
    tap("send")
    expectEvent("send", count: 0)
    type("input", "Hello")
    expect(state("text") == "Hello")
    focus("send")
    key("return")
    expectEvent("send", args: ["Hello"])
}
```

## Commands

| Command | What it does |
|---|---|
| `scenario("name")` | Picks a scenario of the mock file, with its state, size and theme. First statement only. `fixture("name")` is the same |
| `set(slot: value, …)` | Writes state slots, as the host would |
| `tap("id")`, `tap("id", x: 30, y: 10)` | Taps the element, at its centre or at `x`, `y` in it (what `.onTap` reads as `x`, `y`). It must be inside the viewport, not clipped, and respond to taps. A `Segments` takes `select` |
| `select("tabs", 1)` | Picks a segment of a `Segments` by index: the binding and `onChange` get the index, `.onTap` runs |
| `menu("id")`, `menu("id", x: 30, y: 10)` | Runs the `.onMenu` of the element or the nearest view around it, at its centre or at `x`, `y` in it |
| `type("id", "text")` | Appends text to a `TextField` or `SearchField`, running `onChange` |
| `focus("id")` | Moves keyboard focus to the element |
| `key("down")` | Sends a key: `"return"`, `"escape"`, `"space"`, `"delete"`, `"tab"`, arrows, `"pageUp"`, `"pageDown"`, `"home"`, `"end"`, with `shift+`, `cmd+`, `option+`, `ctrl+`. The focused control gets it first; with no text field focused it also reaches `on key(name, modifiers)` |
| `scroll(180, id: "list")` | Scrolls by points (negative scrolls up). Without `id`, the first scroll view. `ScrollView(offset: $y)` and `.geometry($g)` slots follow |
| `swipe("row-id", "option-id")` | Runs the row's `.reveal` action for that option, as a finished swipe does |
| `move("row-id", to: 2)` | Moves the row of a loop with `.onMove` to index `to` of the list the loop shows, as a finished drag does: the rows reorder and `.onMove` runs with `from` and `to` |
| `handle("name", args: […])` | Runs the document's `on name(…)` handler |
| `advance(25)` | Moves the test clock 25 ms: runs the timers that fall due and delivers mock replies, in order |
| `expect(expr)` | Fails unless the expression is truthy; the failure shows the values compared |
| `expectEvent("name", args: […], count: 1)` | Counts events that reached the host |
| `expectCall("lib.fn", args: […], count: 1)` | Counts library calls |

## What expect can contain

| Allowed | Example |
|---|---|
| Literals, lists, records, string interpolation | `[1, 2]`, `"Row \(3)"` |
| Operators, `?:`, `??`, fields, indexes | `state("items")[0].done == true` |
| A slot by `state("name")` or by its bare name | `state("query") == ""`, `count(items) == 3` |
| `element("id")` with `exists`, `visible`, `disabled`, `text`, `frame.x`, `frame.y`, `frame.width`, `frame.height`, `scrollOffset` | `element("row-2").frame.y > 100` |
| Built-in functions without a lambda | `count(where(state("items"), "done", true)) == 2`, `contains(element("title").text, "Fox")` |

Not allowed: document functions (`visible(…)`, `shownCount()`), the lambda functions (`map`, `filter`, `sortBy`, `first(list, x => …)`, also with a field name), `random`, `let`. To count records with a field equal to a value, use `count(where(list, "field", value))`; to check an order, index it: `state("items")[0].id == 2 && state("items")[1].id == 3`.
A document function is reported as `unknown function name in a test`, a lambda or a lambda function at its line and column with `count(where(list, "field", value))` as the way out; both messages list what a test expression may hold.

## Lazy rows and scrolling

- A `List` creates rows that come within 1.5 viewports of the visible area and releases rows more than 4 viewports away (a `LazyGrid` keeps 1.5). A row that is not created does not exist: `element("row-1000").exists` is false until you scroll near it.
- `!element("row-300").exists` at the start is how a test shows the list is lazy; assert it at the far end, not on a row just past the viewport.
- `scroll(n)` scrolls by n points as far as the content allows. Rows not yet measured are estimated, so after a long scroll read `element("list").scrollOffset` or check the row you want instead of assuming the offset is n.
- `scroll(n)` stops at the end of the content, so a large `n` reaches the last rows; a row a few rows before the end then exists too. `scroll.to(…)` from an action creates a lazy row first; a test can press a key or a button that calls it.

<!-- fragment -->
```loom
test "row 280 of 300 exists only near the end" {
    expect(element("row-1").exists && !element("row-280").exists)
    scroll(100000, id: "list")
    expect(element("row-300").visible && element("row-280").exists && !element("row-1").exists)
}
```
- A pinned `.sticky()` row reports where it is drawn: `frame.y` is its pinned position.

## What a test cannot see

| Not observable | Test this instead |
|---|---|
| Animation frames, springs, morphs | The end state: frames, opacity, `exists` |
| Pointer drags (`onDrag`), hover, drops | The `on` handler the gesture emits to: `.onDrag { emit("dragged", dx) }` and `handle("dragged", args: [40])`. A reorder drag: `move("row-id", to: 2)` |
| Span styles (bold, colour, background) inside a `Text` | The plain `text`, and the slot or function result the spans come from |
| `SearchField` typed text in shots | The bound slot |
| Host libraries in standalone `loomc` (`ui`, `store`) | A `--profile` or `--library` manifest, or the document's own overlay |
| `meta` keys the app's host reads | The app's screen tests |

## Reading failures and the element tree

A failed `expect` names the part that was false and the values it compared:

```text
chat.test.loom:12 sends: expectation failed: element("m-1000").frame.y == 580: element("m-1000").frame.y is 562, expected 580
```

For `a && b` it reports the first false part, for `!x` the value of `x`. Reading a field of an element that does not exist fails with `no element has id …`. A failed `tap` says why: no such id, hidden, outside the viewport (with its frame), clipped, not tappable, or how many elements share the id; `element(id)` and commands use the first match that has a size.

`loomc tree my.screen.loom [--scenario name]` prints every element after the scenario's actions: kind, id, frame in viewport points and text, indented by depth, and `tappable` when a tap reaches it. `--json` prints records; the `loom_render` agent tool returns the same tree.

```text
vstack #root (0, 0, 400×640)
  text #title (16, 12, 120×20) "Orders"
  button #send (16, 600, 80×32) "Send" tappable
```

## Mock files and scenarios

```json
{
  "state": {"text": "", "status": "idle"},
  "width": 400,
  "height": 600,
  "scenarios": {
    "dark": {"theme": "dark", "actions": [{"type": ["input", "Hi"]}, {"tap": "send"}]},
    "rtl": {"direction": "rtl", "state": {"text": "مرحبًا"}},
    "wide": {"width": 900}
  }
}
```

- `state` is where large data goes; a slot the mock sets starts with the mock's value. `width` and `height` set the viewport; `theme` is `"light"` or `"dark"`; `direction: "rtl"` lays out right to left; `update` is the patch `loomc profile` applies.
- Top-level fields and the `default` scenario are the base; a named scenario merges its `state` into it and overrides its size, theme and library scripts. Each scenario starts fresh.
- `actions` run before a shot, a tree or `loomc run`. Each action is one command with positional arguments: `{"tap": "id"}`, `{"focus": "id"}`, `{"key": "down"}`, `{"menu": "id"}`, `{"type": ["id", "text"]}`, `{"select": ["tabs", 1]}`, `{"swipe": ["row-id", "option-id"]}`, `{"move": ["row-id", 2]}`, `{"scroll": 180}`, `{"advance": 25}`, `{"set": {"slot": value}}`,
  `{"handle": "name"}` or `{"handle": {"name": "move", "args": [2, 5]}}`, and `expect`, `expectEvent`, `expectCall`. `loomc check` reports an action it cannot run.
- Host libraries are mocked under `"libraries"`, keyed `"lib.fn"`: a plain value or `{"value": …}`; a source publishes later values with `"publish": [{"value": …, "delayMs": 25}]`;
  `{"reply": {"handler": "$event", "args": [true], "delayMs": 25}}` runs a handler; `{"error": …}` fails an async call; `"sequence": […]` consumes one script per call. Mocking a host library needs `--profile <dir>` or `--library <manifest.json>`.

A Loom mock file uses blocks with the same fields:

<!-- fragment -->
```loom
scenario "default" {
    state(text: "", status: "idle")
}
scenario "dark" {
    theme("dark")
    actions([["tap": "send"], ["advance": 25]])
}
```

## Screenshots

`loomc shot my.screen.loom [--scenario name] [--dark] out.png` renders at 2×. `loomc shot my.screen.loom --all shots/` renders the default and every scenario in the light and dark themes (a scenario that sets `theme` once) as `my.screen-<scenario>[-dark].png`, so every picture comes from the same sources.

- Shots draw Loom's layers and the native controls in the order the app paints them: native views (text fields, search fields) above Loom's layers, except subtrees marked `.aboveNatives()`. A dialog over a text field needs `.aboveNatives()` in the app and in shots.
- A `TextField` shows its text or placeholder; a `SearchField` its icon and placeholder but not its typed text. Host images and media are not drawn; glass is drawn in software.
- Pinned `.sticky()` rows draw above the rows they cover; overlays draw in the scenario that opens them.
- Look at every PNG: a shot can pass while the layout is wrong. Render every scenario that shows a state the tests check (empty, error, dialog open) in both themes.
- AppKit may print `Connection Invalid error for service com.apple.hiservices-xpcservice`; it is harmless when the exit code is 0.
