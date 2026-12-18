// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "../../Render/Shaders/Shared/RenderUniforms.h"
#include "../../Render/Shaders/Shared/GroundFog.h"

// The trees of the flat map: a tree model (TreeModelContents) drawn once
// per tree of a tile, each tree a TreeInstance of the tile's arena. A tree
// is turned about its trunk, scaled so the model's height spans the
// tree's height in tile units, and stood at its point, all in the tile's
// space, then taken into the world by the tile's matrix as the buildings
// are. The trees stand on the plane: they draw at the street zooms, where
// the ground relief is not.
//
// Their shadows are the models themselves laid flat on the ground along the
// sun's rays, trunk and crown, and written into the ground shadow mask
// (GroundShadowMask.metal) that every ground layer reads. The darker of two
// shadows stands where they cross, a tree's over another's or a building's,
// so nothing darkens twice. No caster pass of the shadow map.

// Mirror of TreeInstance.swift (vertex buffer 4), 16 bytes.
struct TreeInstance {
    float2 position;
    float height;
    uint packed;
};

// Mirror of TreeTileUniform in TreeDrawer.swift (vertex buffer 3).
struct TreeTile {
    float4x4 modelMatrix;
    /// What a unit of the model's height is in the model's own metres,
    /// times the tile's rise out of the ground.
    float heightScale;
    /// Which of the tile's trees the draw takes: 0 all of them, else 1 plus
    /// the half it takes (TreeShare).
    uint share;
    float2 padding;
};

// Mirror of TreeFrameUniform in TreeDrawer.swift (vertex and fragment
// buffer 7): the direction towards the light, unit length, and the palette
// the model is coloured in (ImmersiveMapTreePalette).
struct TreeFrame {
    float4 lightDirection;
    float4 crownColor;
    float4 crownShadeColor;
    float4 trunkColor;
};

// The model's vertex (TreeModelContents): `shading.x` is how far up the
// crown the point lies, 0 at the underside and 1 at the top (the trunk's
// from its foot to its top), `shading.y` is 1 on the trunk and 0 on the
// crown.
struct TreeVertexIn {
    float3 position [[attribute(0)]];
    float4 normal [[attribute(1)]];
    float4 shading [[attribute(2)]];
};

struct TreeVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    half3 worldNormal;
    half4 color;
};

// Whether the draw leaves a tree to the other kind its tile stands. Which
// half a tree is of is the top bit of its packed word times 0x9E3779B1
// (TreeShare.side).
static inline bool isOfOtherKind(uint packed, constant TreeTile& tile) {
    return tile.share != 0u && ((packed * 0x9E3779B1u) >> 31) != tile.share - 1u;
}

static inline float2 turned(float2 point, float sinTurn, float cosTurn) {
    return float2(point.x * cosTurn - point.y * sinTurn,
                  point.x * sinTurn + point.y * cosTurn);
}

vertex TreeVertexOut treeVertexShader(TreeVertexIn vertexIn [[stage_in]],
                                      uint instanceID [[instance_id]],
                                      constant Camera& camera [[buffer(1)]],
                                      constant TreeTile& tile [[buffer(3)]],
                                      constant TreeInstance* instances [[buffer(4)]],
                                      constant TreeFrame& frame [[buffer(7)]]) {
    TreeInstance instance = instances[instanceID];
    float turn = float(instance.packed & 0xFFFFu) / 65535.0 * 2.0 * M_PI_F;
    float tint = float((instance.packed >> 16) & 0xFFu) / 255.0;
    float sinTurn = sin(turn);
    float cosTurn = cos(turn);
    float scale = instance.height * tile.heightScale;

    float3 local = vertexIn.position * scale;
    float3 placed = float3(turned(local.xy, sinTurn, cosTurn) + instance.position, local.z);
    float4 worldPosition = tile.modelMatrix * float4(placed, 1.0);

    float3 normal = vertexIn.normal.xyz;
    float3 turnedNormal = float3(turned(normal.xy, sinTurn, cosTurn), normal.z);
    float3x3 normalMatrix = float3x3(tile.modelMatrix[0].xyz, tile.modelMatrix[1].xyz, tile.modelMatrix[2].xyz);

    TreeVertexOut out;
    // Every vertex at one point: nothing is rasterised.
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * worldPosition;
    out.worldPosition = worldPosition.xyz;
    out.worldNormal = half3(normalize(normalMatrix * turnedNormal));
    // The palette's colours by the point's part and depth in the crown.
    // The tint runs from a shade darker to a shade lighter, so a wood is
    // not one green.
    float3 crown = mix(frame.crownShadeColor.rgb, frame.crownColor.rgb, vertexIn.shading.x);
    float3 trunk = frame.trunkColor.rgb * (0.85 + 0.2 * vertexIn.shading.x);
    float3 color = vertexIn.shading.y > 0.5 ? trunk : crown;
    out.color = half4(half3(color * (0.86 + 0.28 * tint)), 1.0h);
    return out;
}

// A soft directional light over the palette's colours: most of the colour
// stands whatever the light, the sun side a little brighter, so the crown
// reads as a volume and its underside keeps its green. No shadow map: the
// trees are not in it, and shade the ground through its mask instead.
fragment half4 treeFragmentShader(TreeVertexOut in [[stage_in]],
                                  constant TreeFrame& frame [[buffer(7)]],
                                  constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]]) {
    half3 normal = normalize(in.worldNormal);
    half diffuse = max(dot(normal, half3(frame.lightDirection.xyz)), 0.0h);
    half shade = 0.68h + 0.26h * diffuse + 0.06h * saturate(normal.z);
    half4 color = half4(in.color.rgb * shade, 1.0h);
    color.rgb = applyGroundFog(color.rgb, in.worldPosition, groundFog);
    return color;
}

// A tree's shadow on the ground (z = 0): each point of the model slides down
// the sun's ray to the plane, in the tile's space.
struct TreeShadowVertexOut {
    float4 position [[position]];
    float2 worldPoint;
};

vertex TreeShadowVertexOut treeShadowVertexShader(TreeVertexIn vertexIn [[stage_in]],
                                                  uint instanceID [[instance_id]],
                                                  constant Camera& camera [[buffer(1)]],
                                                  constant TreeTile& tile [[buffer(3)]],
                                                  constant TreeInstance* instances [[buffer(4)]],
                                                  constant TreeFrame& frame [[buffer(7)]]) {
    TreeInstance instance = instances[instanceID];
    float turn = float(instance.packed & 0xFFFFu) / 65535.0 * 2.0 * M_PI_F;
    float3 local = vertexIn.position * (instance.height * tile.heightScale);
    float3 light = frame.lightDirection.xyz;
    // The sun never below a fifth of the sky, so a shadow stays in bounds
    // whatever the settings say.
    float2 slide = light.xy / max(light.z, 0.2) * local.z;
    float2 point = turned(local.xy, sin(turn), cos(turn)) + instance.position - slide;
    float4 worldPosition = tile.modelMatrix * float4(point, 0.0, 1.0);

    TreeShadowVertexOut out;
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * worldPosition;
    out.worldPoint = worldPosition.xy;
    return out;
}

// The factor the mask holds in shadow, faded with the distance as the shadow
// map's shadows are, so the trees' shadows end where the buildings' do. The
// pipeline keeps the smaller of it and what the mask has.
fragment half treeShadowFragmentShader(TreeShadowVertexOut in [[stage_in]],
                                       constant Shadow& shadow [[buffer(5)]]) {
    return half(1.0 - shadow.strength * shadowCascadeBlend(shadow, in.worldPoint).fade);
}
