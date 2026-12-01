#ifndef LOOM_SHADER_HEADER
#define LOOM_SHADER_HEADER

#include <metal_stdlib>
using namespace metal;

struct LoomUniforms {
    float2 size;
    float time;
    float scale;
    float4 args[8];
};

struct LoomContent {
    texture2d<half> texture;
    float scale;

    half4 sample(float2 position) const {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
        return texture.sample(s, position * scale);
    }
};

static inline __attribute__((unused)) half4 loom_color(float4 c) {
    return half4(half3(c.rgb * c.a), half(c.a));
}

static inline __attribute__((unused)) float loom_arg(constant LoomUniforms &u, int i, float fallback) {
    return u.args[i].x != 0 ? u.args[i].x : fallback;
}

#define LOOM_FRAGMENT(NAME) \
fragment half4 NAME(float4 loom_frag [[position]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_texture [[texture(0)]])

#define LOOM_COLOR_EFFECT(NAME) \
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u); \
LOOM_FRAGMENT(NAME) { \
    LoomContent c = { loom_texture, u.scale }; \
    float2 p = loom_frag.xy / u.scale; \
    return NAME##_body(p, c.sample(p), u); \
} \
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u)

#define LOOM_DISTORTION_EFFECT(NAME) \
static float2 NAME##_body(float2 position, constant LoomUniforms &u); \
LOOM_FRAGMENT(NAME) { \
    LoomContent c = { loom_texture, u.scale }; \
    return c.sample(NAME##_body(loom_frag.xy / u.scale, u)); \
} \
static float2 NAME##_body(float2 position, constant LoomUniforms &u)

#define LOOM_LAYER_EFFECT(NAME) \
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u); \
LOOM_FRAGMENT(NAME) { \
    LoomContent c = { loom_texture, u.scale }; \
    return NAME##_body(loom_frag.xy / u.scale, c, u); \
} \
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u)

#define LOOM_FILL(NAME) \
static half4 NAME##_body(float2 position, constant LoomUniforms &u); \
LOOM_FRAGMENT(NAME) { \
    return NAME##_body(loom_frag.xy / u.scale, u); \
} \
static half4 NAME##_body(float2 position, constant LoomUniforms &u)

#endif
