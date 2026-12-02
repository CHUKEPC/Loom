# Standard library

The built-in functions every document can call without an import: collections, numbers, strings, colours, localisation, formatting, regular expressions, JSON and dates. Read it when you need a helper; the lambda forms (`map`, `filter`, `sortBy`, …) are explained in the `language` topic.

[Built-in functions](#built-in-functions) · [Standard library](#standard-library) · [Locale and localization](#locale-and-localization) · [Typed JSON and dates](#typed-json-and-dates)

## Built-in functions

- Collections: `count` (`len`), `sum`, `sort` (`sorted`), `reverse` (`reversed`), `slice(list, from, to)`, `first`, `last`, `keys`, `contains`, `join(list, sep)`, `range(n)`, `filterEq(list, field, value)` (`where`: the records whose field equals the value; it works in tests, where lambdas don't), `removeAt(list, i)` (a copy without item `i`; an index outside the list returns it unchanged).
- Numbers: `min`, `max`, `abs`, `round`, `floor`, `ceil`, `fixed(n, digits)`, `compact(12345)` → `12.3K`, `hex(n)`.
- Colours: `color(c, opacity: o)`, `color(light: a, dark: b[, opacity: o])`, `hsl(h, s, l[, a])` (see Colour and surface).
- More numbers: `sin`, `cos`, `tan` (radians), `atan2(y, x)`, `pow(x, y)` (an integer for integer arguments), `sqrt` (nil below 0), `random(seed)` (a deterministic 0…1 number for an integer seed; `random(seed, n)` is an integer 0…n-1). The result is the same on every run, so a document can scatter or shuffle without a clock.
- Strings: `str` (`string`), `upper`, `lower`, `trim`, `isEmpty`, `count(text)` (characters as the user sees them: `count("😀a")` is 2), `substring(s, from, to)` in the same characters (`to` optional), `padStart(s, width, pad)` and `padEnd` (`pad` defaults to a space), `parseInt(value)`, `parseDouble(value)`.
- `utf16(text)` (`length`) is the length in UTF-16 units (`utf16("😀a")` is 3), as a host counts a length limit; it is not an index for `substring`.
- `contains(text, part)` is true when `part` is `""`. `indexOf(text, part, from)` is the character index of the first `part` at or after `from` (optional, default 0), or -1; on a list it finds an equal item.
- Localisation: `l10n("Key", args…)` (`tr`), `plural(n, "# file", "# files")`. With arguments, `l10n` fills `%1$@`, `%2$d` … by position, `%@` and `%d` in order and `{0}` by index in one pass (a filled value is never re-scanned), and turns `%%` into `%`.
  A host with its own localisation formatter receives the key and the arguments instead and may resolve plural forms: with a count, a `…_other` key can pick `_zero`/`_one`/`_few`/`_many` by the current language. The engine formatting above is the fallback for unknown keys and hosts without a formatter.

## Standard library

Functions can also use method syntax, for example `names.unique().join(", ")`.

| Use | Functions and examples |
| --- | --- |
| Transform collections | `map(items, x => x.title)`, `filter(items, x => x.active)`, `sort(items)`, `sortBy(items, x => x.title)`, `reduce(items, 0, (sum, x) => sum + x.count)` |
| Group and combine | `groupBy(items, x => x.section)` returns a record of lists keyed by the scalar key's string value. `unique([3, 1, 3])` keeps the first occurrence of each value. `zip([1, 2], ["a"])` returns `[[1, "a"]]`. `chunk([1, 2, 3], 2)` returns `[[1, 2], [3]]`. |
| Read collections | `first(items)`, `last(items)`, `contains(items, value)`, `slice(items, start, end)` with an exclusive end index. `first` and `last` of an empty list return `nil`. |
| Work with strings | `split("a,b", ",")`, `join(items, ", ")`, `trim(text)`, `replace(text, "old", "new")`, `padStart(text, 4, "0")`, `padEnd(text, 4)`, `upper(text)`, `lower(text)`, `contains(text, part)`, `startsWith(text, prefix)`, `endsWith(text, suffix)` |
| Format a template | `format("{0} of {1}", current, total)` substitutes zero-based placeholders. It also accepts `%@`, `%d`, positional `%1$@`, and `%%`. |
| Work with numbers | `min(a, b)`, `max(a, b)`, `clamp(value, 0, 100)`, `round(value)`, `abs(value)`, `pow(2, 8)`, `sqrt(16)` |
| Encode and identify | `sha256("abc")` returns lowercase SHA-256 hex. `base64(text)` and `base64Decode(encoded)` use UTF-8 and return `nil` for invalid Base64 or UTF-8. `uuid("inbox:42")` derives a stable version-8 UUID from the seed string. |
| Test a pattern | `regexMatches("ticket42", "^[a-z]+[0-9]+$")` returns a boolean, or `nil` for an unsupported pattern or an input over budget. `regexExtract(text, pattern, group?)` returns the first match (or a group of it), `regexFindAll(text, pattern, limit?, group?)` every match. |

`parseInt` and `parseDouble` skip trimming when the input starts and ends with printable nonspace ASCII. Other string inputs still trim whitespace and newlines before conversion.

A regex searches for a substring unless anchored. It supports literals, dot,
character classes and ranges, grouping, alternation, `^$`, `?*+`, and escapes such as `\\d`.
It runs without backtracking. The pattern limit is 128 UTF-8 bytes and the
input limit is 4,096 UTF-8 bytes. The product of their lengths plus one per
operand is limited to 65,536. Groups can nest up to 16 levels. Backreferences,
lookaround and counted repetition are not supported. Collection functions share the normal expression
budget, and string results are limited to 1 MiB.

## Locale and localization

```loom
state total = 1234.567
state price = 19.99
state messageTimestamp = 1700000000
state referenceTimestamp = 1700003600
state bytes = 1536000
state seconds = 125
state messages = []

Text(formatNumber(total, 2))
Text(formatCurrency(price, "USD"))
Text(formatDate(messageTimestamp, "dateTime"))
Text(relativeDate(messageTimestamp, referenceTimestamp))
Text(formatFileSize(bytes))
Text(formatDuration(seconds))
Text(l10nPlural("Inbox.Messages", count(messages)))
```

`formatNumber` accepts an optional maximum number of fractional digits.
`formatCurrency` takes a three-letter currency code. `formatFileSize` takes
bytes, and `formatDuration` takes elapsed seconds. `formatDate` and
`relativeDate` take Unix seconds. Absolute date styles are `short`, `medium`, `long`,
`time` and `dateTime`. Relative dates take an explicit reference time, so
the same input and locale give the same result. File sizes use decimal units.
`l10nPlural` resolves the catalog's `_other` key with the count as its first
argument. The host can supply language-specific plural rules through its
localization formatter. A plain lookup host falls back to `_one` and `_other`.
Locale-dependent calls use the rendering environment and run when evaluated.

## Typed JSON and dates

`jsonParse(text)` returns Loom data, or `nil` for invalid or oversized JSON.
`jsonEncode(value)` returns JSON text with sorted object keys, or `nil` for values
that exceed the parser's limits. `jsonDecode(text, Ticket)` checks named types at
run time, including nested lists and records. Required fields must be present,
optional fields may be absent or null, and extra fields fail the check. The
result has type `Ticket?`. Use `value?.field` and `??` to supply fallbacks.
Field chaining returns `nil` when its receiver is `nil`.

`jsonEncode` can write flat arrays of integers, booleans and null directly. The output limit is 65,536 UTF-8 bytes and the value budget is 8,192 values, including the list.

`dateParse(text)` returns `date?`. It accepts seconds with up to three fractional digits in the form
`2026-11-24T12:00:00Z` or `2026-11-24T16:00:00+04:00`. A `date` carries a
`seconds` field with the Unix timestamp. `dateFormat(date, zone?)` formats an
ISO timestamp. `dateDayRange(date, zone?)` returns two dates: the start of
the local day and the start of the next day. The interval includes the first
instant and excludes the second. A daylight-saving transition can produce
a day shorter or longer than 24 hours. Both functions default to UTC and
accept IANA zones such as `America/New_York`.

```loom
type Ticket { label: string, starts: string, notes: string? }
state input = "{\"label\":\"Review\",\"starts\":\"2026-11-24T12:00:00Z\"}"
VStack {
    let ticket = jsonDecode(input, Ticket)
    Text(ticket?.label ?? "Invalid ticket")
    Text(dateFormat(dateParse(ticket?.starts), "Asia/Dubai") ?? "Invalid date")
}
```
