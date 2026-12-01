#include "LoomShaderHeader.metal"

struct LoomVertexOut {
    float4 position [[position]];
};

vertex LoomVertexOut loom_shader_vertex(uint vid [[vertex_id]]) {
    float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    LoomVertexOut out;
    out.position = float4(corners[vid], 0, 1);
    return out;
}

LOOM_COLOR_EFFECT(loom_identity) {
    return color;
}

LOOM_COLOR_EFFECT(loom_grayscale) {
    half amount = half(clamp(u.args[0].x, 0.0, 1.0));
    half g = dot(color.rgb, half3(0.2126h, 0.7152h, 0.0722h));
    return half4(mix(color.rgb, half3(g), amount), color.a);
}

LOOM_COLOR_EFFECT(loom_tint) {
    half4 tint = loom_color(u.args[0]);
    half amount = half(clamp(loom_arg(u, 1, 1.0), 0.0, 1.0));
    return half4(mix(color.rgb, tint.rgb * color.a, amount), color.a);
}

LOOM_COLOR_EFFECT(loom_shimmer) {
    float period = loom_arg(u, 2, 1.6);
    float width = loom_arg(u, 1, 0.35);
    half4 highlight = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
    float slant = 0.3;
    float x = (position.x + position.y * slant) / max(1.0, u.size.x + u.size.y * slant);
    float t = fract(u.time / period) * (1.0 + 2.0 * width) - width;
    float k = 1.0 - smoothstep(0.0, width, abs(x - t));
    half3 rgb = min(color.rgb + highlight.rgb * half(k * 0.6) * color.a, half3(color.a));
    return half4(rgb, color.a);
}

LOOM_DISTORTION_EFFECT(loom_wave) {
    float amplitude = loom_arg(u, 0, 4.0);
    float wavelength = loom_arg(u, 1, 40.0);
    float speed = loom_arg(u, 2, 2.0);
    return position + float2(0, sin(position.x / wavelength * 6.2831853 + u.time * speed) * amplitude);
}

LOOM_LAYER_EFFECT(loom_ripple) {
    float2 origin = u.args[0].z > 0 ? u.args[0].xy : u.size * 0.5;
    float amplitude = loom_arg(u, 1, 12.0);
    float frequency = loom_arg(u, 2, 15.0);
    float decay = loom_arg(u, 3, 8.0);
    float speed = loom_arg(u, 4, 1200.0);
    float period = loom_arg(u, 5, 1.2);
    float elapsed = fmod(u.time, period);
    float distance = length(position - origin);
    float delay = distance / speed;
    float t = max(0.0, elapsed - delay);
    float rippleAmount = amplitude * sin(frequency * t) * exp(-decay * t);
    float2 n = distance > 0 ? normalize(position - origin) : float2(0);
    float2 newPosition = position + rippleAmount * n;
    half4 color = layer.sample(newPosition);
    color.rgb += 0.3h * half(rippleAmount / amplitude) * color.a;
    return half4(clamp(color.rgb, half3(0), half3(color.a)), color.a);
}

LOOM_LAYER_EFFECT(loom_pixellate) {
    float cell = loom_arg(u, 0, 6.0);
    float2 p = (floor(position / cell) + 0.5) * cell;
    return layer.sample(p);
}

LOOM_FILL(loom_aurora) {
    float2 uv = position / max(u.size, float2(1));
    float t = u.time * loom_arg(u, 3, 0.4);
    half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
    half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
    half4 c = u.args[2].w > 0 ? loom_color(u.args[2]) : half4(0.20h, 0.70h, 0.95h, 1.0h);
    float w1 = 0.5 + 0.5 * sin(uv.x * 3.1 + t * 1.3 + sin(uv.y * 2.3 + t));
    float w2 = 0.5 + 0.5 * sin(uv.y * 3.7 - t * 0.9 + sin(uv.x * 1.9 - t * 1.1));
    half4 m = mix(a, b, half(w1));
    return mix(m, c, half(w2 * 0.6));
}

LOOM_LAYER_EFFECT(loom_glow) {
    half4 glow = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
    float radius = clamp(loom_arg(u, 1, 6.0), 1.0, 24.0);
    float strength = clamp(loom_arg(u, 2, 0.8), 0.0, 2.0);
    half4 color = layer.sample(position);
    float a = 0;
    float total = 0;
    for (int ring = 1; ring <= 3; ring++) {
        float r = radius * float(ring) / 3.0;
        float w = 1.0 - float(ring - 1) * 0.3;
        for (int i = 0; i < 12; i++) {
            float angle = (float(i) + float(ring) * 0.5) * 0.5235988;
            a += float(layer.sample(position + float2(cos(angle), sin(angle)) * r).a) * w;
            total += w;
        }
    }
    half halo = half(min(1.0, a / total * strength * 1.5));
    return color + glow * (halo * (1.0h - color.a));
}

LOOM_COLOR_EFFECT(loom_noise) {
    float amount = clamp(loom_arg(u, 0, 0.08), 0.0, 1.0);
    float2 cell = floor(position * u.scale);
    float n = fract(sin(dot(cell + floor(u.time * 24.0), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    half3 rgb = clamp(color.rgb + half(n * amount) * color.a, half3(0), half3(color.a));
    return half4(rgb, color.a);
}

LOOM_FILL(loom_gradient) {
    half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
    half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
    float angle = loom_arg(u, 2, 90.0) * 0.0174533;
    float2 uv = position / max(u.size, float2(1)) - 0.5;
    float k = clamp(dot(uv, float2(sin(angle), -cos(angle))) + 0.5, 0.0, 1.0);
    return mix(a, b, half(k));
}
