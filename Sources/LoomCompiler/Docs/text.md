# Text

Fonts, line height, truncation, alignment, selection, markdown, spans from code and from data, a search highlight, inline images and emoji, spoilers and animated counters. Read it when a `Text` needs more than a string and a font style; the font styles themselves are in the `theme` topic.

[Rules](#rules) · [Font and lines](#font-and-lines) · [Markdown](#markdown) · [Spans](#spans) · [Counters and rolling digits](#counters-and-rolling-digits) · [Secret text](#secret-text) · [Text field properties](#text-field-properties)

## Rules

1. Font, colour and line height inherit from containers: set them once on a parent.
2. A `Text` is as wide as its text and wraps when offered less; `lineLimit(n)` truncates after n lines.
3. A `Text` box includes the line spacing below its last line; don't pad it to compensate.
4. Rich text is either `markdown()` on a string or spans: `Text { Span(…) }` in code, `Text(spans: list)` from data.
5. Spans cannot hold `if` or `for`; build the list in an expression and pass `Text(spans: …)`.
6. `contentTransition` animates a change of text (the `animation` topic); `counter()` animates digits.
7. Strings count characters: `count`, `substring` and `lineLimit` work on what the user sees (the `stdlib` topic).

## Font and lines

### font

`font(.style)` with the theme styles (`.title`, `.body`, `.caption`, …), or `font(size: 13, weight: .medium)`. The single properties are `fontSize` and `fontWeight`.

### fontDesign

`fontDesign(.rounded)` (also `font(size: 20, weight: .bold, design: .rounded)`; `.serif`, `.monospaced`, `.default`) sets the system font's design.

### lineHeight

`lineHeight(1.4)` makes every line box 1.4 × the font size tall, and `lineHeight(points: 20)` (`lineHeightPoints`) 20 pt, with the extra space split above and below the glyphs as in CSS. It inherits like `font`.

### bold, monospaced, lineLimit

`bold()`, `italic()`, `monospaced()` (SF Mono; `monospaced("digits")` keeps the system font with equal-width digits), `lineLimit(n)` (`lines`), `textAlign(.leading/.center/.trailing)`, `strikethrough()`, `underline()`.

### selectable

`selectable()` lets the user select the text (drag, double click for a word, triple click for a paragraph) and copy it with Cmd+C; `selectable("all")` selects the whole text on a double click.

### lineBreak

`lineBreak(.middle)` (`truncation`) puts the ellipsis in the middle of the last line (a file name keeps its ending); `.head` puts it first, `.tail` is the default. `lineBreak(.balance)` never truncates and wraps lines to even widths.

### firstLineIndent

`firstLineIndent(points)` reserves space before the first line.

### Text box height

A `Text` box is `lines × (lineHeight + spacing)` tall, the interline spacing added after the last line too (13 pt: 16 per line, 15 pt: 19, 18 pt: 23). With `lineHeight(…)` it is exactly its lines.

## Markdown

### markdown

`markdown()` on a `Text` reads `**bold**` and `[label](target)`. Links are drawn in the `link` colour and run the nearest `onLink` with `url` (the `input` topic).

    Text("Read the **terms** and [privacy policy](https://example.com/privacy)").markdown().onLink { emit("open", url) }

- `markdown("medium")` sets the weight of bold runs; `markdown(["weight": "medium", "color": "text"])` also their colour; `markdown("links")` reads only links.
- `markdown(.rich)` adds `` `code` ``, `~~strike~~`, `*italic*` and `||spoiler||`; `\` escapes a marker.
- On `Text(spans:)` it reads the markers inside each span, keeping the span's style.

## Spans

### Spans

`Text { Span("Run "); Span("npm i").code(); Span(" now").bold().color(.red) }` · `Text(spans: list)`

- A span takes `bold()`, `italic()`, `fontWeight`/`weight`, `font(size:weight:)`, `fontSize`, `monospaced()`, `rounded()`, `code()`, `color(…)`, `background(…)`, `strikethrough()`, `underline()`, `spoiler()`, `emoji(id)`, `image(name)` and `link(target)`.
- From data, `Text(spans: item.parts)` takes a list of records with the fields `text`, `weight`, `italic`, `mono`, `rounded`, `code`, `size`, `color`, `background`, `backgroundPadding`, `block`, `strike`, `underline`, `spoiler`, `emoji`, `image`, `link` and `quote`.
- The paragraph is one text layout: spans add no layers or elements, and tests read only the plain `text`. At most 512 spans.

### Search highlight

Split the text around the query and style the match:

```loom
state name = "Sakura Foxes"
state query = "fox"
func at(text, q) = q == "" ? -1 : indexOf(lower(text), q)
func parts(text, q) = at(text, q) < 0 ? [["text": text]] : [
    ["text": substring(text, 0, at(text, q))],
    ["text": substring(text, at(text, q), at(text, q) + count(q)), "color": "accent", "background": "accent@0.15", "backgroundPadding": 0],
    ["text": substring(text, at(text, q) + count(q))]
]
Text(spans: parts(name, lower(query))).id("title")
```

`indexOf` gives the index of the first match, in characters. A span `background` is a rounded fill that adds 4 pt on each side; inside a word that opens a gap, so a highlight sets `backgroundPadding: 0` (`.background(c, padding: 0)` on a `Span`, 0…16 pt), which keeps the word's width.

### Block backgrounds and quotes

A span record with `background` and `block: true` joins neighbouring block runs of that colour into one rounded shape around their lines; give the `Text` 5 pt of padding. A record with `quote: ["id": "q1", "color": .accent]` makes its run a block quote with a bar on its leading edge. Geometry: the `metrics` topic.

### Inline images, emoji and spoilers

`Span("#").image("icon.x")` draws a theme image inside the sentence. `Span("👍").emoji(fileId)` keeps the emoji's place for a custom emoji the host's image source draws (the `hosting` topic). `||hidden||` with `markdown(.rich)`, or `Span("…").spoiler()`, hides the glyphs under animated dust until a click reveals them.

## Counters and rolling digits

### counter

`Text("\(count)").counter()` animates only the characters that change: the old digit rises and fades while the new one comes up, digits go up when the number grows and down when it shrinks (`counter(reversed: true)` flips that). `counter(count: "12")` animates only that part of a longer text. The first value does not animate.

### roll

`Text(…).roll(pending:, at:, duration: 0.42, delay: 0, turns: 2)` rolls a one-line text's digits up from zero once, starting at the media-clock time `at` (`pending: true` shows the zero state and waits). Several texts started from one clock stay in step.

## Secret text

### secretText

`Text("").secretText("name")` draws text the host holds instead of text in the document: a recovery phrase word or any other secret that must not enter a state slot, a binding, an action argument or a dump. The host sets it with `LoomView.setSecretText(_:for:)` (`nil` removes it) before or after the view shows; the `Text` lays out and redraws with it, and its own string is ignored.
- The text never enters the document, its values or its state; `loomc`, the agent tree, the automation tools and the demo replay see a secure view with no text.
- VoiceOver reads the visible text; with VoiceOver off the accessibility tree has none.
- The text is not shared with other views' text caches and goes away with the view.
- Only a plain `Text` takes it; every other view, and a `Text` with `selectable()`, `markdown()` or spans, is a compile error.

## Text field properties

### text, secure, placeholderLines

`text("…")` is the text of a `Text`; `image("name")` the name of an `Image`; `placeholder("…")` belongs to a `TextField`. `secure()` makes a `TextField` a password field; `limit(n)` is its hard character limit (0: none). `placeholderLines(n)` lets an empty field's placeholder wrap onto up to n lines (0: as many as it needs) and keeps that height with text.

### value, minValue, maxValue

`value`, `minValue` (`min`) and `maxValue` (`max`) belong to sliders and progress; `step` is a slider's keyboard and VoiceOver step.
