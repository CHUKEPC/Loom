# Screens, overrides and signing

How a host ships compiled screens, how a `.loom` override replaces one at run time, and how overrides are signed. Read it when you embed Loom screens in a host, edit a screen live, or decide which files a running app may load. The types are in LoomUI: `LoomScreenResolver`, `LoomOverrideWatcher`, `LoomOverrideCompileCache` and `LoomOverrideSigner`.

## Bundled screens

A host compiles its screens from `.loom` source when it builds and ships the resulting `.loomb` documents as resources, so nothing compiles at run time. The `.loom` source is read only to write the override template (`<id>.default.loom`).

## The contract

The `state` slots a screen declares are its contract with the host:
- the host writes them (`LoomRuntime.set(_:_:)`, or its screen controller's setter);
- the screen's `emit(...)` events come back to the host (`LoomView.onEmit`, or `LoomRuntimeDelegate.loomRuntime(_:emitted:args:)`).

An override must declare every state slot of the bundled screen (`LoomScreenResolver.contractViolation(_:against:)`); otherwise it is rejected with `missing state: …` and the bundled screen is shown. It may add slots of its own.

## Overrides

An override is `<overrides>/<id>.loom` in a folder the host chooses, normally only in Debug builds. Ids match `LoomScreenResolver.isValidScreenId(_:)`. A `components.loom` file in the same folder is appended to the prelude of every screen, so shared components can be changed in one place.

```swift
var resolver = LoomScreenResolver(directory: overridesFolder, prelude: prelude, signer: signer, requireSignatures: !isDebug)
resolver.libraries = hostLibraries
resolver.overrideTrust = .user
let (document, origin) = resolver.resolve(id: "settings.main", bundled: bundledDocument)
```

`resolve(id:bundled:)` returns the document to show and its `LoomScreenOrigin`: `.bundled`, `.override(url)` or `.rejectedOverride(url, reason)`. An override is rejected, and the bundled document returned, when:
- the file is not `.loom` source (`only .loom source files are accepted`; a `<id>.loomb` in the folder is always rejected);
- `requireSignatures` is on and the signature is missing, wrong or cannot be checked;
- it does not compile, or calls a library function above `overrideTrust` (default `.user`);
- it breaks the state contract.

`writeOverride(id:source:)`, `removeOverride(id:)` and `writeComponents(_:)` write and remove files (and their signatures). `writeOverride(id:binary:)` always throws. `exportDefault(id:source:)` writes `<id>.default.loom` only when its content differs from what is there.

## Live reload

- `LoomOverrideWatcher.shared(folder)` is one watcher per folder for the whole process; there is no per-view watcher or polling. Every screen host subscribes to its id (`subscribe(id:_:)`) when it is created, so screens reload whether or not they are on screen.
- The watcher ignores `*.default.loom`, coalesces bursts of file events (`coalescing`, 0.15 s) and compares file contents, so only screens whose override changed are notified. A `components.loom` change notifies every screen.
- Overrides compile off the main thread into `LoomOverrideCompileCache`, keyed by the file's bytes, the prelude and the trust. `start(warm:)` compiles every override present at launch in the background, so opening a screen whose override did not change compiles nothing.
- A screen applies a new document on the main thread and keeps its state. An edit that fails to compile or is rejected keeps the document on screen; deleting the override brings back the bundled screen.
- Release builds should create no override folder and no watcher.

## Signing

- **Sidecars.** Every override written through `LoomScreenResolver` with a `signer` gets a `<file>.sig` sidecar: the hex HMAC-SHA256, with the tag `loom-override-v1`, of the file name (id and extension) and the file's exact bytes. This covers `<id>.loom` and `components.loom`. A writer without a key removes any stale sidecar.
- **Key.** `LoomOverrideSigner(key:)` takes a closure that returns the install's key (at least 32 bytes, `LoomOverrideSigner.keyLength`), for example from the Keychain. It is called only when an override is read or written, and the key is then kept in memory.
- **Strict mode.** With `requireSignatures = true`, an unsigned file, a changed file, a signature copied from another screen or a missing key is rejected, and the bundled screen is shown, so no other process can swap the UI. Hosts should require signatures outside Debug.
- **Debug default.** With `requireSignatures = false`, unsigned files load, so hand edits and `loomc tool loom_write_screen` keep working. `signature(of:)` returns `.signed`, `.unsigned`, `.mismatch` or `.noKey`, so an editor can label an unsigned override.
- A signature never makes a `.loomb` loadable.

## Rules and pitfalls

- Keep every state slot of the bundled screen when you edit an override, or it will not load. Renaming a slot is removing one.
- Overrides run at `overrideTrust` (`.user` by default), not at the bundled screen's app trust: app-only library calls and custom `shader` blocks are rejected unless the host raises the trust for its own developer folder ([security.md](security.md)).
- Only `.loom` source is accepted from the override folder; compiled `.loomb` files are never read from there.
- Below app trust a runtime that exceeds a limit sets `LoomRuntime.exceeded`. A host should then drop the override and show the bundled screen until the file changes ([security.md](security.md#runtime-limits)).
