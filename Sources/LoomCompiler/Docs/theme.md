# Theme: colours and fonts

The colour tokens with their light and dark values, colour values and modifiers, and the font styles. Read it before you pick a colour or a font.

[Colour tokens](#colour-tokens) · [Colour modifiers](#colour-modifiers) · [Font styles](#font-styles)

## Colour tokens

Colours are theme tokens (`.accent`, `.secondary`, `.card`, …) or `"#rrggbb"`/`"#rrggbbaa"`. The engine's default theme defines these tokens; a host theme may add tokens or change values, and `loomc docs reference` lists the ones in effect.

| Token | Light | Dark | Use |
|---|---|---|---|
| `text` | `#000000` | `#ffffff` | Primary text and icons |
| `secondary` | `#8e8e93` | `#8e8e93` | Captions, section headers and footers |
| `muted` | `#6e6e73` | `#98989d` | Muted text, darker than `secondary` |
| `accent` | `#2481cc` | `#3e88f7` | Buttons, links, selection, progress fill |
| `accentText` | `#ffffff` | `#ffffff` | Text on `accent` |
| `background` | `#ffffff` | `#1c1c1e` | The page |
| `groupedBackground` | `#f4f4f5` | `#1c1c1e` | The page behind cards |
| `card` | `#ffffff` | `#242426` | Card surface |
| `surface` | `#f4f4f5` | `#2c2c2e` | Inset fields, list section headers, secondary buttons |
| `separator` | `#e3e3e8` | `#3a3a3c` | Dividers and default borders |
| `track` | `#e5e5ea` | `#3a3a3c` | Slider, progress and switch tracks |
| `overlay` | `#000000` at 40 % | `#000000` at 60 % | The scrim under a dialog |
| `red`, `green`, `orange`, `blue`, `yellow` | system | system | Status colours; `red` for destructive actions |
| `purple`, `pink`, `gray`, `teal`, `indigo` | system | system | Accents and charts |
| `white`, `black`, `clear` | fixed | fixed | `clear` is fully transparent |

An unknown token or a malformed hex literal is a strict lint: an error in `loomc check`, a warning elsewhere, with the nearest known names. Standalone `loomc` checks names against this table; with a host profile only hex literals are checked, because the host may add tokens at run time.

## Colour modifiers

- Every colour modifier (`color`, `background`/`fill`, `border`, `tint`, `pressColor`) takes `opacity: 0…1`: `.background(.accent, opacity: 0.12)` is a tinted fill that follows the theme's accent, `.border(.red, 1, opacity: 0.3)`.
- `light:` and `dark:` give a colour per theme: `.color(light: "#1c1c1e", dark: "#f2f2f7")`. Each side is a token or a literal; the renderer picks the side when it draws, so a theme switch needs no relayout.
- The same as expression functions, usable anywhere a colour goes (ternaries, records, gradient lists): `color(.accent, opacity: 0.12)`, `color(light: "#ffd166", dark: "#7a5a00", opacity: 0.5)`, `hsl(210, 60, 45)` and `hsl(h, s, l, a)` (CSS: hue in degrees, saturation and lightness in percent, alpha 0…1). With constant arguments they fold at compile time.
- A colour value is a string: `"accent@0.12"` is a token with an opacity, `"#ffffff|#1c1c1e"` a light|dark pair. `"red.darker"` and `"accent.lighter"` darken or lighten a token (HSB brightness ×0.85 / ×1.15). A colour string has at most 64 characters and one `|`, and opacity is clamped to 0…1, so untrusted documents still reach only tokens and literals.

### background, fill, color, foreground

`background(.token)` (alias `fill`) for the surface, `color(.token)` (alias `foreground`) for text, icons and strokes.

### tint

`tint(.token)` for controls (switch track, slider, progress).

## Font styles

`font(.style)` takes a theme style; `font(size: 15, weight: .semibold)` sets a size and weight directly. The engine's default theme defines:

| Style | Size | Weight |
|---|---|---|
| `largeTitle` | 26 | bold |
| `title` | 20 | semibold |
| `title2` | 17 | semibold |
| `headline` | 15 | semibold |
| `body` | 13 | regular |
| `callout` | 12 | regular |
| `subheadline` | 12 | regular |
| `caption` | 11 | regular |
| `footnote` | 10 | regular |

A host theme may add styles (such as `row`); `loomc docs reference` lists the ones in effect. An unknown style is a strict lint like an unknown colour token.
