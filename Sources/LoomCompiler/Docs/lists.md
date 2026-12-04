# Lists and scroll

Lazy lists and grids, keys, scroll views and their offset, scrolling from an action, sections and sticky headers, paging, swipe actions and reordering. Read it before you show more than a handful of rows or anything that scrolls.

[Rules](#rules) · [A searchable, sectioned list](#a-searchable-sectioned-list) · [Scroll views](#scroll-views) · [Loops and keys](#loops-and-keys) · [Lazy lists and grids](#lazy-lists-and-grids) ·
[Sections and sticky headers](#sections-and-sticky-headers) · [What stays put when a list changes](#what-stays-put-when-a-list-changes) · [Paging and swipe actions](#paging-and-swipe-actions) · [Reordering](#reordering)

## Rules

1. A lazy list is `ScrollView { List { for item in items key item.id { … } } }`. Give the `ScrollView` a height: `.grow()` in a `VStack`, or a `frame(height:)`.
2. A `List` creates rows that come within 1.5 viewports of the visible area and releases rows more than 4 viewports away; a `LazyGrid` keeps 1.5. A row that is not created does not exist for tests (`element(…)`), and `scroll.to` creates it first.
3. Key every loop over records (`key item.id`): a key keeps a row's state and layers across changes and lets inserts, removals and moves animate. Without `key`, records are keyed by their `id` field, else by position.
4. A `for` outside `List` and `LazyGrid` builds every row: bound it with `slice(items, 0, 50)` or use a `List`.
5. One loop iteration may produce several views. The row's top element is the outermost view an iteration produces; `.sticky`, `.section`, `.reveal`, `.moveDisabled` and the row's `.id` go on it.
6. Section headers come from comparing an item with the previous one (`i == 0 || key(item) != key(list[i - 1])`) or from header records in the data; either takes `.sticky()`.
7. `ScrollView(offset: $y)` and `.geometry($g)` read the scroll position; `scroll.to` and `scroll.toOffset` change it. Writing `y` does not scroll.
8. On every update the scroll view keeps an anchor row where it was, so content on screen does not jump.
9. Inserted, removed and moved rows animate when the change is made in `withAnimation` and the row has a `.transition`, such as `"grow@0.9|shrink@0.9"` (the `animation` topic, Lists and structure). Rows that appear by scrolling never animate.
10. Large data comes from the host or from `"state"` in the mock file, not from a `state` initialiser.

## A searchable, sectioned list

A search field, letter sections, a lazy keyed list, swipe Delete and an empty state. The contacts come from the mock file.

```loom
state contacts = []
state query = ""

func matches(c, q) = q == "" || contains(lower(c.name), q)
func remove(id) { contacts = filter(contacts, c => c.id != id) }

VStack(spacing: 0) {
    let q = lower(trim(query))
    let found = filter(contacts, c => matches(c, q))
    SearchField("Search", text: $query).id("search").padding(12)
    if count(found) == 0 {
        VStack(spacing: 8) { Spacer(); Text("No results").font(.headline).id("empty"); Spacer() }.fillWidth().grow()
    } else {
        ScrollView {
            List(spacing: 0) {
                for c, i in found key c.id {
                    if i == 0 || substring(c.name, 0, 1) != substring(found[i - 1].name, 0, 1) {
                        Text(substring(c.name, 0, 1)).font(.caption).bold().color(.secondary)
                            .padding(h: 16, v: 6).fillWidth().background(.surface).id("section-\(substring(c.name, 0, 1))")
                    }
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(.accent, opacity: 0.15)
                            Text(substring(c.name, 0, 1)).bold().color(.accent)
                        }.frame(width: 36, height: 36)
                        VStack(spacing: 2, alignment: .leading) {
                            Text(c.name)
                            Text(c.status).font(.caption).color(.secondary)
                        }
                        Spacer()
                    }.padding(h: 16, v: 8).fillWidth().background(.card).id("row-\(c.id)")
                        .reveal(trailing: [["id": "delete", "title": "Delete", "color": .red, "destructive": true, "fill": true]]) {
                            if action == "delete" { remove(c.id) }
                        }
                }
            }
        }.grow().id("list")
    }
}.background(.card)
```

Tests: `type("search", "uma")` filters; `swipe("row-2", "delete")` runs the swipe action; `!element("row-300").exists` shows the list is lazy.

## Scroll views

### ScrollView

`ScrollView { … }` · `ScrollView(.horizontal) { … }` · `ScrollView(anchor: .bottom)` · `ScrollView(offset: $y)`

Also written `Scroll`.

A scroll container, vertical by default. A fling's momentum runs on the render server, so busy document code doesn't stutter it; the offset, `.loadMore` and lazy rows still follow every frame.
- `ScrollView(anchor: .bottom)` is a chat-like scroll view: it opens at the bottom, puts short content at the bottom, and stays pinned to the bottom while the user is there, also when rows are appended or grow. A user scroll that leaves the bottom unpins it.
- `ScrollView(.horizontal)` lays its children out left to right; `reveal: "id"` keeps that child visible (the `metrics` topic, Horizontal scroll views).
- `.elastic("top")` picks the edges that rubber-band: `"both"` (default), `"top"`, `"bottom"`, `"none"`. A stretched edge is a real offset (negative above the top), so a pull-to-refresh can read it.
- `.scrollIndicators(false)` hides the vertical indicator: no knob is drawn and the 12 pt scroller strip at the trailing edge takes no hover, click or drag. `.scrollIndicators()` is the default; a bool state toggles it. Scrolling, `.elastic` and `.loadMore` are unaffected.
- `.bendsBottom()` curves the rows away as they scroll over the bottom edge, like paper over a rounded ledge. It only changes the drawing of the last 21 pt; layout, hit testing and scrolling are unaffected. Only a vertical ScrollView takes it, and where the system can't draw it the edge stays flat.
- `.contentInsets(top: 136, bottom: 20)` keeps the first row 136 pt below the top and the last 20 pt above the bottom, so a list scrolls under a header or a bar and still rests clear of it; either side may be left out. The values may be state, so a bar that grows moves the content with it. Only a vertical ScrollView takes it, and each ScrollView of a document has its own.
- `.scrollerInsets(top: 136, bottom: 20)` shortens the track of the vertical indicator by those amounts; pair it with `.contentInsets` of the same values so the knob stays beside the visible rows.

**Reading the offset.** `ScrollView(offset: $y)` writes the offset in points (from the top, or from the leading edge when horizontal) into `y` on every scroll step and after every layout, in the same update as the scroll, so a header can follow it with no animation:

    state y = 0
    VStack(spacing: 0) {
        Rect().fill(.card).frame(height: 200 - 144 * clamp(y / 140, 0, 1)).fillWidth().id("header")
        ScrollView(offset: $y) { List { for r in rows key r.id { Row(r) } } }.grow().id("feed")
    }

`.geometry($g)` on a ScrollView writes its extents: `g.width`, `g.height` (the viewport), `g.x`, `g.y` (the offsets), `g.contentWidth`, `g.contentHeight`, `g.fromBottom` and `g.fromTrailing` (how far the end is). `.onChange { … }` on it runs after each value it writes, with `newValue`: `.onChange { if g.fromBottom < 40 { unread = 0 } }`.

**Scrolling from an action.** `import scroll`, then:

| Call | Scrolls |
|---|---|
| `scroll.to("feed", "bottom")` | the ScrollView with that id to an edge: `"top"`, `"bottom"`, `"leading"`, `"trailing"` |
| `scroll.to("row-42", "center")` | the nearest ScrollView around that view: `"nearest"` (default, only as far as needed), `"top"`, `"center"`, `"bottom"` |
| `scroll.toOffset("feed", 0)` | to an offset in points |

They animate unless the third argument is `false`, and run after the action's changes are laid out, so a row the action appends can be the target; a lazy row that is not created yet is created first. `scroll.to(id, "bottom")` on a `ScrollView(anchor: .bottom)` pins it again.

    Button("Send") { rows.append(draft); scroll.to("thread", "bottom") }

### Pager

`Pager(selection: $page) { page; page; … }`

Swipeable pages, each as big as the pager. Only the selected page is rendered, plus a neighbour while a drag shows it; pages keep their state and scroll position. A horizontal trackpad drag moves the pages, and changing `selection` from an action slides to that page.
`onPage { actions }` runs with `position` (fractional while dragging) and `animated`; pair it with `Segments(position:)` for tabs that follow the drag. Tests set the slot with `set(page: 1)`.
A tab strip drawn over the pages gets `.blocksPaging()` so a swipe over the strip does not page them; `.swallowsScroll()` on an overlay root stops every wheel under it (the `input` topic, blocksPaging).

## Loops and keys

### if

`if cond { … } else if … { … } else { … }`. A branch switch removes and creates views; with an animated update and a `.transition` they animate (the `animation` topic).

### for

`for item in list { … }`, `for item, index in list key item.id { … }`, also `ForEach`.

- **Keys.** A stable `key` keeps rows and their state across changes and makes moves animate. Without `key`, records are keyed by their `id` field (else `key`), other items by position.
  A loop whose rows move or animate (an `offset`, `animation`, `transition`, `keyframes` or `matchedGeometry` in the row) over records without an id gets a warning; write `key item.<field>` with a field that stays the same, or `key i` to keep position keys on purpose.
- **Bounded loops.** Outside `List` and `LazyGrid` the linter wants a compile-time bound when the collection comes from state: a literal list, `slice(items, 0, 50)` with literal numbers, or `filter`, `map` or `sortBy` over one of those;
  otherwise `This for loop builds every row at once and its collection has no compile-time bound`. A top-level `let` holding a list literal that no action assigns is bounded; one that an action changes needs the bound too.
- **Order.** Outside lazy lists a reorder also restacks the rows' layers, so overlapping views draw in list order.

## Lazy lists and grids

### List

`List(spacing)`, `List(.horizontal, spacing:)`

Also written `LazyVStack`.

A lazy vertical list inside a `ScrollView`: rows are created near the viewport (see [Rules](#rules)) and measured as they come; a row not created yet is estimated from the rows measured so far, so `scrollOffset` after a long `scroll(…)` can differ from the distance asked for. `rowHeightHint: h` gives the estimate. `meta lazyMargin = 3` creates rows 3 viewports ahead instead of 1.5.
`List(.horizontal)` (also `HList`, `LazyHStack`) is the same along x inside a `ScrollView(.horizontal)`; sticky rows are vertical only.

### LazyGrid

`LazyGrid(columns:, spacing:, rowSpacing:, minCellWidth:, cellHeight:)`

Also written `LazyVGrid`.

    ScrollView { LazyGrid(columns: 3, spacing: 2) { for it in items key it.id { Tile(it).frame(width: "100%").aspect(1).id("tile-\(it.id)") } } }.grow()

A lazy, keyed grid. `columns: n` gives n equal columns (`LazyGrid(3)` is the same); `minCellWidth: w` fits as many columns of at least `w` as the width allows. `spacing` is the gap between columns (default 8), `rowSpacing` between rows (default `spacing`). A row is as tall as its tallest cell; `cellHeight: h` makes every cell `h` tall.
Each cell has its own key, so an insert or a delete moves only the following cells, and with an animated update they slide to their new slots. A row whose top element has `.section()` or `.sticky()` is a full-width header. `.onMove` drags cells in two dimensions. Use it instead of a `List` of chunked `HStack` rows; compute `columns` from `.geometry` for widths (the `layout` topic).

## Sections and sticky headers

### sticky

`.sticky(cond)` on a row's top element in a `List`'s `for` makes that row a section header that sticks to the top of the scroll view; the next header pushes it off. `.sticky()` is `.sticky(true)`; `.sticky("fixed")` pins without the push.
The condition is evaluated for every item, also rows not created, so keep it to the item's own fields. Clicks hit the pinned header; a test reads its pinned position in `element(id).frame.y`.

Comparing with the previous row (the headers follow a filter by themselves):

    for c, i in found key c.id {
        if i == 0 || c.day != found[i - 1].day { Text(c.day).bold().padding(h: 16, v: 6).fillWidth().background(.surface).sticky().id("day-\(c.day)") }
        Text(c.title).padding(h: 16, v: 10).fillWidth().id("row-\(c.id)")
    }

Header records in the data (every record has the same keys):

```loom
state rows = [["id": "h-a", "header": true, "title": "A"], ["id": 1, "header": false, "title": "Alex"], ["id": "h-b", "header": true, "title": "B"], ["id": 2, "header": false, "title": "Bella"]]

ScrollView {
    List(spacing: 0) {
        for row in rows key row.id {
            if row.header {
                Text(row.title).font(.caption).bold().color(.secondary).padding(h: 16, v: 6).fillWidth().background(.surface).sticky()
            } else {
                Text(row.title).padding(h: 16, v: 10).fillWidth().background(.card)
            }
        }
    }
}.grow()
```

With header records, a filter must drop the headers whose rows it removed.

### section

`.section(cond)` on a row's top element in a `LazyGrid`'s `for` makes that row a full-width section header: it ends the current grid row and the cells after it start in the first column. Add `.sticky()` to pin it.

### Collapsing a section

Keep the closed sections in a slot (`state closed = []`) and leave their rows out of the loop's list; with `withAnimation` and a row `.transition` the rows fold away:

    func flip(s) { withAnimation(0.25) { closed = contains(closed, s) ? filter(closed, x => x != s) : closed + [s] } }
    // inside the root view, before the List:
    let visible = filter(rows, r => r.header || !contains(closed, r.section))

For a short, eager section, `.clip()` and `.animation` on the card animate its height (the `animation` topic, Size changes).

## What stays put when a list changes

Before an update, every vertical scroll view picks an anchor and keeps it where it was:

| Before the update | Anchor | Effect |
|---|---|---|
| `ScrollView(anchor: .bottom)` at the bottom | the bottom edge | stays pinned; appended and growing rows push the content up |
| any other scroll view at offset 0 | the top edge | rows inserted at the top push the content down |
| anything else | the topmost visible row that kept its key | nothing on screen moves; rows above it absorb the change |

## Paging and swipe actions

### loadMore

`.loadMore(id: "items", threshold: 1500, hasMore: data.hasMore, loading: data.loading, token: count(data.rows))` on a `ScrollView`, or on a `List`, `VStack` or `LazyGrid` inside one

When the end of the scroll view comes within `threshold` pt (default 1500), the screen's `on loadMore(id) { … }` runs once. It runs again after the page lands: `token` changes or `loading` goes back to false. No call while `loading` or without `hasMore`; `enabled: false` turns it off. It pages only at the end. Tests call `handle("loadMore", args: ["items"])`.

### reveal

`.reveal(leading: [...], trailing: [...]) { … }` on a row's top element gives it swipe actions.

A horizontal trackpad swipe slides the row and shows the buttons on that side; a full swipe runs the outermost option. The block gets `action`, the option's id.
Options are records `["id": "pin", "title": l10n("…"), "icon": "icon.pin", "color": .green, "destructive": false, "fill": false]`: `fill: true` slides the row out (for an action that removes it). Tests run an option with `swipe("row-2", "delete")`, as a finished swipe does. More options and the geometry: the `metrics` topic.

## Reordering

### onMove

`for … key … { … }.onMove { … }` lets the user drag the loop's rows to reorder them. `onMove` is the only modifier a `for` takes.

```loom
state items = [["id": 1, "t": "A"], ["id": 2, "t": "B"], ["id": 3, "t": "C"], ["id": 4, "t": "D"]]
func moved(l, from, to) {
    let rest = slice(l, 0, from) + slice(l, from + 1, count(l))
    return slice(rest, 0, to) + [l[from]] + slice(rest, to, count(rest))
}
on move(from, to) { items = moved(items, from, to) }
ScrollView {
    List { for it in items key it.id { Text(it.t).padding(12).fillWidth().id("row-\(it.id)") }.onMove { emit("move", from, to) } }
}.grow()
```

- The block runs on drop with `from` and `to`: the row's index before the drag and its index in the final order. It does not run when the row lands where it started.
- The indexes are positions in the list the loop shows. A loop over a filtered list maps them back by id: `let a = shown[from].id`, `let b = shown[to].id`, then move `a` to the position of `b` in the full list.
- The new order holds until the list changes, so set the reordered list in the handler.
- A test cannot drag; it calls the handler: `handle("move", args: [0, 2])` leaves the ids as 2, 3, 1, 4.
- Draw a row's separator inside the row, so it moves with the row. In a horizontal `HStack` or `ScrollView(.horizontal)` the same drag runs along x; `.onMove(hold: true)` starts after a hold, as a tab strip does.

### moveDisabled

`.moveDisabled(cond)` on a row's top element keeps that row from lifting; a dragged row never lands in or across fixed rows. Keep every row in one loop.
