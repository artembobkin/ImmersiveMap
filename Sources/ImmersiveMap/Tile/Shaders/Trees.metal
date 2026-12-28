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
    float overhead;
    /// How much smaller the trees a finer tile adds to its parent's stand
    /// at the camera's zoom, 0 for whole (TreeInstance.infill).
    float infillReduction;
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

// The model's vertex (TreeModelContents). Except on a frond or a branch,
// shading.xy holds the height within the part and the trunk flag.
// A frond uses these bytes for its outline from above and normal.z
// for its place in the crown gradient.
//
// Palm fronds and conifer tiers carry their brush UVs in shading.zw.
// On a cap these are the horizontal radius in units of kTreeCapRadiusUnit
// and the vertical radius in crown heights. Its vertices share one centre,
// normal.xy gives the place on the disc and normal.z how much to flatten it.
struct TreeVertexIn {
    float3 position [[attribute(0)]];
    float4 normal [[attribute(1)]];
    float4 shading [[attribute(2)]];
};

struct TreeVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    half3 worldNormal;
    /// How far up its part the point lies, and whether it is of the trunk.
    float2 part;
    float2 leaf;
    float tint [[flat]];
};

// A tree's chance, of its turn and its tint alone: the top byte of its
// packed word carries flags, which leave a tree its kind and its picture
// (TreeShare.side).
static inline uint treeChance(uint packed) {
    return (packed & 0x00FFFFFFu) * 0x9E3779B1u;
}

// Whether the draw leaves a tree to the other kind its tile stands.
static inline bool isOfOtherKind(uint packed, constant TreeTile& tile) {
    return tile.share != 0u && (treeChance(packed) >> 31) != tile.share - 1u;
}

// A tree's scale about its foot. The trees a finer tile adds share one
// reduction at a zoom, the model, the sprite and the shadow alike.
static inline float treeScale(TreeInstance instance, constant TreeTile& tile) {
    float reduction = tile.infillReduction * float(instance.packed >> 31);
    return instance.height * tile.heightScale * (1.0 - reduction);
}

static inline float2 turned(float2 point, float sinTurn, float cosTurn) {
    return float2(point.x * cosTurn - point.y * sinTurn,
                  point.x * sinTurn + point.y * cosTurn);
}

// How a tree differs from its model: how much wider and how much taller it
// stands, by its own chance, so a wood is not one tree many times. The model,
// the sprite and the shadow are all stretched by the same two numbers.
static inline float2 treeStretch(uint packed) {
    uint chance = (packed & 0x00FFFFFFu) * 0x85EBCA6Bu;
    float slender = float((chance >> 8) & 0xFFu) / 255.0;
    float size = mix(0.85, 1.15, float((chance >> 20) & 0xFFu) / 255.0);
    return size * float2(mix(1.2, 0.85, slender), mix(0.85, 1.2, slender));
}

static inline bool treeIsCap(TreeVertexIn vertexIn) {
    return vertexIn.normal.w == 0.0 && vertexIn.shading.z > 0.0;
}

static inline bool treeIsFrond(TreeVertexIn vertexIn) {
    return vertexIn.normal.w < 0.0;
}

// Branches carry their outline in the model. The angle is in hundredths
// of a milliradian, the sprite radius in thousandths of the tree height
// and the maximum radius in centimetres. Shading.w is in model metres.
static inline bool treeIsBranch(TreeVertexIn vertexIn) {
    return vertexIn.normal.w > 0.0 && vertexIn.normal.w < 1.0;
}

/// How far a brush's lightest and darkest strokes move a point along its
/// part's gradient, in gradients.
constant float kTreeBrushStrength = 1.09;

// The brush changes the crown gradient or the brightness of the trunk,
// never coverage. Plain trunks have no brush coordinates. The palm stem
// uses a narrow strip beside the leaflets in the same texture.
static inline float treePaintedHeight(float2 part, float2 uv, texture2d<half> brush) {
    if (is_null_texture(brush) || (part.y > 0.5 && uv.x == 0.0)) {
        return part.x;
    }
    constexpr sampler strokes(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
    float paint = float(brush.sample(strokes, uv).r) - 0.5;
    return saturate(part.x + kTreeBrushStrength * paint);
}

/// The radius a cap's `shading.z` counts in, in the model's metres.
constant float kTreeCapRadiusUnit = 4.0;
/// How far a cap's middle stands out towards the viewer, in its radii, so
/// two caps that cross trade places along a curve and not at once.
constant float kTreeCapBulge = 0.5;

// A vertex of a cap, stood about the cap's centre for a viewer in the unit
// direction `toward`: where it lies from the centre in the cap's radii, where
// it faces and how far up the crown it is. It faces away from the crown's
// middle (`fromCrownMiddle`, the cap's centre from there in the cap's radii
// and the viewer's space), so the light falls on the crown as on one body and
// the caps do not read as balls apart.
struct TreeCapPoint {
    float3 offset;
    float3 normal;
    float crownHeight;
    /// Position in the viewer's plane, in crown heights from its centre.
    float2 leaf;
};

// A cap's centre from the middle of the crown, in the cap's radii and the
// model's space. The crown height follows from the vertical radius.
static inline float3 treeCapFromCrownMiddle(TreeVertexIn vertexIn) {
    float radius = vertexIn.shading.z * kTreeCapRadiusUnit;
    float height = (vertexIn.shading.x - 0.5) / max(vertexIn.shading.w, 1e-3);
    return float3(vertexIn.position.xy / radius, height * (1.0 - vertexIn.normal.z));
}

static inline TreeCapPoint treeCapPoint(TreeVertexIn vertexIn, float3 toward, float3 fromCrownMiddle) {
    // Face the eye in the space where the cap is round. Compress the
    // result along the trunk, so a flat crown still looks full from above.
    float aspect = 1.0 - vertexIn.normal.z;
    toward = normalize(float3(toward.xy * aspect, toward.z));
    fromCrownMiddle.z /= aspect;

    // Rotate the horizontal plane from +Z to the view along the shortest
    // arc. A horizontal bearing would spin the brush at the overhead view.
    float3 bisector = toward + float3(0.0, 0.0, 1.0);
    float3 right = bisector.z > 1e-4 ? float3(1.0, 0.0, 0.0) - bisector * (toward.x / bisector.z)
                                     : float3(1.0, 0.0, 0.0);
    float3 up = cross(toward, right);
    float2 rim = vertexIn.normal.xy;
    bool isMiddle = dot(rim, rim) < 0.25;
    float3 across = right * rim.x + up * rim.y;

    TreeCapPoint point;
    point.offset = isMiddle ? toward * kTreeCapBulge : across;
    point.offset.z *= aspect;
    float3 onBall = isMiddle ? toward : across;
    point.normal = normalize(fromCrownMiddle + onBall);
    point.crownHeight = saturate(vertexIn.shading.x + onBall.z * vertexIn.shading.w);
    // Project all caps onto the same plane so a stroke continues across a seam.
    float2 centre = float2(dot(fromCrownMiddle, right), dot(fromCrownMiddle, up));
    point.leaf = (centre + rim) * vertexIn.shading.w * float2(1.15, -1.15);
    return point;
}

/// What a frond's outlines count in, in the model's metres: the one seen
/// from the side across and up, the one seen from above both ways. The
/// model's format fixes them (TreeModelContents).
constant float2 kTreeFrondSideUnit = float2(3.35, 2.40);
constant float kTreeFrondTopUnit = 3.35;

struct TreeFrondPoint {
    float3 offset;
    float3 normal;
};

// Each frond has two outlines with the same brush coordinates. Interpolate
// them in the viewer's plane so even a leaf seen edge-on keeps its width.
// The model, the sprite and the shadow all use the same pair of outlines.
static inline TreeFrondPoint treeFrondPoint(TreeVertexIn vertexIn, float3 toward, float3 right, float sinTurn) {
    float3 up = cross(toward, right);
    float overhead = smoothstep(0.15, 0.96, toward.z);
    // Decode the two offsets from the head of the trunk in model metres.
    float2 side = vertexIn.normal.xy * kTreeFrondSideUnit;
    float2 top = (vertexIn.shading.xy * 2.0 - 1.0) * kTreeFrondTopUnit;
    float2 point = mix(side, top, overhead);

    // All vertices of one frond share a depth and tilt. Vary its reach
    // with the tree's turn, keeping the base anchored at the trunk.
    float layer = -vertexIn.normal.w;
    float lean = sin(layer * 14.7 + sinTurn * 4.0);
    point.x += lean * 0.10 * point.y;
    point.y += lean * 0.116 * point.x;
    point *= 1.0 + 0.083 * lean;
    float angle = mix(0.155, 0.67, overhead) * sinTurn;
    point = turned(point, sin(angle), cos(angle));

    TreeFrondPoint frond;
    frond.offset = right * point.x + up * point.y + toward * (0.15 + 0.26 * layer);
    frond.normal = normalize(toward * 0.78 + right * point.x * 0.26 + up * (0.54 + point.y * 0.34));
    return frond;
}

// Perspective separates the crown and the foot at the edges of the map
// even at zero pitch. Move each point along the horizontal towards the eye
// in proportion to its height. At full correction a vertical line projects
// to its foot, while ground contact and the depth of the tree are preserved.
static inline float3 treeOverheadPosition(float3 point, float3 eye, float overhead) {
    if (overhead > 0.0) {
        point.xy += (eye.xy - point.xy) * (overhead * point.z / max(eye.z, 1e-6));
    }
    return point;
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
    float scale = treeScale(instance, tile);
    float2 stretch = treeStretch(instance.packed);

    float3 local = vertexIn.position * scale * float3(stretch.x, stretch.x, stretch.y);
    float3 placed = float3(turned(local.xy, sinTurn, cosTurn) + instance.position, local.z);
    float4 worldPosition = tile.modelMatrix * float4(placed, 1.0);

    float3 normal = vertexIn.normal.xyz;
    float3 turnedNormal = float3(turned(normal.xy, sinTurn, cosTurn), normal.z);
    float3x3 normalMatrix = float3x3(tile.modelMatrix[0].xyz, tile.modelMatrix[1].xyz, tile.modelMatrix[2].xyz);
    float3 worldNormal = normalize(normalMatrix * turnedNormal);
    float2 part = vertexIn.shading.xy;
    float2 leaf = vertexIn.shading.zw;
    if (treeIsBranch(vertexIn)) {
        // Keep the fork continuous as it recedes. Expand along the ring's
        // normal only once the projected radius drops below its outline.
        float3 toward = -float3(camera.matrix[0].w, camera.matrix[1].w, camera.matrix[2].w);
        float depth = dot(camera.eye - worldPosition.xyz, toward);
        float worldScale = scale * length(tile.modelMatrix[0].xyz);
        float radius = vertexIn.shading.w * worldScale * stretch.x;
        float angularRadius = vertexIn.normal.w * (127.0 * 1e-5);
        float limit = vertexIn.shading.z * (255.0 * 0.01) * worldScale;
        worldPosition.xyz += worldNormal * max(0.0, min(depth * angularRadius, limit) - radius);
        part.y = 1.0;
        leaf = float2(0.0);
    } else if (treeIsFrond(vertexIn)) {
        // Use the camera axes even at zero pitch, where the bearing to
        // a tree directly below the eye is undefined.
        float3 right = normalize(float3(camera.matrix[0].x, camera.matrix[1].x, 0.0));
        float3 toward = normalize(-float3(camera.matrix[0].w, camera.matrix[1].w, camera.matrix[2].w));
        TreeFrondPoint frond = treeFrondPoint(vertexIn, toward, right, sinTurn);
        float worldScale = scale * length(tile.modelMatrix[0].xyz);
        worldPosition.xyz += frond.offset * float3(stretch.x, stretch.x, stretch.y) * worldScale;
        worldNormal = frond.normal;
        part = float2(vertexIn.normal.z, 0.0);
    } else if (treeIsCap(vertexIn)) {
        // Use one view direction for the whole crown, including trees directly
        // under the camera. Express the stretched centres in the caps' radii.
        float3 fromMiddle = treeCapFromCrownMiddle(vertexIn);
        float capScale = sqrt(stretch.x * stretch.y);
        float worldScale = length(tile.modelMatrix[0].xyz);
        float radius = vertexIn.shading.z * kTreeCapRadiusUnit * scale * worldScale * capScale;
        fromMiddle *= float3(stretch.x, stretch.x, stretch.y) / capScale;
        fromMiddle = normalMatrix * float3(turned(fromMiddle.xy, sinTurn, cosTurn), fromMiddle.z) / worldScale;
        float3 toEye = camera.eye - worldPosition.xyz + fromMiddle * radius;
        toEye.xy *= 1.0 - tile.overhead;
        TreeCapPoint cap = treeCapPoint(vertexIn, toEye, fromMiddle);
        worldPosition.xyz += cap.offset * radius;
        worldNormal = cap.normal;
        part.x = cap.crownHeight;
        leaf = cap.leaf + (float(instance.packed & 0xFFu) / 32.0) * float2(0.73, 0.37);
    }

    worldPosition.xyz = treeOverheadPosition(worldPosition.xyz, camera.eye, tile.overhead);
    TreeVertexOut out;
    // Every vertex at one point: nothing is rasterised.
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * worldPosition;
    out.worldPosition = worldPosition.xyz;
    out.worldNormal = half3(worldNormal);
    out.part = part;
    out.leaf = leaf;
    out.tint = tint;
    return out;
}

// A soft directional light over the palette's colours: most of the colour
// stands whatever the light, the sun side a little brighter, so the crown
// reads as a volume and its underside keeps its green. No shadow map: the
// trees are not in it, and shade the ground through its mask instead.
fragment half4 treeFragmentShader(TreeVertexOut in [[stage_in]],
                                  texture2d<half> brush [[texture(0)]],
                                  constant TreeFrame& frame [[buffer(7)]],
                                  constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]]) {
    half3 normal = normalize(in.worldNormal);
    half diffuse = max(dot(normal, half3(frame.lightDirection.xyz)), 0.0h);
    half shade = 0.68h + 0.26h * diffuse + 0.06h * saturate(normal.z);
    // The palette's colours by the point's part and depth in the crown.
    // The tint runs from a shade darker to a shade lighter, so a wood is
    // not one green.
    float height = treePaintedHeight(in.part, in.leaf, brush);
    float3 crown = mix(frame.crownShadeColor.rgb, frame.crownColor.rgb, height);
    float3 trunk = frame.trunkColor.rgb * (0.85 + 0.2 * height);
    float3 base = (in.part.y > 0.5 ? trunk : crown) * (0.86 + 0.28 * in.tint);
    half4 color = half4(half3(base) * shade, 1.0h);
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
    float scale = treeScale(instance, tile) * length(tile.modelMatrix[0].xyz);
    float3 foot = (tile.modelMatrix * float4(instance.position, 0.0, 1.0)).xyz;

    float3 toTree = foot + float3(0.0, 0.0, centreHeight * scale * treeStretch(instance.packed).y) - camera.eye;
    float distance = length(toTree.xy);
    float2 ahead = distance > 1e-6 ? toTree.xy / distance : float2(0.0, 1.0);
    float chance = float(treeChance(instance.packed) >> 24) / 256.0;
    float lastElevation = sprite.views.x - 1.0;
    float step = clamp(atan2(-toTree.z, distance * (1.0 - tile.overhead)) / (0.5 * M_PI_F), 0.0, 1.0) * lastElevation;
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
    float2 stretch = treeStretch(instance.packed);
    float across = (corner.x * 2.0 - 1.0) * radius * stretch.x;
    float along = mix(-radius * stretch.x * sinElevation,
                      radius * stretch.x * sinElevation + height * stretch.y * cosElevation,
                      corner.y);
    float3 worldPosition = foot + scale * (right * across + up * along - away * (centreHeight * stretch.y * sinElevation));

    worldPosition = treeOverheadPosition(worldPosition, camera.eye, tile.overhead);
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
    float2 leaf;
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
    float2 part = vertexIn.shading.xy;
    float2 leaf = vertexIn.shading.zw;
    float3 toward = float3(0.0, -cosElevation, sinElevation);
    if (treeIsBranch(vertexIn)) {
        // A sprite has no camera distance at bake time. Use the branch's
        // minimum radius in the picture instead.
        float spriteRadius = vertexIn.shading.y * (255.0 * 0.001) * height;
        point += normal * max(0.0, spriteRadius - vertexIn.shading.w);
        part.y = 1.0;
        leaf = float2(0.0);
    } else if (treeIsFrond(vertexIn)) {
        TreeFrondPoint frond = treeFrondPoint(vertexIn, toward, float3(1.0, 0.0, 0.0), bake.angles.z);
        point += frond.offset;
        normal = frond.normal;
        part = float2(vertexIn.normal.z, 0.0);
    } else if (treeIsCap(vertexIn)) {
        // A cap turns to the picture's camera, which looks along y of the
        // turned model, down by its height over the horizon.
        float3 fromMiddle = treeCapFromCrownMiddle(vertexIn);
        fromMiddle = float3(turned(fromMiddle.xy, bake.angles.z, bake.angles.w), fromMiddle.z);
        TreeCapPoint cap = treeCapPoint(vertexIn, toward, fromMiddle);
        point += cap.offset * (vertexIn.shading.z * kTreeCapRadiusUnit);
        normal = cap.normal;
        part.x = cap.crownHeight;
        leaf = cap.leaf;
    }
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
    out.part = part;
    out.leaf = leaf;
    return out;
}

fragment TreeImpostorBakeFragmentOut treeImpostorBakeFragmentShader(TreeImpostorBakeVertexOut in [[stage_in]],
                                                                     texture2d<half> brush [[texture(0)]]) {
    TreeImpostorBakeFragmentOut out;
    out.facing = half4(half3(normalize(in.normal) * 0.5 + 0.5), 1.0h);
    // The leaves' pattern is in the picture, so a sprite has it as the model does.
    out.part = half4(half(treePaintedHeight(in.part, in.leaf, brush)), half(in.part.y), 0.0h, 1.0h);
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
    float2 stretch = treeStretch(instance.packed);
    float2 local = fall * mix(-radius * stretch.x, radius * stretch.x + shape.extent.y * stretch.y, corner.y)
        + float2(-fall.y, fall.x) * ((corner.x * 2.0 - 1.0) * radius * stretch.x);
    float2 point = instance.position + local * treeScale(instance, tile);
    float4 worldPosition = tile.modelMatrix * float4(point, 0.0, 1.0);

    TreeShadowVertexOut out;
    out.position = isOfOtherKind(instance.packed, tile) ? float4(0.0, 0.0, 0.0, 1.0) : camera.matrix * worldPosition;
    out.worldPoint = worldPosition.xy;
    out.uv = float2(corner.x, 1.0 - corner.y);
    return out;
}

// The factor the mask holds in shadow, faded with the distance as the shadow
// map's shadows are, so the trees' shadows end where the buildings' do. The
// pipeline keeps the smaller of it and what the mask has. The mask has two
// channels and Metal refuses a pipeline whose fragment stage returns fewer:
// the green is the ground shade's, which the pipeline's write mask leaves
// as it is.
fragment half2 treeShadowFragmentShader(TreeShadowVertexOut in [[stage_in]],
                                        constant Shadow& shadow [[buffer(5)]],
                                        texture2d<half> picture [[texture(0)]],
                                        sampler pictureSampler [[sampler(0)]]) {
    float cover = float(picture.sample(pictureSampler, in.uv).r);
    return half2(half(1.0 - cover * shadow.strength * shadowCascadeBlend(shadow, in.worldPoint).fade), 1.0h);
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
    float3 point = vertexIn.position;
    if (treeIsFrond(vertexIn)) {
        float3 sun = normalize(float3(shape.axis.zw, 1.0));
        float3 right = float3(fall.y, -fall.x, 0.0);
        point += treeFrondPoint(vertexIn, sun, right, 0.0).offset;
    } else if (treeIsCap(vertexIn)) {
        // Project the same silhouette from the direction of the sun.
        TreeCapPoint cap = treeCapPoint(vertexIn, float3(shape.axis.zw, 1.0), float3(0.0));
        bool isRim = dot(vertexIn.normal.xy, vertexIn.normal.xy) >= 0.25;
        point += cap.offset * (isRim ? vertexIn.shading.z * kTreeCapRadiusUnit : 0.0);
    }
    float2 ground = point.xy - shape.axis.zw * point.z;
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
