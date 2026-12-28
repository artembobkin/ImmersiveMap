// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "../../Render/Shaders/Shared/RenderUniforms.h"

// The ground shadow mask: the shadow factor of the flat ground plane (z = 0),
// one value per screen pixel, computed once per frame by a fullscreen pass.
// The mask's red is that factor. Its green is the light the ground shade
// leaves (1 without it), which is not the sun's and so not the shadow's.
//
// The ground of the flat presentation is a stack of blended layers (the
// landuse fill, then the roads in several roles, then the overlays), all on
// the same plane, and every one of them used to sample the shadow map again
// for the same pixel: over a street that is four to six shadow lookups, and
// everything under a building on top of that. The plane is the same for
// every layer, so its shadow is a function of the pixel alone. It matters
// more now that the lookup is a four-tap tent rather than one compare.
// This pass evaluates it once and the ground layers read the result with
// one texture read (see the kGroundShadowMaskEnabled path in Tile.metal).
//
// Receivers with geometry of their own (buildings, scene models) keep
// sampling the shadow map per fragment: their surfaces are not the plane.

// The layout mirrors GroundShadowMaskUniform.swift (pinned by
// ShadowUniformLayoutTests).
struct GroundShadowMaskUniform {
    // Inverse of the camera's projection-view: maps Metal NDC (x, y in
    // -1...1, z in 0...1) back to world space.
    float4x4 inverseProjectionView;
    // Mask size in pixels, the same as the drawable.
    float2 viewportSize;
    // World units per metre on the ground at the frame's centre.
    float unitsPerMeter;
    // The share of the soft shadow in the mask (ShadowSettings.groundSoftness):
    // 0 is the windows' plain compare.
    float softness;
    // The ground shade's window (GroundShadeWindow.swift): its middle in the
    // world, one over its side, and the shade's strength, 0 without it.
    float4 shadeWindow;
    // The levels of the coverage the band at the wall, the close one and the
    // wide one are read at, and one over the radius the shade fades at.
    float4 shadeFilter;
    // How much each of the three weighs.
    float4 shadeWeights;
};

// The soft shadow of the ground near the eye, a port of the core's
// ground-shadow-mask.wgsl. A caster far above the ground leaves a paler
// shadow than one standing on it, a distant one of any height a share of the
// full one, and the lit ground at a wall's foot takes a soft contact shade.
//
// How far over the ground a caster weighs half, in metres.
constant float kGroundCasterHalfMeters = 116.0;
// What a shadow keeps under a caster far overhead, and in the far window.
constant float kGroundHighCasterShade = 0.22;
constant float kGroundDistantShade = 0.60;
// The contact shade at a wall's foot: a close band and a wide one, each
// looked for at a height over the ground and within a range of depth, in
// metres, and its share of a full shadow.
constant float kGroundCloseHeightMeters = 5.0;
constant float kGroundCloseRangeMeters = 6.0;
constant float kGroundCloseShade = 0.40;
constant float kGroundWideHeightMeters = 13.0;
constant float kGroundWideRangeMeters = 15.0;
constant float kGroundWideShade = 0.44;

// The four depths around a place of the near window, in rows, left to
// right. Gathered at the centre of the footprint, so the gather and the
// fract choose the same cell.
static inline float4 groundDepths(constant Shadow& shadow, depth2d_array<float> shadowMap, float2 texel) {
    constexpr sampler depthSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
    float2 center = (floor(texel) + 1.0) * shadow.near.texelSizeUV;
    return shadowMap.gather(depthSampler, center, kShadowNearSlice).wzxy;
}

static inline float groundBilinear(float4 values, float2 texel) {
    float2 w = fract(texel);
    return mix(mix(values.x, values.y, w.x), mix(values.z, values.w, w.x), w.y);
}

// How much of a shadow the casters over a place leave: the far ones weigh
// less, each before the interpolation, so a texel of sky never turns a wall
// nearby into a distant one.
static inline float groundLocalShade(constant Shadow& shadow, depth2d_array<float> shadowMap, float3 uvz, float depthPerMeter) {
    float2 texel = uvz.xy / shadow.near.texelSizeUV - 0.5;
    float4 gap = uvz.z - shadow.near.depthBias - groundDepths(shadow, shadowMap, texel);
    float4 d = gap / (kGroundCasterHalfMeters * depthPerMeter);
    float4 weight = select(float4(0.0), 1.0 / (1.0 + d * d), gap > float4(0.0));
    return groundBilinear(weight, texel);
}

// At a point a little over lit pavement the map often holds the wall right
// behind it: the foot of the wall takes a soft contact shade.
static inline float groundWallProximity(constant Shadow& shadow, depth2d_array<float> shadowMap, float3 uvz, float range) {
    if (!shadowWindowContains(shadow.near, uvz)) {
        return 0.0;
    }
    float2 texel = uvz.xy / shadow.near.texelSizeUV - 0.5;
    float4 depth = groundDepths(shadow, shadowMap, texel);
    float4 gap = (depth - uvz.z) / range;
    float4 falloff = 1.0 - saturate(gap);
    float4 shade = select(falloff * falloff * smoothstep(float4(-0.6), float4(-0.08), gap), float4(0.0), depth >= float4(1.0));
    return groundBilinear(shade, texel);
}

// The ground's visibility at a place: the windows' compare, and by the
// mask's softness the soft shadow in its place.
static inline float groundVisibility(constant GroundShadowMaskUniform& mask,
                                     constant Shadow& shadow,
                                     depth2d_array<float> shadowMap,
                                     float3 world,
                                     ShadowCascadeBlend blend) {
    float visible = shadowMapVisibility(shadow, shadowMap, world, float3(0.0), blend, false);
    if (mask.softness <= 0.0 || mask.unitsPerMeter <= 0.0) {
        return visible;
    }
    float shade = 1.0 - visible;
    float distant = kGroundDistantShade * shade;
    float4x4 m = shadow.near.worldToShadowTexture;
    float3 start = (m * float4(world, 1.0)).xyz;
    float soft = 1.0 - distant;
    if (blend.nearWeight > 0.0 && shadowWindowContains(shadow.near, start)) {
        // The depth row of the orthographic window is its depth per world
        // unit, whatever its angle to the sun the materials are lit by.
        float depthPerMeter = length(float3(m[0].z, m[1].z, m[2].z)) * mask.unitsPerMeter;
        float nearShade = 0.0;
        if (shade > 0.0) {
            nearShade = shade * mix(kGroundHighCasterShade, 1.0, groundLocalShade(shadow, shadowMap, start, depthPerMeter));
        }
        if (visible > 0.0) {
            float3 up = m[2].xyz * mask.unitsPerMeter;
            float close = groundWallProximity(shadow, shadowMap, start + kGroundCloseHeightMeters * up, kGroundCloseRangeMeters * depthPerMeter);
            float wide = groundWallProximity(shadow, shadowMap, start + kGroundWideHeightMeters * up, kGroundWideRangeMeters * depthPerMeter);
            nearShade += visible * (kGroundCloseShade * close + kGroundWideShade * wide);
        }
        soft = 1.0 - mix(distant, nearShade, blend.nearWeight);
    }
    return mix(visible, soft, saturate(mask.softness));
}

// How much of the light the roofs around a place take, a port of the core's
// groundShade: the area covered by nearby and distant roofs at the same
// ground point. A small building then casts one continuous shade, even when
// the reach is much larger than its footprint.
static inline float groundShade(constant GroundShadowMaskUniform& mask,
                                texture2d<float> shadeCoverage,
                                float2 world) {
    float strength = mask.shadeWindow.w;
    if (strength <= 0.0) {
        return 0.0;
    }
    float2 place = (world - mask.shadeWindow.xy) * mask.shadeWindow.z;
    // The fade stays centred on the view when the window snaps or halves.
    float edge = length(world) * mask.shadeFilter.w;
    if (edge >= 1.0) {
        return 0.0;
    }
    constexpr sampler shadeSampler(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 uv = float2(0.5 + place.x, 0.5 - place.y);
    float contact = shadeCoverage.sample(shadeSampler, uv, level(mask.shadeFilter.x)).r;
    float close = shadeCoverage.sample(shadeSampler, uv, level(mask.shadeFilter.y)).r;
    float wide = shadeCoverage.sample(shadeSampler, uv, level(mask.shadeFilter.z)).g;
    // Some sky stays visible even in a street enclosed on all sides.
    float shade = 1.0 - exp2(-dot(mask.shadeWeights.xyz, float3(contact, close, wide)));
    return strength * shade * (1.0 - smoothstep(0.75, 1.0, edge));
}

struct GroundShadowMaskVertexOut {
    float4 position [[position]];
};

// One fullscreen triangle in clip space; the fragment reconstructs the world
// ray from its own pixel position, so nothing is interpolated.
vertex GroundShadowMaskVertexOut groundShadowMaskVertexShader(uint vertexID [[vertex_id]]) {
    const float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    GroundShadowMaskVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    return out;
}

// Intersects the pixel's view ray with the ground plane and samples the
// shadow windows there. Unlike the generic `sampleShadowFactor`, this path
// never needs the normal handling: the plane always faces up, so geometric
// visibility is 1 and the factor reduces to
// 1 - (1 - mapVisibility) * strength * fade. Nothing here takes a screen
// derivative, so control flow is free to diverge: pixels above the horizon
// and pixels beyond the shadow fade return lit without touching the map.
//
// The plane gets no normal offset (it is not a caster, so it cannot shadow
// itself) and no receiver-plane gradient; the constant depthBias alone
// carries the contact zone at the base of a building, which is the only
// place the ground's own depth is compared against a caster's.
fragment half4 groundShadowMaskFragmentShader(GroundShadowMaskVertexOut in [[stage_in]],
                                              constant GroundShadowMaskUniform& mask [[buffer(0)]],
                                              constant Shadow& shadow [[buffer(1)]],
                                              depth2d_array<float> shadowMap [[texture(0)]],
                                              texture2d<float> shadeCoverage [[texture(1)]]) {
    float2 ndc = float2(2.0 * in.position.x / mask.viewportSize.x - 1.0,
                        1.0 - 2.0 * in.position.y / mask.viewportSize.y);
    float4 nearPoint = mask.inverseProjectionView * float4(ndc, 0.0, 1.0);
    float4 farPoint = mask.inverseProjectionView * float4(ndc, 1.0, 1.0);
    float3 rayStart = nearPoint.xyz / nearPoint.w;
    float3 rayEnd = farPoint.xyz / farPoint.w;
    float3 rayDirection = rayEnd - rayStart;
    const half4 lit = half4(1.0h);
    // Where along the ray the plane lies; negative or past the far plane
    // means the ray never reaches the ground within the view volume.
    float denominator = rayDirection.z;
    if (abs(denominator) <= 1e-12) {
        return lit;
    }
    float t = -rayStart.z / denominator;
    if (t < 0.0 || t > 1.0) {
        return lit;
    }
    float3 worldPosition = rayStart + rayDirection * t;
    worldPosition.z = 0.0;

    half light = half(1.0 - groundShade(mask, shadeCoverage, worldPosition.xy));
    if (shadow.strength <= 0.0) {
        return half4(1.0h, light, 1.0h, 1.0h);
    }
    ShadowCascadeBlend blend = shadowCascadeBlend(shadow, worldPosition.xy);
    if (blend.fade <= 0.0) {
        return half4(1.0h, light, 1.0h, 1.0h);
    }

    float mapVisibility = groundVisibility(mask, shadow, shadowMap, worldPosition, blend);
    return half4(half(1.0 - (1.0 - mapVisibility) * shadow.strength * blend.fade), light, 1.0h, 1.0h);
}
