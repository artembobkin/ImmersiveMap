// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "../../Render/Shaders/Shared/RenderUniforms.h"
#include "../../Render/Shaders/Shared/GroundFog.h"

// The models of a model tile (ModelTileContents): every model of the tile
// is merged into one vertex buffer and one index buffer, in the tile's own
// space, with one texture array. A vertex says which layer of the array its
// texture is, so the whole tile draws in one call under one matrix, the
// tile's, with no bind between its models.
//
// Tile space is the flat map's: X east, Y north, Z up from the ground. A
// vertex keeps its position as a place in the tile's bounding box, and the
// model matrix takes it from there: the box's size and minimum into tile
// space, then a translation and a uniform scale, the ones the map's own
// buildings of the same tile take, so the models lie on the flat map as the
// buildings do. They draw on the flat map only, as the buildings do: at the
// zooms that show them the map is flat.

// A model may be drawn a little nearer in depth than it stands (depthBias, a
// share of its distance from the eye, zero for none): every vertex moves toward the eye
// along its own ray, which leaves it where it was on the screen and takes
// only its depth forward. That puts a model over a building that names no
// model and reaches a little out of it. A building standing well in front
// of the model is nearer than the share takes the model, and still covers
// it. The shadow and the ground hole take a vertex where it stands.
//
// A tile of version 7 of the format (CompactModelTile) has no texture: a
// vertex carries its color, already shaded, and the light it burns by. It
// draws by the compact functions, everything else the same.

// The clipped variant of the fragment function: the fragments below the
// ground, the plane Z = 0, are dropped. A tile coming up out of the ground
// (ExtrusionRise) is drawn lowered, and the flat ground writes no real
// depth, so what is still below the surface would show through it. Its own
// pipeline, so the plain variant keeps early depth.
constant bool kModelTileClipsBelowGround [[function_constant(0)]];

// How dark it is and which lights burn: the Swift side is
// `ModelTileLightingUniform`, which works the lights out for the frame. A
// texel names its light by the alpha of the texture, `10 * code + 5` of 255,
// and 240 and up never lights, which every tile baked before the lights is.
constant uint kModelTileLightCount = 24;

struct ModelTileLighting {
    // xyz: what a wall's color is multiplied by, 1 by day. w: above zero
    // when any light burns, so by day no texel's code is read.
    float4 wall;
    // Per code, w: 0 for a light that does not burn, 1 for one in the color
    // of xyz, 2 for one in the texture's own color multiplied by xyz.
    float4 lights[kModelTileLightCount];
};

struct ModelTileVertexIn {
    // Unsigned normalized shorts in the tile: 0...1 across the tile's
    // bounding box on each axis.
    float3 position [[attribute(0)]];
    // Signed normalized bytes in the tile.
    float3 normal [[attribute(1)]];
    // The layer of the tile's texture array.
    uint layer [[attribute(2)]];
    // Unsigned normalized shorts in the tile, V down: the origin is the top
    // left of the image, as Metal samples.
    float2 uv [[attribute(3)]];
};

struct ModelTileVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 worldNormal;
    float2 uv;
    // The same coordinate inside the triangle, for the light's code: at an
    // edge of a triangle `uv` is taken at the pixel's center, past the edge,
    // where another code may lie, and a code has no blend to soften it.
    float2 lightUV [[centroid_perspective]];
    uint layer [[flat]];
};

vertex ModelTileVertexOut modelTileVertexShader(ModelTileVertexIn vertexIn [[stage_in]],
                                                constant Camera& camera [[buffer(1)]],
                                                constant float4x4& modelMatrix [[buffer(2)]],
                                                constant float& depthBias [[buffer(3)]]) {
    float4 worldPosition = modelMatrix * float4(vertexIn.position, 1.0);
    float3 drawnPosition = worldPosition.xyz + (camera.eye - worldPosition.xyz) * depthBias;

    ModelTileVertexOut out;
    out.position = camera.matrix * float4(drawnPosition, 1.0);
    out.worldPosition = worldPosition.xyz;
    // The normal is in tile space already, apart from the position's box,
    // and a translation and a uniform scale leave a direction as it is.
    out.worldNormal = normalize(vertexIn.normal);
    out.uv = vertexIn.uv;
    out.lightUV = vertexIn.uv;
    out.layer = vertexIn.layer;
    return out;
}

// The 12-byte vertex of a tile of version 7.
struct CompactModelTileVertexIn {
    // As in ModelTileVertexIn.
    float3 position [[attribute(0)]];
    // Signed normalized bytes, a place on the octahedron.
    float2 normal [[attribute(1)]];
    float3 color [[attribute(2)]];
    // The code of the vertex's light, 255 for none.
    uint light [[attribute(3)]];
};

struct CompactModelTileVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 worldNormal;
    float3 color;
    // The corners of a triangle are of one light.
    uint light [[flat]];
};

// A direction out of its place on the octahedron |x| + |y| + |z| = 1 seen
// from above, whose lower half is folded out over the corners. Not of unit
// length.
static inline float3 octahedralNormal(float2 stored) {
    float z = 1.0 - abs(stored.x) - abs(stored.y);
    float fold = max(-z, 0.0);
    return float3(stored + select(float2(fold), float2(-fold), stored >= 0.0), z);
}

vertex CompactModelTileVertexOut compactModelTileVertexShader(CompactModelTileVertexIn vertexIn [[stage_in]],
                                                              constant Camera& camera [[buffer(1)]],
                                                              constant float4x4& modelMatrix [[buffer(2)]],
                                                              constant float& depthBias [[buffer(3)]]) {
    float4 worldPosition = modelMatrix * float4(vertexIn.position, 1.0);
    float3 drawnPosition = worldPosition.xyz + (camera.eye - worldPosition.xyz) * depthBias;

    CompactModelTileVertexOut out;
    out.position = camera.matrix * float4(drawnPosition, 1.0);
    out.worldPosition = worldPosition.xyz;
    out.worldNormal = normalize(octahedralNormal(vertexIn.normal));
    out.color = vertexIn.color;
    out.light = vertexIn.light;
    return out;
}

// Depth-only vertex of the shadow map pass: no fragment function, the
// rasterizer writes bare depth.
vertex float4 modelTileShadowVertexShader(ModelTileVertexIn vertexIn [[stage_in]],
                                          constant ShadowCasterMatrices& casters [[buffer(1)]],
                                          constant float4x4& modelMatrix [[buffer(2)]]) {
    return casters.lightProjectionView * (modelMatrix * float4(vertexIn.position, 1.0));
}

// The light of a code, unlit for one past the lights.
static inline float4 lightOfCode(constant ModelTileLighting& lighting, uint code) {
    return code < kModelTileLightCount ? lighting.lights[code] : float4(0.0);
}

// The light a texel names, unlit for none. The code is read from the finest
// mip level with no filter: a blend of two codes is a third one, so a
// filtered read would light the windows of a far model in strange colors.
static inline float4 modelTileLight(constant ModelTileLighting& lighting,
                                    texture2d_array<half> textures,
                                    float2 uv,
                                    uint layer) {
    float2 size = float2(textures.get_width(), textures.get_height());
    uint2 texel = uint2(clamp(uv * size, float2(0.0), size - 1.0));
    float alpha = float(textures.read(texel, layer, 0).a);
    return lightOfCode(lighting, uint(alpha * 255.0 / 10.0));
}

// No analytic lighting, matching the building extrusion and the scene
// models: the texture's color darkens only where the shadow map says the
// sun is occluded. The channel values are sampled raw, with no sRGB decode,
// as every model texture is.
//
// Toward the night the walls darken by the frame's factor, and a texel whose
// light burns shows the light in its place, darkened by neither the shadow
// nor the night. The fog veils both.
fragment half4 modelTileFragmentShader(ModelTileVertexOut in [[stage_in]],
                                       constant Shadow& shadow [[buffer(4)]],
                                       constant ModelTileLighting& lighting [[buffer(5)]],
                                       constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                       texture2d_array<half> baseColorTextures [[texture(0)]],
                                       depth2d_array<float> shadowMap [[texture(1)]],
                                       sampler baseColorSampler [[sampler(0)]]) {
    if (kModelTileClipsBelowGround && in.worldPosition.z < 0.0) {
        discard_fragment();
    }
    half4 base = baseColorTextures.sample(baseColorSampler, in.uv, in.layer);
    half shadowFactor = half(sampleShadowFactor(shadow, shadowMap, in.worldPosition, in.worldNormal));
    half3 color = base.rgb * shadowColorMultiplier(shadow, shadowFactor) * half3(lighting.wall.xyz);
    if (lighting.wall.w > 0.0) {
        float4 light = modelTileLight(lighting, baseColorTextures, in.lightUV, in.layer);
        if (light.w > 0.0) {
            color = light.w > 1.5 ? base.rgb * half3(light.xyz) : half3(light.xyz);
        }
    }
    return half4(applyGroundFog(color, in.worldPosition, groundFog), 1.0h);
}

// The same for a tile of version 7, its color and light the vertices'.
fragment half4 compactModelTileFragmentShader(CompactModelTileVertexOut in [[stage_in]],
                                              constant Shadow& shadow [[buffer(4)]],
                                              constant ModelTileLighting& lighting [[buffer(5)]],
                                              constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                              depth2d_array<float> shadowMap [[texture(1)]]) {
    if (kModelTileClipsBelowGround && in.worldPosition.z < 0.0) {
        discard_fragment();
    }
    half3 base = half3(in.color);
    half shadowFactor = half(sampleShadowFactor(shadow, shadowMap, in.worldPosition, in.worldNormal));
    half3 color = base * shadowColorMultiplier(shadow, shadowFactor) * half3(lighting.wall.xyz);
    if (lighting.wall.w > 0.0) {
        float4 light = lightOfCode(lighting, in.light);
        if (light.w > 0.0) {
            color = light.w > 1.5 ? base * half3(light.xyz) : half3(light.xyz);
        }
    }
    return half4(applyGroundFog(color, in.worldPosition, groundFog), 1.0h);
}
