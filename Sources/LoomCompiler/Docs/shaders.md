# Shaders

Metal fragment functions that run over a view (`.shader`, `.colorEffect`, `.distortionEffect`, `.layerEffect`) or generate one (`MetalView`). Arguments bind to state: a change redraws the shader and never relayouts.

```swift
Text("Sale").padding(8).background(.accent).cornerRadius(8).colorEffect("shimmer", "#FFFFFF", 40, 2, animated: true)
MetalView("aurora", "accent", "#FF2D55", "#34C759", 0.5, animated: true).frame(width: 240, height: 120).cornerRadius(16)
```

## Trust

| Document trust | Shaders it may use | Numeric arguments | GPU budget per frame |
|---|---|---|---|
| `app` (screens the host ships, or a folder the host runs at app trust) | The 11 built-ins, its own `shader` blocks, and shaders the host registers from a package | Not clamped | 8 ms |
| `user` (overrides, agent documents) and `untrusted` (third-party widgets) | The 11 built-ins only | Clamped to ±64 | 2 ms |

- Custom Metal needs `app` trust at compile time and at render time. Below it, a `shader` block is a compile error, and so is a call to a name that is not a built-in.
- A shader that goes over its budget three frames in a row is switched off and the plain view is shown.
- With no Metal device, or an unknown name at run time, the view is drawn plain.

## Built-in shaders

| Name | Use with | Arguments |
|---|---|---|
| `identity` | `.shader` | none |
| `grayscale` | `.colorEffect` | amount 0…1 |
| `tint` | `.colorEffect` | colour, amount |
| `shimmer` | `.colorEffect`, `animated: true` | highlight colour, width, period |
| `noise` | `.colorEffect` | amount |
| `wave` | `.distortionEffect`, `animated: true` | amplitude, wavelength, speed |
| `ripple` | `.layerEffect`, `animated: true` | `[x, y, 1]` origin, amplitude, frequency, decay, speed, period |
| `pixellate` | `.layerEffect` | cell size |
| `glow` | `.layerEffect` | colour, radius, strength |
| `aurora` | `MetalView`, `animated: true` | three colours, speed |
| `gradient` | `MetalView` | two colours, angle in degrees |

## Writing your own (app trust only)

Put a `shader` block at the top level of the file, next to components. Write the function with one macro, named like the block:

```
shader glowPulse """
LOOM_COLOR_EFFECT(glowPulse) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
"""

Text("Premium").padding(8).background("accent").cornerRadius(8).colorEffect("glowPulse", "#FFD60A", animated: true)
```

| Macro | Body parameters | Returns | Use with |
|---|---|---|---|
| `LOOM_COLOR_EFFECT(name)` | `position`, `color` (the content pixel), `u` | `half4` | `.shader`, `.colorEffect` |
| `LOOM_DISTORTION_EFFECT(name)` | `position`, `u` | `float2`: where to sample the content | `.shader`, `.distortionEffect` |
| `LOOM_LAYER_EFFECT(name)` | `position`, `layer` (`layer.sample(p)`), `u` | `half4` | `.shader`, `.layerEffect` |
| `LOOM_FILL(name)` | `position`, `u` | `half4` | `MetalView` |

- `position` is in points from the top-left corner. `u.size` is the view size in points, `u.time` the seconds since the shader started (it advances only with `animated: true`), `u.scale` the backing scale.
- `u.args[i]` is argument `i` as a `float4`: a number is `(v, 0, 0, 0)`, a list `(a, b, c, d)`, and a colour token is straight RGBA. `loom_color(u.args[i])` premultiplies it. `loom_arg(u, i, fallback)` reads a number, using the fallback for 0.
- Return premultiplied colours. A block may hold helper functions and several macros; only the one named like the block is callable from Loom.
- A host can also register shaders from a `.metal` file in a Swift package (`LoomShaders.register(bundle: .module)`), written with the same macros from `LoomShaderHeader.metal`. They work in documents rendered at app trust.

## What the compiler checks

- The block defines `LOOM_…(name)` for its own name.
- The kind matches the call: `MetalView` needs `LOOM_FILL`, `.colorEffect` needs `LOOM_COLOR_EFFECT`, and so on. `.shader` takes any effect.
- A call passes no more arguments than the body reads (`u.args[i]`, `loom_arg(u, i, …)`). A literal number can't go where the body reads `loom_color(u.args[i])`, and a colour can't go where it reads a number.
- The Metal source compiles: `loom_check` and `loomc` report the first Metal error at its `.loom` line.
- Below app trust, a `shader` block or a name that is not a built-in is an error.

## How it ships

- `loomc` compiles the blocks ahead of time with `xcrun metal` and `metallib` and embeds the library in the `.loomb`, so a document shipped this way compiles nothing at run time.
- A document that carries only source (an app-trust development override) compiles it at load through Metal's out-of-process compiler. The view is plain until the library is ready.
- Each document has its own library, so two documents may use the same shader name.

## Pitfalls

- `u.time` stays at 0 without `animated: true`.
- Animated shaders tick only while their window is visible, and pause when occluded, in Low Power Mode and with Reduce Motion.
- Native controls (switches, text fields, hosted media) sit above the layer tree and are never shaded.
- A slow shader is switched off without an error; keep effects well under the budget.

More: [Shaders in the engine docs](../../../docs/shaders.md).
