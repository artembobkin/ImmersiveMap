// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;

// What every draw of the post-processing shares (PostProcessingSystem): the
// vertex stage, one triangle over the whole target, and the draw that
// carries a picture across as it is.

struct PostProcessingVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex PostProcessingVertexOut postProcessingVertexShader(uint vertexID [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2(3.0, -1.0),
        float2(-1.0, 3.0)
    };

    PostProcessingVertexOut out;
    float2 clip = positions[vertexID];
    out.position = float4(clip, 0.0, 1.0);
    out.uv = float2(clip.x * 0.5 + 0.5, 0.5 - clip.y * 0.5);
    return out;
}

// The picture as it is, texel for pixel: the source and the target are of
// one size. For a frame in which no effect rewrites the picture, so the
// world still has to reach the frame's target (PostProcessingCarryPipeline).
// The alpha goes with it: with transparent space it is the map's coverage.
fragment half4 postProcessingCarryFragmentShader(PostProcessingVertexOut in [[stage_in]],
                                                 texture2d<half> sourceTexture [[texture(0)]]) {
    constexpr sampler sourceSampler(coord::normalized,
                                    address::clamp_to_edge,
                                    filter::nearest);
    return sourceTexture.sample(sourceSampler, in.uv);
}
