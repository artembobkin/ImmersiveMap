// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;

// The glow around the bright parts of the world
// (PostProcessingSettings.bloomEnabled), the Metal side of the core's
// bloom.wgsl.
//
// The finished world is read once, into a picture a quarter of its size
// that keeps only what is brighter than the threshold
// (bloomPrefilterFragmentShader). That picture is halved twice
// (bloomDownFragmentShader), and the three are mixed back from the smallest
// up (bloomUpFragmentShader), each wider blur with the narrower one under
// it. The result is added over the picture the post-processing has carried
// into the frame's target (bloomAddFragmentShader), before the overlay's
// layers, so the labels stay sharp.
//
// Everything but the first read and the last add runs on pictures of a
// sixteenth of the frame's pixels and less, about a sixth of the frame in all. The passes are planned only
// when the glow is on (BloomEffect), so the shaders carry no switch.

// The vertex stage is the post-processing's own (postProcessingVertexShader,
// PostProcessing.metal): this is its output.
struct BloomFragmentIn {
    float4 position [[position]];
    float2 uv;
};

struct BloomUniform {
    // One texel of the texture the pass reads, in uv.
    float2 sourceTexel;
    // One texel of the blur one step wider, on the way up.
    float2 widerTexel;
    // The brightness a pixel glows from, by its brightest channel.
    float threshold;
    // The share of a wider blur in the mix with the narrower one.
    float scatter;
    // How much of the glow is added to the frame.
    float intensity;
    float padding;
};

constexpr sampler bloomSampler(coord::normalized,
                               address::clamp_to_edge,
                               filter::linear);

// What of a colour glows: nothing at the threshold, all of it at full
// brightness, eased in between so a light does not flicker as it crosses.
static inline half3 glowing(half3 color, half threshold) {
    half level = max(color.r, max(color.g, color.b));
    half over = saturate((level - threshold) / max(1.0h - threshold, 0.0001h));
    return color * (over * over);
}

// The world into a quarter of its size. Four reads, each between four
// pixels, cover the sixteen pixels under a texel with none left out, so a
// lit window one pixel wide is never missed as the camera moves. The
// threshold is taken a read, not of their mean: a window among dark walls
// would average below it.
fragment half4 bloomPrefilterFragmentShader(BloomFragmentIn in [[stage_in]],
                                            texture2d<half> sourceTexture [[texture(0)]],
                                            constant BloomUniform& uniform [[buffer(0)]]) {
    float2 texel = uniform.sourceTexel;
    half threshold = half(uniform.threshold);
    half3 sum = glowing(sourceTexture.sample(bloomSampler, in.uv + texel * float2(-1.0, -1.0)).rgb, threshold)
              + glowing(sourceTexture.sample(bloomSampler, in.uv + texel * float2(1.0, -1.0)).rgb, threshold)
              + glowing(sourceTexture.sample(bloomSampler, in.uv + texel * float2(-1.0, 1.0)).rgb, threshold)
              + glowing(sourceTexture.sample(bloomSampler, in.uv + texel * float2(1.0, 1.0)).rgb, threshold);
    return half4(sum * 0.25h, 1.0h);
}

// A picture into half its size: the middle and the four corners around it
// (the dual filter's way down).
fragment half4 bloomDownFragmentShader(BloomFragmentIn in [[stage_in]],
                                       texture2d<half> sourceTexture [[texture(0)]],
                                       constant BloomUniform& uniform [[buffer(0)]]) {
    float2 texel = uniform.sourceTexel;
    half3 sum = sourceTexture.sample(bloomSampler, in.uv).rgb * 4.0h
              + sourceTexture.sample(bloomSampler, in.uv + texel * float2(-1.0, -1.0)).rgb
              + sourceTexture.sample(bloomSampler, in.uv + texel * float2(1.0, -1.0)).rgb
              + sourceTexture.sample(bloomSampler, in.uv + texel * float2(-1.0, 1.0)).rgb
              + sourceTexture.sample(bloomSampler, in.uv + texel * float2(1.0, 1.0)).rgb;
    return half4(sum * 0.125h, 1.0h);
}

// The blur one step wider than the picture a pass reads, which is a half
// or a quarter of its size. Four reads half a texel apart, each between
// four texels, weigh the nine texels around the point as a smooth bell, so
// the wider blur comes up without the squares of its texels.
static inline half3 widerBlur(texture2d<half> widerTexture, float2 uv, float2 widerTexel) {
    float2 reach = widerTexel * 0.5;
    return (widerTexture.sample(bloomSampler, uv + float2(-reach.x, -reach.y)).rgb
            + widerTexture.sample(bloomSampler, uv + float2(reach.x, -reach.y)).rgb
            + widerTexture.sample(bloomSampler, uv + float2(-reach.x, reach.y)).rgb
            + widerTexture.sample(bloomSampler, uv + float2(reach.x, reach.y)).rgb) * 0.25h;
}

// A picture mixed with the blur one step wider.
fragment half4 bloomUpFragmentShader(BloomFragmentIn in [[stage_in]],
                                     texture2d<half> sourceTexture [[texture(0)]],
                                     texture2d<half> widerTexture [[texture(1)]],
                                     constant BloomUniform& uniform [[buffer(0)]]) {
    half3 narrow = sourceTexture.sample(bloomSampler, in.uv).rgb;
    half3 wide = widerBlur(widerTexture, in.uv, uniform.widerTexel);
    return half4(mix(narrow, wide, half(uniform.scatter)), 1.0h);
}

// The glow over the picture already in the frame's target, drawn with the
// blend that adds a colour and keeps the alpha: with transparent space the
// alpha is the map's coverage, which a glow does not change. sourceTexture
// is the finished glow, a quarter of the frame's size.
fragment half4 bloomAddFragmentShader(BloomFragmentIn in [[stage_in]],
                                      texture2d<half> sourceTexture [[texture(0)]],
                                      constant BloomUniform& uniform [[buffer(0)]]) {
    half3 glow = widerBlur(sourceTexture, in.uv, uniform.sourceTexel);
    return half4(glow * half(uniform.intensity), 0.0h);
}
