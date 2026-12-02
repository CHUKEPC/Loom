# Charts

The native `Chart`, `ChartPreview` and `ChartLegend` elements: their parameters, the columnar data they take, how they render and decimate, axes, zoom, colours and accessibility. Read it when a document needs a line, bar, area, percent, step or pie chart. Charts are drawn by the engine on Core Animation layers and work in any document, at any trust.

```loom
state data = ["x": [1704067200.0, 1704153600.0, 1704240000.0], "series": [
    ["id": "y0", "name": "Joined", "color": "#34C759", "darkColor": "#30D158", "values": [120.0, 145.0, 130.0]],
    ["id": "y1", "name": "Left", "color": "#FF3B30", "darkColor": "#FF453A", "values": [20.0, 35.0, 25.0]]
]]
state range = [0.0, 1.0]
state visible = ["y0", "y1"]

VStack(spacing: 8) {
    Chart(type: .line, series: data.series, x: data.x, range: $range, visible: $visible)
        .height(250)
    ChartPreview(type: .line, series: data.series, x: data.x, range: $range, visible: $visible, minRange: 0.05)
        .height(48)
    ChartLegend(series: data.series, visible: $visible)
}
```

The plot aligns each series to the final axis order before producing its block summaries. Samples past an explicit axis are discarded, and missing samples are filled with zero. Equal X coordinates keep their input order.

## Elements

A chart is three elements that share state through `$range` and `$visible` bindings: the plot (`Chart`), the range selector (`ChartPreview`) and the series legend (`ChartLegend`). A host prelude can compose them into one card component. Every parameter below is shown with its default.

### `Chart`

The interactive plot: canvas, axes, gridlines, the date-range header, the zoom-out control, hover indicators, the tooltip and an optional loading or error placeholder.

```loom
state data = ["x": [1704067200.0, 1704153600.0], "series": [["id": "y0", "name": "Joined", "color": "#34C759", "values": [120.0, 145.0]], ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [20.0, 35.0]]]]
state range = [0.0, 1.0]
state visible = ["y0", "y1"]

Chart(
    type: .line,
    series: data.series,
    x: data.x,
    range: $range,
    visible: $visible,
    dualAxis: false,
    xFormat: .auto,
    currency: "",
    rate: 0.0,
    zoomable: false,
    zoomed: false,
    zoomToPie: false,
    header: true,
    title: "",
    style: .glass,
    animated: true,
    loading: false,
    skeletonSeries: 0,
    error: "",
    minRange: 0.05
)
    .height(250)
    .onZoom { emit("zoom", x, index) }
    .onZoomOut { emit("zoomOut") }
```

| `type` | Draws |
|---|---|
| `.line` | Antialiased polylines, 2 pt stroke, round joins and caps |
| `.area` | Polylines with a vertical gradient fill under each curve (30% → 0% alpha) |
| `.stackedArea` | Unnormalised stacked ribbons from 0 |
| `.bars` | Grouped, side-by-side bars per X bucket |
| `.stackedBars` | Contiguous stacked bars spanning `[x - barWidth, x]`; hover highlights the column and dims the rest |
| `.percent` | 100% stacked area with `0, 25, 50, 75, 100` ticks and a percentage plus raw value tooltip; can zoom into a 7-day `.pie` with `zoomToPie: true` |
| `.step` | Horizontal-then-vertical steps; with `dualAxis: true` the crosshair aligns to midpoints |
| `.pie` | Proportional slices of each series' sum over the visible range, `%` labels on slices of 4.5% or more, radial pop-out on hover |

Options, passed as individual parameters (as above) or as one `options:` record such as `options: ["dualAxis": true]`:

| Option | Meaning |
|---|---|
| `dualAxis: Bool` (`false`) | Independent left and right Y axes coloured by series 0 and 1, with aligned tick counts |
| `xFormat: .auto \| .day \| .hour \| .minutes5 \| .timeOfDay` (`.auto`) | X tick and header format; `.timeOfDay` treats X as hours `0…23`, labels `H:00` and has no range header |
| `currency: "" \| "TON" \| "XTR"`, `rate: Double` | Formats the left axis as TON (`value / 1e9` with a diamond glyph) or XTR (a star glyph) and adds a right axis in `~$` at `rate` |
| `zoomable: Bool` | Shows a detail chevron in the tooltip and fires `.onZoom` |
| `zoomed: Bool` | Shows the Zoom Out pill in the header, which fires `.onZoomOut` |
| `zoomToPie: Bool` | Built-in zoom from `.percent` into a 7-day `.pie`, with no host round trip |
| `header: Bool` (`true`), `title: String` (`""`) | The header; an empty title shows the formatted date range |
| `style: .glass \| .classic \| .glassFill` (`.glass`) | Chrome style |
| `animated: Bool` (`true`) | Animate visibility, axis and range changes |
| `loading: Bool`, `skeletonSeries: Int` | A shimmer skeleton, 308 pt plus the legend height |
| `error: String` | A centred status message, 338 pt tall |
| `strings: Record` | Localised `zoomOut`, `total`, `all`, `revenueTon`, `revenueXtr` |
| `paged: Bool` | Single-step snapping for zoomed pie ranges |
| `minRange: Double` | The smallest selectable fraction of the X domain |

Actions:
- `.onZoom { … }` gets `x` (a `Double`: Unix seconds or the X coordinate) and `index` (`Int`).
- `.onZoomOut { … }` has no parameters; it runs when the Zoom Out pill is clicked.

### A compact chart in a card

One series, no header and a fixed height. `range:` and `visible:` are optional.

```loom
state series = [["id": "y0", "name": "Orders", "color": "#2481cc", "values": [3.0, 5.0, 2.0, 6.0, 4.0, 7.0, 5.0]]]
state x = [1704067200.0, 1704153600.0, 1704240000.0, 1704326400.0, 1704412800.0, 1704499200.0, 1704585600.0]

VStack(spacing: 8, alignment: .leading) {
    Text("This week").font(.headline)
    Chart(type: .bars, series: series, x: x, header: false).height(140)
}.padding(12).background(.card).cornerRadius(10)
```

### `ChartPreview`

A 48 pt range selector below the plot: a mini-plot over the whole `[0, 1]` domain, dimmed side masks and a selection window with resize handles.

```loom
state data = ["x": [1704067200.0, 1704153600.0], "series": [["id": "y0", "name": "Joined", "color": "#34C759", "values": [120.0, 145.0]], ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [20.0, 35.0]]]]
state range = [0.0, 1.0]
state visible = ["y0", "y1"]

ChartPreview(
    type: .line,
    series: data.series,
    x: data.x,
    range: $range,
    visible: $visible,
    dualAxis: false,
    style: .glass,
    minRange: 0.05,
    paged: false
)
    .height(48)
```

- Dragging a handle (25 pt hit zone) resizes the window, never below `minRange`.
- Dragging the middle pans the window within `[0, 1]`.
- Double-clicking resets the window to `[0, 1]`.
- Writing `$range` changes only the chart range, so it causes no layout pass.

### `ChartLegend`

A wrapping row of toggleable series pills.

```loom
state data = ["x": [1704067200.0, 1704153600.0], "series": [["id": "y0", "name": "Joined", "color": "#34C759", "values": [120.0, 145.0]], ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [20.0, 35.0]]]]
state visible = ["y0", "y1"]

ChartLegend(
    series: data.series,
    visible: $visible,
    style: .glass,
    animated: true
)
```

- With one series or none the legend is 0 pt tall. Otherwise pills are 30 pt tall, `ceil(text width at 14 pt medium + 40)` wide, with 8 pt spacing and 16 pt side padding.
- A click toggles a series; trying to hide the last visible one shakes the pill.
- A long press (0.4 s) shows only that series, or all series again if it already was the only one.
- Writing `$visible` changes only the visible set, so it causes no layout pass.

## Data model

Charts take columnar arrays rather than a record per point, so 10,000+ points stay small in the value tree (see the value limits in [security.md](security.md#runtime-limits)) and copy and compare cheaply through shared array storage. The data is a record with `x`, a list of numbers (Unix seconds, or hours `0…23` with `xFormat: .timeOfDay`), and `series`, a list of records:

| Field | Meaning |
|---|---|
| `id` | Stable series id; `$visible` holds these |
| `name` | Legend and tooltip label |
| `color` | Light-theme colour, `#RRGGBB` or a theme token |
| `darkColor` | Dark-theme colour; falls back to `color` |
| `values` | One number per `x` |

- A host publishes X coordinates (Unix seconds, or hours of the day) and one numeric list per series. Republishing the same arrays reuses their storage.
- Up to 256 series. Non-finite samples are normalised, X coordinates are sorted together with their series values, and extreme finite coordinates are bounded before plotting. The legend reads only the series metadata.
- Derived data is cached by the identity of the `x` and `series` storage, so a cache hit on a range drag, hover scrub or legend toggle checks the two retained inputs in constant time. Changing a series or its samples creates new array storage and invalidates the cached data.
- A series of more than 256 points gets a min/max table over blocks of 64 samples when it loads, so a Y-range query scans block extremes plus the partial blocks at its ends.

## Rendering

- **Range changes.** Dragging moves the preview handles and the plot directly. A bound range writes one state slot, and a range-only update repaints without reconfiguring series or measuring the tree. Other readers of that state update normally.
- **Layers.** Axis rules and glyph images have their own layers: moving X ticks repositions glyph layers, and the Y axis redraws only when its scale changes. Hover redraws only the overlay and moves the tooltip; the plot and axes are untouched unless a bar or pie highlight changes. The preview caches one image over `[0, 1]` and moves only its selection layers. The legend keeps its pill layers across range changes.
- **Bar hover.** Moving between bars reuses the series paths while the data, viewport, and visibility weights match. Loom computes highlight rectangles for the hovered bucket from its stored position.
- **Windowing and decimation.** The visible index window comes from a binary search, with one extra point on each side for clean clipping. Dense line, area and step plots keep the minimum and maximum of each backing-pixel column in sample order, plus the window's end points; sparse plots keep every sample. Bars and stacked areas bound their bucket count to the plot width.
- **Off-main geometry.** A worker builds the next frame's paths into reused buffers while the current frame stays on screen, with one frame in flight and one pending range. The main thread presents the finished geometry and the matching axes together.
- **Animation.** Series visibility, Y bounds, axis cross-fades, bar dimming, pie pop-out and the reveal clip animate on the frame clock (220 ms, ease-out cubic). When every target has settled, or with Reduce Motion or `animated: false`, the clock stops, so an idle chart costs nothing. The loading skeleton is a Core Animation gradient with a shape mask and does no per-frame work on the main thread.

## Axes, formatting and zoom

- **Y axis.** The tick interval comes from the visible value span and an 85 pt target spacing, using steps of `8, 5, 2.5, 2, 1 × 10^k`. The upper bound has no label. Values group thousands with a space and switch to `K` at 10,000 and `M` at 1,000,000.
- **Dual Y axes.** Each axis has its own interval and its series' colour; both use the larger tick count so gridlines align.
- **Percent.** Fixed `0, 25, 50, 75, 100` ticks.
- **Currency.** The left axis shows TON (`value / 1e9`, up to nine trimmed decimals, a diamond icon) or XTR (a decimal and a star icon). The right axis shows the converted value with a `~$` prefix and one or three decimals.
- **X axis.** A power-of-two stride anchored to the last sample, with 50 pt spacing for daily labels and 40 pt for intraday ones. Ticks read `MMM d` or `HH:mm` in the system time zone. Headers and tooltips use Foundation's medium and full date styles; single-day range titles use UTC day boundaries.
- **Host zoom** (`.step`, or any chart with `zoomable: true` and `.onZoom`). Clicking the hovered point or the tooltip fires `.onZoom` with `x` and `index`. The host loads the detail data, and the document swaps `series`, `x` and `xFormat` and sets `zoomed: true`. Zoom Out fires `.onZoomOut`.
- **Built-in percent → pie zoom** (`type: .percent`, `zoomToPie: true`). Clicking a day shows that day's pie and a local preview of up to seven days around it, snapping one day at a time. Zooming out restores the previous range. A shared `$range` keeps the overview range while the pie is shown.

## Colours

Chart chrome takes its colours from the theme (`text`, `secondary`, `accent`, `card`, `background`, `separator`, `surface`, `track`, `isDark`); nothing is hard-coded per app theme.

| Role | Light | Dark |
|---|---|---|
| Gridlines | `#182D3B` at 10% | `#8596AB` at 20% |
| Baseline | `#182D3B` at 35% | `#BACCE1` at 45% |
| Axis labels | `secondary` | `secondary` |
| Header title | `text`, 14 pt bold | `text`, 14 pt bold |
| Hover line | `separator` | `separator` |
| Tooltip | `card` or a glass backdrop with a hairline border | the same |
| Preview side tint | `track` at 64% | `track` at 64% |
| Preview frame | Blue-grey stroke, light handles | Blue-grey stroke, dark handles |
| Legend pill, on | Series `color` fill, white text, glass sheen | Series `darkColor` fill, white text, glass sheen |
| Legend pill, off | Clear fill, series `color` border and text | Clear fill, series `darkColor` border and text |
| Series | `color` | `darkColor`, falling back to `color` |

## Accessibility

- `Chart` is an image with a summary: the title, the number of visible series, the range bounds and the hovered value.
- `ChartPreview` is a slider with a percentage range and actions to shorten, lengthen or reset the period. A pie detail adds Previous and Next.
- `ChartLegend` exposes each pill as a checkbox (value 1 or 0) named after its series.

## Rules and pitfalls

- Keep `values` the same length as `x`; samples are paired by index.
- Pass data as columns, not as a list of point records: per-point records cost a value node each and hit the value limits long before a chart's natural size.
- `$visible` must list series `id`s; an id that is not in `series` is ignored, and the legend never lets the last visible series be hidden.
- `$range` is a fraction of the X domain (`[0.0, 1.0]` is everything), not X values. `minRange` bounds how far it can shrink.
- Writing `$range` or `$visible` causes no layout pass, so bind them freely; changing `series` or `x` reconfigures the chart.
- At most 256 series are drawn.
- Republish the same arrays when nothing changed; caches are keyed by array identity, so rebuilding equal arrays costs a cache miss.
