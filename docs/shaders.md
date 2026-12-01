# Shaders

How Metal shaders reach a Loom view: the built-in shaders every document may use, `shader` blocks in app documents, `.metal` files in a Swift package, the trust rules and how shaded views render. Read it before adding a visual effect with `.shader`, `.colorEffect`, `.distortionEffect`, `.layerEffect` or `MetalView`. The authoring guide (macros, `u.args`, the built-in table) is [Sources/LoomCompiler/Docs/shaders.md](../Sources/LoomCompiler/Docs/shaders.md), also printed by `loomc docs shaders`.

```loom
shader glowPulse """
LOOM_COLOR_EFFECT(glowPulse) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
"""

Text("Premium").padding(8).background("accent").cornerRadius(8).colorEffect("glowPulse", "gold", animated: true)
```

## Where shaders come from

| Source | Who may use it | Compiled |
|---|---|---|
| Built-ins: `identity`, `grayscale`, `tint`, `shimmer`, `noise`, `wave`, `ripple`, `pixellate`, `glow`, `aurora`, `gradient` | Every document, including untrusted ones | Shipped in LoomUI's metallib |
| A top-level `shader name """ … """` block | App-trust documents only | Ahead of time by `loomc`, or at load from the source in the document |
| A `.metal` file in a Swift package, registered with `LoomShaders.register(bundle: .module)` | Documents rendered at app trust | By SwiftPM or Xcode into the package's `default.metallib` |

A name is looked up in the document's own library, then in registered package libraries, then as `loom_<name>` among the built-ins. An unknown name, or no Metal device, shows the plain view.

## Shader blocks

- The compiler checks that the block defines `LOOM_COLOR_EFFECT(name)`, `LOOM_DISTORTION_EFFECT(name)`, `LOOM_LAYER_EFFECT(name)` or `LOOM_FILL(name)` with the block's own name; that each call's kind matches (`MetalView` needs `LOOM_FILL`, `.colorEffect` a colour effect, and so on; `.shader` takes any effect); that a call passes no more arguments than the body reads; and that literal colours and numbers go where the body reads `loom_color(u.args[i])` or a number. It stores the source in `meta["shaders"]`.
- `loomc` compiles the blocks with `xcrun metal` and `metallib`, embeds the library in the `.loomb` (`meta["shaderLibrary"]`) and reports the first Metal error at its `.loom` line. A document shipped this way compiles nothing at run time.
- A document that carries only source (an app-trusted development override) compiles it at load with Metal's out-of-process compiler (`makeLibrary(source:)`); its views stay plain until the library is ready.
- Each document has its own library, keyed by a hash of its program, so two documents may use the same shader name. At most 16 document libraries are kept, least recently used first out.

## Package shaders

Write the function in a `.metal` file in your package's target, with the same macros from `Sources/LoomUI/Shaders/LoomShaderHeader.metal` (include it by a path relative to your file):

```metal
#include "LoomShaderHeader.metal"

LOOM_COLOR_EFFECT(premium_glow) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
```

Call `LoomShaders.register(bundle: .module)` once before a screen uses it, then `.colorEffect("premium_glow", "gold", animated: true)`.

## How shaded views render

- One shared `MTLDevice`, command queue and pipeline cache, created on first use.
- A shaded element always has its own layer. Its children render into a detached source layer; its own background, border and contents are held aside while it is shaded, and a `CAMetalLayer` shows the result. Shadow, mask, blur, opacity and transforms stay on the element's layer and apply to the output.
- The content is captured with `render(in:)` only when the subtree's layers change, including when asynchronous text or images arrive. A static shader drops its input texture after drawing, and keeps it once its arguments start changing so later changes redraw without a new capture.
- Arguments bind to state: a change redraws the shader and never relayouts. Drawing is on demand and presented in the same Core Animation transaction as the layer tree, so geometry and content change in the same frame.
- Animated shaders (`animated: true`) tick from one shared display link, only while their window is visible, and pause when occluded, in Low Power Mode and with Reduce Motion. Nothing runs at rest.
- `MetalView` output is clipped to the view's `cornerRadius`.
- Native controls (switches, text fields, hosted media) are views above the layer tree and are never shaded.

## Watchdog

Each draw reads the command buffer's GPU time. Three frames in a row over budget, 8 ms at app trust and 2 ms below it, switch that shader off for that library and show the plain view.

## Benchmark

`swift run -c release loombench` at the repository root runs the same wave shader over the same card in Loom (`.shader("wave", animated: true)`) and in SwiftUI (`.layerEffect` in a `TimelineView(.animation)`), with one card and with six, animated and static, each in a fresh process.

## Rules and pitfalls

- Custom Metal needs app trust at compile time and at render time. In user and untrusted documents a `shader` block is a compile error, and `.shader` accepts only the built-in names.
- Below app trust every numeric shader argument is clamped to ±64.
- `u.time` advances only with `animated: true`.
- Return premultiplied colours; `loom_color(u.args[i])` premultiplies a colour argument for you.
- A shader that is too slow is switched off silently (see [Watchdog](#watchdog)); check the GPU time before shipping a heavy effect.
