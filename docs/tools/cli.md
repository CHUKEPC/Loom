# Loom developer CLI

`loomc`: compile, check, test, screenshot, inspect, profile and replay Loom documents without a host app, plus fixture tests and mock scenarios. Read it to verify a document from a terminal or CI, or to write tests for a screen. The editor's matching panes are in [editor.md](editor.md).

```sh
swift build -c release --product loomc
export PATH="$(swift build -c release --show-bin-path):$PATH"
loomc new screen demo.send              # demo.send.loom, demo.send.test.loom, demo.send.mock.json
loomc check demo.send.loom              # compile, lint, validate the sidecars
loomc test demo.send.loom               # run the fixture tests
loomc shot demo.send.loom --scenario dark out.png
loomc shot demo.send.loom --all shots/  # every scenario, light and dark
loomc tree demo.send.loom               # kind, id, frame and text of every element
loomc profile demo.send.loom
```

Build `loomc` with `swift build -c release --product loomc` and put `$(swift build -c release --show-bin-path)` on `PATH` (the [Devkit](../../Devkit/README.md) shows the setup). The commands use Loom and AppKit without a host app, an account or a preview window. `loomc --help` lists the developer commands; `loomc` with no arguments lists the lower-level ones.

On its own, `loomc` runs the engine's profile: no prelude components, only engine libraries, the engine's default theme. A host adds its prelude, libraries and strings with its own profile, either by wrapping `loomc` in its own executable or through `--profile <dir>`. `loomc export-profile <dir>` writes the active profile (prelude, prelude docs, library manifests, `profile.json`) as data so other tools can load it.

| Command | What it runs |
|---|---|
| `loomc new screen demo.send` | Writes a document, test and mock JSON in the current directory, or in the folder of a path (`screens/demo.send`). `component` writes a reusable component with a preview. `plugin` also writes a Swift `LoomViewPlugin` skeleton with an `install` property for the host to call during startup. |
| `loomc check [screen\|file\|dir]` | Compiles sources, reports compiler lint warnings, checks literal localization keys against the host's English strings when its profile has them, and validates sidecars. A directory is recursive. With no path and a `--repo`, it checks every screen of that repository. |
| `loomc test <screen\|file\|dir> [--filter text] [--scenario name]` | Runs matching cases in isolated views. A directory is recursive. A file can be the test fixture or its screen. A filter is a case-insensitive substring of the test name. |
| `loomc shot <screen> [--scenario name] [--dark] out.png` | Renders the view at 2× and writes the PNG. The report contains the path, dimensions, scenario and theme. `--all <dir>` instead renders the default and every scenario of the mock file in the light and dark themes into `<dir>` as `<screen>-<scenario>[-dark].png`. |
| `loomc tree <screen> [--scenario name]` | Prints every element after the scenario's actions: kind, id, frame in viewport points and text, indented by depth, and `tappable` when a tap reaches it. With `--json`, the same as records. |
| `loomc profile <screen> [--scenario name]` | Measures synchronous opening, updating and eight fixed 37 pt scroll steps with a main-thread instruction counter. |
| `loomc run <screen> [--scenario name] --journal out.json` | Opens the view, replays the scenario's actions, and writes a bounded, ordered runtime journal. It needs a build with runtime hooks: a Debug build (`swift build --product loomc`) or `-Xswiftc -DLOOM_DIAGNOSTICS`. |
| `loomc find <visible text> --repo <path>` | Matches the host's English strings and localization keys, then shows referring Loom files, Swift hosts and library candidates. The search ranks prefix matches first, then matches with all words in the key, then matches that also need the value. Within each group shorter keys come first, with ties sorted by key. It needs a repository and a host profile whose tooling names the strings file and host sources. |
| `loomc docs [topic]` | Lists topics or prints the requested topic. `loomc docs Toggle` prints one entry, `loomc docs lists sticky` one section, `loomc docs search scroll bottom` the lines that contain every word, in any order. With `--repo`, `loomc docs cli` prints that checkout's copy of this guide. |

Scaffolding a screen and looking up developer CLI documentation (including `docs --json` and `docs cli`) do not load the host localization catalog or build the runtime library registry.

Lower-level commands:

| Command | What it runs |
|---|---|
| `loomc input.loom [-o output.loomb] [--dump]` | Compiles one document at app trust to its binary form and checks that it decodes with the bundled limits; `--dump` prints the decoded document. `--host-prelude` adds the active profile's prelude and libraries, and `--profile <dir>`, `--prelude <file.loom>` and `--library <manifest.json>` (repeatable) supply them explicitly. With `--skip-modules`, a module file (no views) reports `module` instead of failing. |
| `loomc export-profile <dir>` | Writes the active host profile as data. |
| `loomc tools` / `loomc tool <name> ['<json>']` | Lists the `loom_*` agent tools as JSON schemas, or runs one and prints its JSON result ([agents.md](../../Sources/LoomCompiler/Docs/agents.md)). `--repo <path>`, `--overrides <dir>` and `--out <dir>` set the repository, the overrides folder and where renders go. |
| `loomc fuzz [--seconds N] [--seed S] [--targets …] [--out dir]` | Fuzzes the decoder, compiler, VM, runtime and payload parsers in child processes and saves the input of every crash or hang. `loomc fuzz-run <target> <seed> <iteration> 1` replays one case. |

Each `loomc tool` invocation discovers bundled screen IDs and paths once, on its first screen lookup. It reads source, bytecode, and override files when needed.

When several screens match a localization query, `find` scans each shared package source directory once. Each screen lists references from its own package first, followed by references from the configured host source directories.

A screen argument can be a filename, or with `--repo <path>` the id of a screen in that repository (`packages/<package>/Sources/<target>/Loom/<id>.loom`, such as `settings.main`). Each developer command accepts `--json` and exits nonzero on failure. JSON output is one object with an `ok` field. A compiler warning is reported without failing the command. `check`, `test`, `shot`, `tree`, `profile` and `run` also take:

| Flag | Meaning |
|---|---|
| `--trust untrusted\|user\|app` | The trust the document compiles and runs at; default `app`. Use the trust your host will give the document (plugins `user`, widgets `untrusted`). |
| `--profile <dir>` | A host profile written by `loomc export-profile`: its prelude, libraries and strings. |
| `--library <manifest.json>` | Extra library declarations, for offline mocks of host functions (`{"name", "summary", "functions": [{"name", "parameters", "optional", "kind", "access", "summary"}]}`; the [Devkit widget template](../../Devkit/Templates/widget) has one). |

## Tests, mock files and screenshots

`loomc test` runs `<screen>.test.loom`; `loomc shot`, `loomc tree` and `loomc run` use the scenarios of `<screen>.mock.json`. The test commands (`tap`, `menu`, `key`, `scroll`, `swipe`, `move`, `advance`, …), what a test body may contain, the mock file format and what headless screenshots draw are in the `testing` topic: `loomc docs testing` ([testing.md](../../Sources/LoomCompiler/Docs/testing.md)). The [Devkit widget template](../../Devkit/Templates/widget) has a complete document with a test and a scenario file, and the [recipes](../../Sources/LoomCompiler/Docs/recipes) folder has three complete screens with tests and mock files.

## Profile and journal in the editor

Choose a scenario from the preview toolbar. **Live state** restores the editor's initial host state. **Profile → Measure preview** produces the same open, update, and scroll report as the CLI, at the current preview size. A profile uses the scenario's `update` patch, or changes the first eligible scalar slot if no patch is supplied. A zero scroll distance means there was no visible scrollable range. Diagnostics are collected in a separate pass from instruction counts and elapsed time. Element counts group repeated instances by ID or document node when an ID is absent. The memory delta is process physical footprint. Milliseconds and memory can vary with system load.

The editor **Journal** tab shows calls, replies, state changes, events and errors as they happen. `loomc run --journal` writes the same records as JSON, with a sequence and per-call durations in milliseconds. Source emissions have their own result rows. The journal uses the runtime's secure-slot redactor. The editor keeps the rendered text for overlapping entries in its latest 500-record window and formats new entries on refresh. Runtime hooks compile into Debug builds and builds with `LOOM_DIAGNOSTICS`; a normal Release build omits them.

## Rules and pitfalls

- Default trust is `app`. Check and test plugins with `--trust user` and widgets with `--trust untrusted`, or calls the host will reject pass locally.
- Give every element a test or a shot touches an `.id`; tests address elements only by id.
- Lazy rows that are not realised do not exist for `element(…)`; `scroll(…)` them into range first.
- Without a host profile only engine libraries are declared. Pass `--library <manifest.json>` (or the host's `--profile <dir>`) when a document imports host libraries, or check, test and mocks fail with `unknown library` or `unknown mocked library function`.
- Use `advance(ms)` for anything timed (timers, async replies, `delayMs`); tests never wait on the wall clock.
- Headless shots draw native text fields with their text or placeholder (a search field without its typed text), above Loom's layers as a host does; give an overlay that must cover them `.aboveNatives()`. Host images and media are missing, and glass is drawn in software.
- AppKit may print `Connection Invalid error for service com.apple.hiservices-xpcservice` on stderr during `test`; it is harmless when the exit code is 0.
- `profile` numbers vary with machine load; compare runs of the same build side by side rather than against a fixed number.
