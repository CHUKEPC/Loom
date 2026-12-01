# Building plugins and widgets on Loom

A Loom plugin or widget is a set of `.loom` source documents. A host app compiles them, checks every library call against the trust it gives you, and renders them with native Core Animation layers. You ship source, never compiled bytecode. This kit covers writing those documents against the engine alone, checking them the way a host will, and testing them without a host.

## The trust model

Every document runs at one of three trust levels, chosen by the host and never by the document:

| Trust | Who gets it | What it may call |
|---|---|---|
| `untrusted` | Documents from outside sources, such as attachments and previews | `public` library functions; inline SVG only; curated shaders only |
| `user` | Installed plugins and widgets | `public` and `user` functions; inline SVG only; curated shaders only |
| `app` | Screens compiled into the host app | Every function the host declares, SVG files, custom Metal shaders |

The rules a host follows, and that your plugin can rely on:

- **Source only.** A host accepts `.loom` source as UTF-8 text and compiles it itself, in a separate sandboxed process, at the trust it chose. It never loads an external `.loomb`, whatever its name or signature. Compiled bytecode from `loomc -o` is for your own tests and benchmarks.
- **Library calls are checked three times.** The compiler rejects a call above the document's trust, the host validates the decoded document against its library declarations (`LoomLibraries.violation(_:trust:)`), and the runtime binds only the functions the host granted to that instance. A host typically answers an ungranted async call with the error `"denied"`.
- **Values are data.** A document cannot reach Swift reflection, Objective-C, dynamic loading, native code, the filesystem, the network or processes. Everything it does goes through the host's library functions, and the host validates their arguments.
- **Work is bounded.** The engine caps what a less trusted document can do (`LoomRuntimeLimits` in `Sources/LoomCore/Limits.swift`):

| Limit | Value |
|---|---|
| Source file | 1 MiB |
| Live state (logical size, all values) | 16 MiB; one string 1 MiB; nesting depth 32 |
| Live sources (`state x from lib.source()`) | 32 per document |
| Work per action turn / per frame | 1,000,000 / 4,000,000 work units |
| Pending `await` calls | 8 untrusted, 32 user; each times out within 60 s |
| JSON in and out | 64 KiB, nesting 24, 8,192 values |
| Regular expressions | a bounded state machine without backtracking |
| Live elements | 100,000 per view |

Hosts add their own limits on top (sessions, read rates, panel sizes); their documentation lists them. A document that exceeds a limit stops its current turn, reports the error through the runtime, and keeps the changes made before it.

## Build the tools

```sh
swift build -c release --product loomc
export PATH="$(swift build -c release --show-bin-path):$PATH"
loomc docs                # topics embedded in the binary: start, state, language, layout, lists, testing, …
loomc docs start          # what Loom is, the build loop, the rules (also Sources/LoomCompiler/Docs/start.md)
loomc docs search scroll bottom   # every line of the docs that contains all the words, in any order
```

`loomc` works from any folder. It needs no host app, account or network.

## Write a widget

Start from [Templates/widget](Templates/widget), or scaffold one with `loomc new screen my.widget`. A document is one file named after its id, with optional sidecars beside it:

| File | What it is |
|---|---|
| `counter.loom` | The document: `title`, `meta`, `import`s, `state` slots and one root view |
| `counter.test.loom` | Fixture tests: `test "…" { tap("plus"); expect(element("value").text == "1") }` |
| `counter.mock.json` | Scenarios: initial state, theme, size, scripted library replies, actions to replay |
| `host.json` | A library manifest: the host functions the widget calls, with their kind and access |

Libraries are the only way out of a document. `import host` makes `host.share(text)` callable; the manifest says it is a `public` action, so it passes at every trust. Declare a function `user` or `app` and the check fails at a lower trust, as it would in the host. When the host publishes its profile (its prelude components and every library it declares, written by its build of `loomc export-profile <dir>`), check against that instead of a hand-written manifest.

Tests drive the rendered view: `tap` and `menu` (at the element's centre or at `x:`, `y:` in it), `select`, `swipe`, `move`, `type`, `focus`, `key` (with `shift+`, `cmd+`, `option+`, `ctrl+`), `scroll`, `handle`, `set(slot: value)`, `scenario("name")`, and `advance(ms)` for mocked async work and timers. `expect(…)` takes any Loom expression; `expectCall("host.share", args: [...])` and `expectEvent("name")` count calls and emitted events. Library calls never reach a real host in tests: unscripted actions are recorded, and a scenario's `"libraries"` block scripts sources, replies and async results.

## The check workflow

```sh
Devkit/loom-check.sh Devkit/Templates/widget --library Devkit/Templates/widget/host.json
Devkit/loom-check.sh path/to/plugin --profile path/to/host-profile          # against a host's exported profile
Devkit/loom-check.sh path/to/plugin --trust untrusted --library host.json    # as an attachment preview
```

It builds `loomc` from this checkout once (or uses `LOOMC=<path>`), then runs:

1. `loomc check <folder> --trust user …`: compiles every document at the given trust, reports lint warnings, rejects library calls above that trust, and validates each `.mock.json` scenario against its document.
2. `loomc test <folder> --trust user …`: runs every `.test.loom` case in an isolated view at the same trust.

It exits non-zero when anything fails, so it can gate a commit or a CI job. Add `--json` for one machine-readable object per step. The same commands take one document instead of a folder, `loomc shot <file> --scenario dark out.png` renders a scenario to a PNG at 2×, `loomc shot <file> --all <dir>` renders every scenario in light and dark, and `loomc tree <file>` prints the element tree with frames and texts.

In CI on a macOS runner with access to this repository:

```yaml
- uses: actions/checkout@v4
  with: {repository: TelegramMessenger/Loom, path: loom, ssh-key: "${{ secrets.LOOM_DEPLOY_KEY }}"}
- run: loom/Devkit/loom-check.sh plugin --profile host-profile
```

## Hosting documents

A host that runs third-party documents keeps these parts on its side:

- Compile with `LoomCompiler.compile(source, prelude:, libraries:, trust:)` in a process without file, network or account access, with a deadline and a bounded reply. `LoomUI` never links the compiler: install your client in `LoomCompilation.compile` (tools and tests call `LoomCompilation.useInProcessCompiler()`).
- Decode what comes back with `Document(data:limits:)` and render with `LoomView(document:context:trust:)`. The default trust of a `LoomView` is `.untrusted`.
- Declare library functions with the lowest access that is safe, implement them to treat every argument as untrusted data, and bind only the functions an instance was granted.
- Never accept bytecode from outside the app bundle or your own compiler process.
- Parse plugin archives, metadata and signatures in an App Sandbox helper with `LoomAssetServer` and `LoomCMSVerifierServer`, and read their replies through `LoomAssetClient`, which checks them again.

## Further reading

- [start](../Sources/LoomCompiler/Docs/start.md), [state](../Sources/LoomCompiler/Docs/state.md) and [language](../Sources/LoomCompiler/Docs/language.md): the model, state and actions, components, modules, types and `await`
- [testing](../Sources/LoomCompiler/Docs/testing.md): test commands, mock files and scenarios, screenshots and the element tree
- [recipes](../Sources/LoomCompiler/Docs/recipes.md): three complete screens with their tests and mock files
- [agents](../Sources/LoomCompiler/Docs/agents.md): the agent tools, also available as `loomc tool <name> '<json>'`
- [security](../docs/security.md): trust levels, grants and runtime limits in full
- `loomc docs reference`: every view, modifier, token, font and image name
