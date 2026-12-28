// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;

// The ground shade's coverage, a port of the core's ground-shade-filter.wgsl:
// how much of the sky the roofs block, built only when the overhead depth
// map, the heights, changes. Each texel holds the fraction of its area that
// blocks the sky nearby (red) and farther away (green). The height's
// response is resolved before the filtering, so a tiny tower stays a tiny
// caster. The levels under this one are the same 2x2 mean each, made by the
// blit's mipmaps, which keeps an area at one zoom aligned with the same
// area when the overhead window halves.

// The layout mirrors GroundShadeFilterUniform in
// GroundShadeFilterPipeline.swift.
struct GroundShadeFilterUniform {
    // The height a depth of 0 stands for, in metres.
    float topMeters;
    // The metres between the depths of 0 and 1.
    float spanMeters;
};

struct GroundShadeFilterVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex GroundShadeFilterVertexOut groundShadeFilterVertexShader(uint vertexID [[vertex_id]]) {
    float2 uv = float2(float((vertexID << 1) & 2), float(vertexID & 2));
    GroundShadeFilterVertexOut out;
    out.position = float4(uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    out.uv = uv;
    return out;
}

// The sine of the elevation to each of the four roofs, averaged over their
// footprints. A shed shades its doorstep, a tower the whole street.
static inline float groundShadeCoverage(float4 height, float distance) {
    float4 sine = height * rsqrt(height * height + float4(distance * distance));
    return dot(sine, float4(0.25));
}

fragment float4 groundShadeFilterFragmentShader(GroundShadeFilterVertexOut in [[stage_in]],
                                                constant GroundShadeFilterUniform& filter [[buffer(0)]],
                                                depth2d<float> roofs [[texture(0)]]) {
    constexpr sampler roofSampler(coord::normalized, address::clamp_to_edge, filter::nearest);
    float4 depths = roofs.gather(roofSampler, in.uv);
    float4 height = max(filter.topMeters - depths * filter.spanMeters, float4(0.0));
    return float4(groundShadeCoverage(height, 5.0), groundShadeCoverage(height, 32.0), 0.0, 1.0);
}
