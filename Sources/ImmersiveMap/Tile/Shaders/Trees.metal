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
//
// A tree too low on the screen for its model to show draws as a sprite: a
// quad turned to the camera with a picture of the model on it, drawn once
// from the model itself for a few heights of the camera and a few sides of
// the tree (treeImpostorBake...). The picture holds no colour, only where
// each point faces and where in the tree it lies, so a sprite is coloured
// and lit by the frame as the model is and the two look alike.
//
// Their shadows are quads on the ground with the picture of the kind's
// shadow, the model laid flat along the sun's rays and drawn once for the
// sun's direction (treeShadowBake...), written into the ground shadow mask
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

// Mirror of TreeSpriteUniform in TreeDrawer.swift (vertex and fragment
// buffer 8): the model's size and the pictures there are of it.
struct TreeSprite {
    /// The model's radius about its trunk, its height and the height of the
    /// middle of its crown, in the model's metres.
    float4 shape;
    /// How many heights of the camera and how many sides of the tree the
    /// pictures are of (TreeImpostor).
    float4 views;
};

struct TreeSpriteVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float2 uv;
    /// The picture's axes in the world, to turn its normals by.
    float3 right [[flat]];
    float3 up [[flat]];
    float tint [[flat]];
    uint layer [[flat]];
};

// A corner of a quad drawn as a strip of four: (0, 0), (1, 0), (0, 1), (1, 1).
static inline float2 quadCorner(uint vertexID) {
    return float2(float(vertexID & 1u), float(vertexID >> 1u));
}

// A sprite stands in the plane that faces the camera through the middle of
// the tree's crown, at the height of the camera its picture was drawn from,
// the nearest there is to the camera's own, so the picture covers what the
// model would. Trees between two heights take either by their own chance, so
// a wood changes pictures tree by tree as the camera tilts.
vertex TreeSpriteVertexOut treeSpriteVertexShader(uint vertexID [[vertex_id]],
                                                  uint instanceID [[instance_id]],
                                                  constant Camera& camera [[buffer(1)]],
                                                  constant TreeTile& tile [[buffer(3)]],
                                                  constant TreeInstance* instances [[buffer(4)]],
                                                  constant TreeSprite& sprite [[buffer(8)]]) {
    TreeInstance instance = instances[instanceID];
    float radius = sprite.shape.x;
    float height = sprite.shape.y;
    float centreHeight = sprite.shape.z;
    // Model metres into the world.
    float scale = instance.height * tile.heightScale * length(tile.modelMatrix[0].xyz);
    float3 foot = (tile.modelMatrix * float4(instance.position, 0.0, 1.0)).xyz;

    float3 toTree = foot + float3(0.0, 0.0, centreHeight * scale) - camera.eye;
    float distance = length(toTree.xy);
    float2 ahead = distance > 1e-6 ? toTree.xy / distance : float2(0.0, 1.0);
    float chance = float((instance.packed * 0x9E3779B1u) >> 24) / 256.0;
    float lastElevation = sprite.views.x - 1.0;
    float step = clamp(atan2(-toTree.z, distance) / (0.5 * M_PI_F), 0.0, 1.0) * lastElevation;
    float elevationIndex = min(floor(step + chance), lastElevation);
    float elevation = lastElevation > 0.0 ? elevationIndex / lastElevation * 0.5 * M_PI_F : 0.0;
    float sinElevation = sin(elevation);
    float cosElevation = cos(elevation);

    // The side of the tree the camera sees: the tree's own turn against the
    // direction it is looked at from.
    float turn = float(instance.packed & 0xFFFFu) / 65535.0;
    float side = turn + 0.25 - atan2(ahead.y, ahead.x) / (2.0 * M_PI_F);
    float azimuthIndex = floor(fract(side + 0.5 / sprite.views.y) * sprite.views.y);

    float3 right = float3(ahead.y, -ahead.x, 0.0);
    float3 up = float3(ahead * sinElevation, cosElevation);
    float3 away = float3(ahead * cosElevation, -sinElevation);
    float2 corner = quadCorner(vertexID);
    float across = (corner.x * 2.0 - 1.0) * radius;
    float along = mix(-radius * sinElevation, radius * sinElevation + height * cosElevation, corner.y);
    float3 worldPosition = foot + scale * (right * across + up * along - away * (centreHeight * sinElevation));

    TreeSpriteVertexOut out;
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * float4(worldPosition, 1.0);
    out.worldPosition = worldPosition;
    out.uv = float2(corner.x, 1.0 - corner.y);
    out.right = right;
    out.up = up;
    out.tint = float((instance.packed >> 16) & 0xFFu) / 255.0;
    out.layer = uint(elevationIndex * sprite.views.y + azimuthIndex);
    return out;
}

// The model's colours and light (treeVertexShader, treeFragmentShader) over
// the picture's point: where it faces, how far up its part it lies and
// whether it is of the trunk.
fragment half4 treeSpriteFragmentShader(TreeSpriteVertexOut in [[stage_in]],
                                        constant TreeFrame& frame [[buffer(7)]],
                                        constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                        texture2d_array<half> normals [[texture(0)]],
                                        texture2d_array<half> shading [[texture(1)]],
                                        sampler pictureSampler [[sampler(0)]]) {
    half4 facing = normals.sample(pictureSampler, in.uv, in.layer);
    if (facing.a < 0.5h) {
        discard_fragment();
    }
    half2 part = shading.sample(pictureSampler, in.uv, in.layer).rg;
    float3 local = float3(facing.rgb) * 2.0 - 1.0;
    half3 normal = half3(normalize(in.right * local.x + in.up * local.y + cross(in.right, in.up) * local.z));

    float3 crown = mix(frame.crownShadeColor.rgb, frame.crownColor.rgb, float(part.x));
    float3 trunk = frame.trunkColor.rgb * (0.85 + 0.2 * float(part.x));
    float3 base = (part.y > 0.5h ? trunk : crown) * (0.86 + 0.28 * in.tint);

    half diffuse = max(dot(normal, half3(frame.lightDirection.xyz)), 0.0h);
    half shade = 0.68h + 0.26h * diffuse + 0.06h * saturate(normal.z);
    half4 color = half4(half3(base) * shade, 1.0h);
    color.rgb = applyGroundFog(color.rgb, in.worldPosition, groundFog);
    return color;
}

// Mirror of TreeImpostorBakeUniform in TreeImpostor.swift (vertex buffer 1):
// one picture of a model, seen from a height of the camera and a side of
// the tree.
struct TreeImpostorBake {
    /// The model's radius and height, in its metres.
    float4 shape;
    /// The sine and the cosine of the camera's height over the horizon, then
    /// of the tree's turn.
    float4 angles;
};

struct TreeImpostorBakeVertexOut {
    float4 position [[position]];
    float3 normal;
    float2 part;
};

struct TreeImpostorBakeFragmentOut {
    half4 facing [[color(0)]];
    half4 part [[color(1)]];
};

// The model as the sprite's quad shows it: across the quad, up it, and away
// from the camera for the depth, the axes treeSpriteVertexShader stands the
// quad by.
vertex TreeImpostorBakeVertexOut treeImpostorBakeVertexShader(TreeVertexIn vertexIn [[stage_in]],
                                                              constant TreeImpostorBake& bake [[buffer(1)]]) {
    float radius = bake.shape.x;
    float height = bake.shape.y;
    float sinElevation = bake.angles.x;
    float cosElevation = bake.angles.y;
    float3 point = float3(turned(vertexIn.position.xy, bake.angles.z, bake.angles.w), vertexIn.position.z);
    float3 normal = float3(turned(vertexIn.normal.xy, bake.angles.z, bake.angles.w), vertexIn.normal.z);
    float along = point.y * sinElevation + point.z * cosElevation;
    float away = point.y * cosElevation - point.z * sinElevation;
    float lowest = -radius * sinElevation;
    float highest = radius * sinElevation + height * cosElevation;

    TreeImpostorBakeVertexOut out;
    out.position = float4(point.x / radius,
                          (along - lowest) / (highest - lowest) * 2.0 - 1.0,
                          0.5 + away / (2.0 * (radius + height)),
                          1.0);
    out.normal = float3(normal.x,
                        normal.y * sinElevation + normal.z * cosElevation,
                        -(normal.y * cosElevation - normal.z * sinElevation));
    out.part = vertexIn.shading.xy;
    return out;
}

fragment TreeImpostorBakeFragmentOut treeImpostorBakeFragmentShader(TreeImpostorBakeVertexOut in [[stage_in]]) {
    TreeImpostorBakeFragmentOut out;
    out.facing = half4(half3(normalize(in.normal) * 0.5 + 0.5), 1.0h);
    out.part = half4(half2(in.part), 0.0h, 1.0h);
    return out;
}

// Mirror of TreeShadowShape in TreeImpostor.swift (vertex buffer 8 of the
// shadows, 1 of their picture's bake): a kind's shadow on the ground, in the
// model's metres about the trunk's foot.
struct TreeShadowShape {
    /// The unit direction the shadow falls in, then how far a point slides
    /// towards the sun for each metre of its height.
    float4 axis;
    /// The model's radius, and how far the top's shadow falls from the foot.
    float4 extent;
};

struct TreeShadowVertexOut {
    float4 position [[position]];
    float2 worldPoint;
    float2 uv;
};

// A tree's shadow on the ground (z = 0): a quad from the trunk's foot along
// the sun's rays, as long as the tree's height throws it.
vertex TreeShadowVertexOut treeShadowVertexShader(uint vertexID [[vertex_id]],
                                                  uint instanceID [[instance_id]],
                                                  constant Camera& camera [[buffer(1)]],
                                                  constant TreeTile& tile [[buffer(3)]],
                                                  constant TreeInstance* instances [[buffer(4)]],
                                                  constant TreeShadowShape& shape [[buffer(8)]]) {
    TreeInstance instance = instances[instanceID];
    float2 fall = shape.axis.xy;
    float radius = shape.extent.x;
    float2 corner = quadCorner(vertexID);
    float2 local = fall * mix(-radius, radius + shape.extent.y, corner.y)
        + float2(-fall.y, fall.x) * ((corner.x * 2.0 - 1.0) * radius);
    float2 point = instance.position + local * (instance.height * tile.heightScale);
    float4 worldPosition = tile.modelMatrix * float4(point, 0.0, 1.0);

    TreeShadowVertexOut out;
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * worldPosition;
    out.worldPoint = worldPosition.xy;
    out.uv = float2(corner.x, 1.0 - corner.y);
    return out;
}

// The factor the mask holds in shadow, faded with the distance as the shadow
// map's shadows are, so the trees' shadows end where the buildings' do. The
// pipeline keeps the smaller of it and what the mask has.
fragment half treeShadowFragmentShader(TreeShadowVertexOut in [[stage_in]],
                                       constant Shadow& shadow [[buffer(5)]],
                                       texture2d<half> picture [[texture(0)]],
                                       sampler pictureSampler [[sampler(0)]]) {
    float cover = float(picture.sample(pictureSampler, in.uv).r);
    return half(1.0 - cover * shadow.strength * shadowCascadeBlend(shadow, in.worldPoint).fade);
}

struct TreeShadowBakeVertexOut {
    float4 position [[position]];
};

// The model laid on the ground along the sun's rays, each point sliding down
// its ray to the plane, into the quad treeShadowVertexShader draws.
vertex TreeShadowBakeVertexOut treeShadowBakeVertexShader(TreeVertexIn vertexIn [[stage_in]],
                                                          constant TreeShadowShape& shape [[buffer(1)]]) {
    float2 fall = shape.axis.xy;
    float radius = shape.extent.x;
    float2 ground = vertexIn.position.xy - shape.axis.zw * vertexIn.position.z;
    float along = dot(ground, fall);
    float across = dot(ground, float2(-fall.y, fall.x));

    TreeShadowBakeVertexOut out;
    out.position = float4(across / radius,
                          (along + radius) / (2.0 * radius + shape.extent.y) * 2.0 - 1.0,
                          0.0,
                          1.0);
    return out;
}

fragment half treeShadowBakeFragmentShader(TreeShadowBakeVertexOut in [[stage_in]]) {
    return 1.0h;
}
