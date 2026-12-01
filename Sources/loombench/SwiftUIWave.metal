#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 loom_bench_wave(float2 position, SwiftUI::Layer layer, float amplitude, float wavelength, float speed, float time) {
    return layer.sample(position + float2(0, sin(position.x / wavelength * 6.2831853 + time * speed) * amplitude));
}
