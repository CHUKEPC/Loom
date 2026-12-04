# Building Loom UI as an agent

You can read, write, test and show Loom screens and components with the Loom tools. A host can expose them to an in-app agent; the same tools run on the command line as `loomc tool <name> '<json>'`, and `loomc tools` prints their JSON schemas.

## Tools

| Tool | What it does |
|---|---|
| `loom_docs {topic?}` | This documentation (also `loomc docs <topic>`). Without a topic it lists the topics; see below for what `topic` accepts. |
| `loom_strings {query, limit?}` | Searches the host's localisation keys and their English text (20 results by default), so you can use `l10n("Key")` instead of hard-coded text. |
| `loom_list_screens {}` | The screens the host has, with origin (`bundled` or `override`). |
| `loom_read_screen {id}` | The screen's current source and its state contract. |
| `loom_check {source, id?}` or `{id, edits}` | Compiles without rendering and returns errors with line, column and the line's text. With an `id`, it also checks the contract against that screen and returns a diff against its current source; with `edits` instead of `source`, it checks the screen with the edits applied. |
| `loom_render {source or id, edits?, state?, width?, height?, theme?, actions?}` | Renders to a PNG (400x700 by default) and returns its path, the element tree (kind, text, frame), the events emitted and timings. The actions are `{"tap": "text or id"}`, `{"set": {"slot": value}}` and `{"scroll": dy}`, applied in order. |
| `loom_write_screen {id, source, request?}` | Checks, then installs the screen as an override; nothing is installed while there are errors or a broken contract. The running screen updates live. When the host requires signatures, the tool signs the file, and files other programs write into the override folder are ignored. Pass `request`, the user's wish, so the change can follow newer screens. |
| `loom_edit_screen {id, edits, request?, dry_run?}` | Applies exact replacements `[{"old": text, "new": text}]` to the screen's current source (the override, else the bundled screen), checks the result like `loom_write_screen` and installs it. Each `old` must occur exactly once; the edits apply in order, all or none. Returns a short diff or the errors; `dry_run` only checks. |
| `loom_revert_screen {id}` | Removes the override; the bundled screen comes back. |
| `loom_version {}` | When the host tracks versions: its flavour, build, revision and ABI, and every override with its request, a diff against the base it was made for, the base now, whether it is shown, and its state (`current`, `reapplied`, `pending`, `failed`). |
| `loom_pending_changes {failed?, reason?, retry?}` | Overrides that could not follow a newer bundled screen, with the request, the old diff and the reason. Redo one with `loom_read_screen` (now the new screen) and `loom_write_screen`; `failed` marks a redo failed, `retry` queues a failed one again. |
| `loom_read_components {}` | The user component library (`components.loom`) and the host prelude's shared constants with their values (`constants`, with `user` when the library changes one). |
| `loom_write_components {source, dry_run?}` | Checks and replaces the library: constant (`let pageInset = 24`) and component declarations only. A later definition wins, so a constant or component here replaces the prelude's in every override and, when the host recompiles its screens with the library, in every screen that isn't locked or sensitive. Changing a shared constant is the way to change spacing everywhere. `dry_run` returns the diff without writing. |
| `loom_revert_components {}` | Removes the library; every screen uses the host prelude again. |
| `loom_demo {source or id, title?}` | Opens the editor with a live preview, so the user can see and try the result. |

`loom_docs` takes a topic (`start`, `state`, `lists`, `testing`, …), a topic and a heading (`"lists sticky"`), a view, modifier or function name (`"Toggle"`, `"reveal"`), or `"search <text>"`.
Three topics are generated: `reference` (every view, property, function and component the running engine knows, plus the host's colour tokens, fonts and images), `libraries` (every library function with its kind and access) and `prelude` (the host's components; empty without a host).

## Workflow

1. Read `loom_docs start`, then `loom_docs state`, then the topic for your task (`start` has the task index); `loom_docs recipes` shows three complex screens built from the primitives. Use `loom_docs reference` and `loom_docs libraries` for exact names, `loom_docs prelude` for the host's components (host only), and `loom_docs <Name>` for one entry.
2. Read the screen you are changing (`loom_read_screen`). Keep every `state` slot.
3. Edit and check until there are no errors: for a small change, `loom_edit_screen` with `dry_run` (or `loom_check` with `id` and `edits`) sends only the change; send the whole source only when most of the screen changes.
4. Render with realistic state (`loom_render`), look at the PNG, and tap through the flows with actions. Render the dark theme too.
5. Show the user (`loom_demo`) and ask before installing. Then call `loom_edit_screen` without `dry_run`, or `loom_write_screen`. Revert when asked.

## Rules

- Use theme tokens, prelude components (host only; standalone `loomc` has none) and `l10n` keys. Keep geometry on whole points.
- Write components for anything used twice (`loom_write_components`). To change spacing on every screen, redefine the prelude constant (`loom_read_components` lists them) instead of editing screens one by one.
- Never remove state slots or change event names the host handles; the host relies on them.
- Overrides and agent documents run at `user` trust: functions with `app` access and custom `shader` blocks don't compile there.
- Screens should be fast: avoid deep nesting where a prelude row exists, and use `List` for long collections.
