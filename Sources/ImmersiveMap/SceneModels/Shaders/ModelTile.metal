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
//
// A wall of such a tile may have its windows drawn here, not modelled: its
// vertices say where on the wall they stand, counted in windows, and the
// fragment draws the window of its cell (drawnWindowCoverage). The drawing
// is a port of ImmersiveMapCore's model-tile.wgsl, which the other engines
// share, and a change to it is made there first.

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
    // xyz: the unit direction to the sun. w: the share of the day, one less
    // the frame's darkness.
    float4 sunAndDaylight;
    // rgb: the sky's colour. w: the metres of a world unit.
    float4 skyAndMetersPerUnit;
    // rgb: the horizon's colour. w: how much of the sky a curtain wall's
    // glass shows (ModelLightingSettings.glassReflection).
    float4 horizonAndReflection;
};

// A wall's shade toward the street, as a building's of `modelMeters`
// (`wallBaseShade`, RenderUniforms.h), by day alone: at night the walls are
// lit by their own lights.
static inline float modelWallShade(constant ModelTileLighting& lighting, float3 normal, float worldZ, float modelMeters) {
    float height = worldZ * lighting.skyAndMetersPerUnit.w;
    return mix(1.0, wallBaseShade(normal, height, modelMeters), lighting.sunAndDaylight.w);
}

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

// The 24-byte vertex of a tile of version 7.
struct CompactModelTileVertexIn {
    // As in ModelTileVertexIn.
    float3 position [[attribute(0)]];
    // Signed normalized bytes, a place on the octahedron.
    float2 normal [[attribute(1)]];
    float3 color [[attribute(2)]];
    // The code of the vertex's light, 255 for none.
    uint light [[attribute(3)]];
    // The bay and the storey the vertex stands at on a wall with drawn
    // windows, two shorts, in 256ths of a window's cell.
    uint2 cell [[attribute(4)]];
    // The drawn window and its glass, four bytes.
    uint4 windowAndGlass [[attribute(5)]];
    // The height of the vertex's model, its top over the ground in whole
    // metres, 0 for a height not known, which shades as a tower's.
    uint modelMeters [[attribute(6)]];
};

struct CompactModelTileVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 worldNormal;
    float3 color;
    // The corners of a triangle are of one light.
    uint light [[flat]];
    // Where on a wall with drawn windows the fragment is: x in bays, y in
    // storeys.
    float2 cell;
    // The window in the low byte and its glass's RGB in the next three.
    // 0 is ordinary paint. A zero-width special case carries wall lighting.
    uint window [[flat]];
    // The height of the model's top over the ground, metres: what its walls
    // shade toward the ground by (`wallBaseShade`).
    float modelMeters [[flat]];
};

// A direction out of its place on the octahedron |x| + |y| + |z| = 1 seen
// from above, whose lower half is folded out over the corners. Not of unit
// length.
static inline float3 octahedralNormal(float2 stored) {
    float z = 1.0 - abs(stored.x) - abs(stored.y);
    float fold = max(-z, 0.0);
    return float3(stored + select(float2(fold), float2(-fold), stored >= 0.0), z);
}

// A tile's models are one mesh and one draw: each vertex says how tall its
// own model is.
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
    out.cell = float2(vertexIn.cell) / 256.0;
    out.modelMeters = vertexIn.modelMeters == 0 ? kWallUnknownMeters : float(vertexIn.modelMeters);
    out.window = vertexIn.windowAndGlass.x | (vertexIn.windowAndGlass.y << 8) | (vertexIn.windowAndGlass.z << 16)
        | (vertexIn.windowAndGlass.w << 24);
    return out;
}

// IMSI v1. The first three attributes are shared by all placements.
// Metal advances the other stream once per instance, including baseInstance.
struct ModelPartIn {
    float3 position [[attribute(0)]];
    float4 normalBlend [[attribute(1)]];
    float2 uv [[attribute(2)]];
    float4 originHeight [[attribute(3)]];
    float3 partScale [[attribute(4)]];
    float4 colorLight [[attribute(5)]];
    float2 turn [[attribute(6)]];
    uint4 material [[attribute(7)]];
    float4 tint [[attribute(8)]];
    float4 uvTransform [[attribute(9)]];
};

// Local axes right, up, front. Tile axes east, north, up.
static inline float3 modelPartTurn(float3 v, float2 t) {
    return float3(v.x * t.x - v.z * t.y, -v.x * t.y - v.z * t.x, v.y);
}

vertex CompactModelTileVertexOut instancedModelTileVertexShader(ModelPartIn part [[stage_in]],
                                                                constant Camera& camera [[buffer(1)]],
                                                                constant float4x4& tileMatrix [[buffer(2)]],
                                                                constant float& depthBias [[buffer(3)]]) {
    float3 point = part.originHeight.xyz + modelPartTurn(part.position * part.partScale, part.turn);
    float3 world = (tileMatrix * float4(point, 1.0)).xyz;
    CompactModelTileVertexOut out;
    out.position = camera.matrix * float4(world + (camera.eye - world) * depthBias, 1.0);
    out.worldPosition = world;
    // The same bevel can span different window widths and heights. For
    // positive scales the cofactor gives the inverse transpose up to a
    // common factor, removed by normalize. No per-vertex division.
    float3 normal = part.normalBlend.xyz * part.partScale.yzx * part.partScale.zxy;
    out.worldNormal = normalize(modelPartTurn(normal, part.turn));
    out.color = mix(part.colorLight.rgb, part.tint.rgb, part.normalBlend.w);
    out.light = uint(round(part.colorLight.w * 255.0));
    out.cell = part.uvTransform.xy + part.uv * part.uvTransform.zw;
    out.modelMeters = part.originHeight.w == 0.0 ? kWallUnknownMeters : part.originHeight.w;
    out.window = part.material.x | (part.material.y << 8) | (part.material.z << 16) | (part.material.w << 24);
    return out;
}

// A vertex of the meshes the models that stand in for no building cast
// their own shadows by (CompactModelTile.shadowVertices): a position alone,
// as in ModelTileVertexIn.
struct ModelTileShadowVertexIn {
    float3 position [[attribute(0)]];
};

// Depth-only vertex of the shadow map pass: no fragment function, the
// rasterizer writes bare depth.
vertex float4 modelTileShadowVertexShader(ModelTileShadowVertexIn vertexIn [[stage_in]],
                                          constant ShadowCasterMatrices& casters [[buffer(1)]],
                                          constant float4x4& modelMatrix [[buffer(2)]]) {
    return casters.lightProjectionView * (modelMatrix * float4(vertexIn.position, 1.0));
}

vertex float4 instancedModelTileShadowVertexShader(ModelPartIn part [[stage_in]],
                                                    constant ShadowCasterMatrices& casters [[buffer(1)]],
                                                    constant float4x4& tileMatrix [[buffer(2)]]) {
    float3 point = part.originHeight.xyz + modelPartTurn(part.position * part.partScale, part.turn);
    return casters.lightProjectionView * (tileMatrix * float4(point, 1.0));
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

// How bright a face is by how it is turned, before any shadow: an even light
// from all around, more on what faces the sun and a little more on what
// faces up, so a roof, a wall in the sun and a wall beside it are three
// tones and a round form reads as round. The numbers are the ones the
// models are made under, the light of the landmarks editor's own viewer,
// whose palettes are tuned to it. A roof under the default sun comes out
// at about 1, as the roof of the map's own building beside it does.
constant float kModelLightAmbient = 0.74;
constant float kModelLightSun = 0.26;
constant float kModelLightUp = 0.05;

static inline float modelTileFaceLight(float3 normal, float3 lightDirection) {
    return kModelLightAmbient + kModelLightSun * max(dot(normal, lightDirection), 0.0) + kModelLightUp * normal.z;
}

// The color takes the face's light, and darkens where the shadow map says
// the sun is occluded. The channel values are sampled raw, with no sRGB
// decode, as every model texture is.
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
    float3 normal = normalize(in.worldNormal);
    half shadowFactor = half(sampleShadowFactor(shadow, shadowMap, in.worldPosition, normal));
    half faceLight = half(modelTileFaceLight(normal, shadow.lightDirection));
    half3 color = base.rgb * faceLight * shadowColorMultiplier(shadow, shadowFactor) * half3(lighting.wall.xyz)
        * half(modelWallShade(lighting, normal, in.worldPosition.z, kWallUnknownMeters));
    if (lighting.wall.w > 0.0) {
        float4 light = modelTileLight(lighting, baseColorTextures, in.lightUV, in.layer);
        if (light.w > 0.0) {
            color = light.w > 1.5 ? base.rgb * half3(light.xyz) : half3(light.xyz);
        }
    }
    return half4(applyGroundFog(color, in.worldPosition, groundFog), 1.0h);
}

// The windows drawn on a wall. A window's byte: in its low four bits how
// wide it is in sixteenths of a bay, in the next three how tall, (2 + n) / 10
// of a storey, in the top bit whether its head is an arch.

// A wall's light is the first of its building's lights, and each room
// takes one of the building's own, or none: not every room has its light on.
// The lights' rows are the landmarks editor's lamps: a home's are the twelve
// from row 0, which light 385 rooms of 1000 between them, an office's the
// four from row 12, half of its rooms. Any other row is that one light on
// every window.
constant uint kDrawnWindowHomeFirst = 0;
constant uint kDrawnWindowHomeCount = 12;
constant float kDrawnWindowHomeShare = 0.385;
constant uint kDrawnWindowOfficeFirst = 12;
constant uint kDrawnWindowOfficeCount = 4;
constant float kDrawnWindowOfficeShare = 0.5;
// Four possible office widths, from two to five windows on a floor.
constant float kDrawnWindowOfficeWidths = 4.0;

// Flush glass and measured curtain frames: 14 or 15 sixteenths wide, 9/10 high.
static inline bool isCurtainWindow(uint window) {
    return (window & 254) == 126;
}

// The generator's b.uplight. The window encoder always gives real panes
// a positive width. On this solid face RGB is the strength-scaled tint and
// the vertical coordinate is in 64ths of the wash height (cells use 256).
constant uint kUplight = 16;
// The other zero-width codes of a face (CompactModelTile.sharedSurface,
// modelledPane): a surface of the shared library, and a modelled pane lit
// as the painted window of its room.
constant uint kSharedSurface = 0x20;
constant uint kModelledPane = 0x30;

static inline float3 wallUplight(float3 base, float3 tint, float height, float dark) {
    float fade = saturate(1.0 - height * 4.0);
    return base + (float3(1.0) - base) * tint * smoothstep(0.025, 0.7, dark) * fade * fade;
}

// By day one window is a little lighter or darker than the next, by this
// much either way: a wall of glass is no flat paint.
constant float kDrawnWindowTone = 0.09;
// At night a window with no light on still has the sky in it: this much of
// its own color, and a little of the night's blue.
constant float kDrawnWindowNightGlass = 0.22;
constant float3 kDrawnWindowNightSky = float3(0.004, 0.012, 0.035);
// How much darker the glass is under the window's head than at its sill, the
// shade of the wall's own thickness over it.
constant float kDrawnWindowHeadShade = 0.22;
// A cell this many pixels across, and narrower, shows no single window: the
// wall takes the windows' share of the glass evenly. Wider than the second,
// every window is drawn.
constant float kDrawnWindowFadeStartPixels = 1.2;
constant float kDrawnWindowFadeEndPixels = 3.5;

static inline float3 drawnWindowGlass(uint window) {
    return float3(float((window >> 8) & 255), float((window >> 16) & 255), float(window >> 24)) / 255.0;
}

// Resolve the style's own-color flag before averaging adjacent lights.
static inline float4 windowLamp(constant ModelTileLighting& lighting, uint code, uint window) {
    float4 lamp = lightOfCode(lighting, code);
    if (lamp.w > 1.5) {
        return float4(drawnWindowGlass(window) * lamp.rgb, 1.0);
    }
    return lamp;
}

// Two numbers from 0 to 1 a window, the same at every zoom and from every side.
static inline float2 drawnWindowHash(float2 cell, uint window) {
    uint2 at = as_type<uint2>(int2(floor(cell)));
    uint h = (window & 255) ^ (at.x * 0x9e3779b9u) ^ (at.y * 0x85ebca6bu);
    h = (h ^ (h >> 16)) * 0x7feb352du;
    h = (h ^ (h >> 15)) * 0x846ca68bu;
    h = h ^ (h >> 16);
    return float2(float(h & 0xffffu), float(h >> 16)) / 65535.0;
}

// The light of a window of a wall whose light is the row `first`, unlit for
// a room with its light off.
static float4 drawnWindowLight(constant ModelTileLighting& lighting, uint first, float2 cell, uint window) {
    uint count = 1;
    float share = 1.0;
    if (first == kDrawnWindowHomeFirst) {
        count = kDrawnWindowHomeCount;
        share = kDrawnWindowHomeShare;
    } else if (first == kDrawnWindowOfficeFirst) {
        count = kDrawnWindowOfficeCount;
        share = kDrawnWindowOfficeShare;
    }
    float2 room = floor(cell);
    bool curtain = first == kDrawnWindowOfficeFirst && isCurtainWindow(window);
    if (first == kDrawnWindowHomeFirst) {
        // Twelve bays fit whole groups of two, three or four windows.
        // Stagger the sections across floors and vary occupancy by section.
        // Only the lamp address changes. The physical panes stay in place.
        float offset = 5.0 * room.y;
        float bay = room.x + offset + 0.5;
        float2 section = drawnWindowHash(float2(-1.0 - floor(bay / 12.0), room.y), window);
        float run = 2.0 + min(floor(section.x * 3.0), 2.0);
        room.x = floor(bay / run) * run - offset;
        share *= 0.55 + 0.9 * section.y;
    } else if (first == kDrawnWindowOfficeFirst) {
        // The storey's rooms: each as many windows wide as the storey's own
        // number says, begun where it says.
        float2 storey = drawnWindowHash(float2(-7.0, room.y), window);
        float run = 2.0 + floor(storey.x * kDrawnWindowOfficeWidths * 0.999);
        share *= 0.45 + 1.1 * storey.y;
        room.x = floor((room.x + floor(storey.y * run)) / run);
    }
    float2 hash = drawnWindowHash(room, window);
    if (hash.x >= share) {
        return float4(0.0);
    }
    if (first == kDrawnWindowOfficeFirst) {
        // Busy and quiet floors. Two of five offices use the overnight
        // lamp, the others follow the style's three evening switches.
        uint code = first + min(uint(hash.y * 5.0), count - 1);
        float4 lamp = windowLamp(lighting, code, window);
        if (lamp.w == 0.0) {
            return lamp;
        }
        float2 tint = drawnWindowHash(room + float2(41.0, 11.0), window);
        float3 cool = mix(float3(0.47, 0.85, 1.26), float3(0.99, 1.07, 1.2), smoothstep(0.12, 0.78, tint.x));
        float3 tone = tint.x > 0.85 ? float3(1.10, 1.0, 0.82) : cool;
        // Framed windows show less blue than a continuous curtain wall.
        float3 officeTone = curtain ? tone : mix(float3(1.0), tone, 0.5f);
        return float4(lamp.rgb * officeTone * (0.92 + 0.82 * tint.y), 1.0);
    }
    uint code = first + min(uint(hash.y * float(count)), count - 1);
    if (first == kDrawnWindowHomeFirst) {
        return windowLamp(lighting, code, window);
    }
    return lightOfCode(lighting, code);
}

// Area of a periodic row of panes from zero to x, independently per axis.
// A narrow bay may be subpixel while the next storey is still many pixels away.
static inline float2 paneArea(float2 x, float2 size) {
    return floor(x) * size + clamp(fract(x) - 0.5 * (1.0 - size), float2(0.0), size);
}

static inline float2 boxPaneArea(float2 local, float2 size, float2 width) {
    float2 p = local + 0.5;
    return saturate((paneArea(p + 0.5 * width, size) - paneArea(p - 0.5 * width, size)) / width);
}

// Integral of a smooth kernel over a repeating pane. A radius of at most
// half a cell reaches only this pane and the nearer of its two neighbours.
// The two axes resolve independently: an oblique wall can still show storeys
// after its mullions have disappeared.
static inline float2 adaptivePaneArea(float2 cell, float2 size, float2 frequency, float2 box) {
    if (all(frequency >= float2(1.0))) {
        return size;
    }
    float2 radius = clamp(1.3 * frequency, float2(1.0e-5), float2(0.5));
    float2 d = abs(fract(cell) - 0.5);
    float2 edge = 0.5 * size + d;
    float2 here = smoothstep(-radius, radius, 0.5 * size - d) - smoothstep(-radius, radius, -edge);
    float2 neighbour = smoothstep(-radius, radius, edge - 1.0);

    // Ten pixels per cell keep the sharp box. At five use just the smooth kernel.
    float2 softened = mix(box, here + neighbour, smoothstep(float2(0.1), float2(0.2), frequency));

    // At two pixels per cell only groups of two still read. Keep the
    // storeys stronger than the mullions. The band over a pair has zero
    // mean and fades to uniform glass by one pixel per cell.
    float2 phase = abs(fract(cell * 0.5) - 0.5) * 2.0;
    float2 band = 1.0 - 2.0 * smoothstep(float2(0.0), float2(1.0), phase);
    float2 contrast = float2(0.32, 0.48) * min(size, 1.0 - size);
    float2 distant = size + band * contrast * (1.0 - smoothstep(float2(2.0 / 3.0), float2(1.0), frequency));
    return mix(softened, distant, smoothstep(float2(0.22), float2(0.5), frequency));
}

// A box filter over the adjacent rooms. Interpolate their emitted light,
// never their lamp codes. A full-size pane usually needs just one lookup.
static float4 filteredWindowLight(constant ModelTileLighting& lighting, uint first, float2 cell, uint window, float2 footprint) {
    float2 local = fract(cell) - 0.5;
    float2 pixel = clamp(footprint, float2(0.0001), float2(1.0));
    float2 next = sign(local);
    float2 overlap = saturate(0.5 - (0.5 - abs(local)) / pixel);
    if (first == kDrawnWindowHomeFirst || !isCurtainWindow(window)) {
        // A pixel crossing a thick frame only carries the neighbour's
        // light once it reaches its glass. Coverage is applied separately.
        float2 size = float2(float(window & 15u) / 16.0, (2.0 + float((window >> 4u) & 7u)) / 10.0);
        float2 reach = 0.5 * (size + pixel);
        float2 here = min(min(size, pixel), reach - abs(local));
        float2 other = max(reach + abs(local) - 1.0, float2(0.0));
        overlap = other / max(here + other, float2(1.0e-5));
    }
    float4 light = drawnWindowLight(lighting, first, cell, window);
    if (overlap.x > 0.0) {
        light = mix(light, drawnWindowLight(lighting, first, cell + float2(next.x, 0.0), window), overlap.x);
    }
    if (overlap.y > 0.0) {
        float4 other = drawnWindowLight(lighting, first, cell + float2(0.0, next.y), window);
        if (overlap.x > 0.0) {
            other = mix(other, drawnWindowLight(lighting, first, cell + next, window), overlap.x);
        }
        light = mix(light, other, overlap.y);
    }
    // Once whole floors fall within one pixel, converge to the mean of
    // the active lamps. A disabled lamp contributes neither light nor alpha.
    float far = smoothstep(0.7, 2.5, max(footprint.x * 0.32, footprint.y));
    if (far > 0.0 && first == kDrawnWindowHomeFirst) {
        float4 sum = float4(0.0);
        for (uint i = 0u; i < kDrawnWindowHomeCount; i++) {
            sum += windowLamp(lighting, first + i, window);
        }
        light = mix(light, sum * (kDrawnWindowHomeShare / float(kDrawnWindowHomeCount)), far);
    } else if (far > 0.0) {
        float4 others = windowLamp(lighting, first, window) + windowLamp(lighting, first + 1, window)
            + windowLamp(lighting, first + 2, window);
        float4 overnight = windowLamp(lighting, first + 3, window);
        // A framed office is halfway between neutral power (1.33) and curtain glass.
        float3 tint = isCurtainWindow(window) ? float3(1.0, 1.26, 1.48) : float3(1.165, 1.295, 1.405);
        float4 mean = (others + 2.0 * overnight) * (kDrawnWindowOfficeShare / 5.0) * float4(tint, 1.0);
        light = mix(light, mean, far);
    }
    return light;
}

// How much of the pixel is glass, 0 to 1, and in y how far up the window the
// pixel is, 0 at the sill and 1 at the head. `cellWidth` is how much of a
// cell a pixel covers on each axis, and `aspect` how many storeys wide a bay
// is on the wall, both taken by the caller before any discard. `frequency`
// is the number of cells a screen pixel holds along each gradient, and by
// `daylight` the windows are filtered by it (adaptivePaneArea): a far wall
// holds several windows a pixel, and sampling one of them shimmers. The
// night keeps its sampling.
static float3 drawnWindowCoverage(float2 cell, uint window, float2 cellWidth, float aspect,
                                  float2 frequency, float daylight) {
    float wide = float(window & 15) / 16.0;
    float tall = (2.0 + float((window >> 4) & 7)) / 10.0;
    float2 local = fract(cell) - 0.5;
    float2 width = max(cellWidth, float2(1.0e-5));
    bool arched = (window & 128) != 0;
    float2 size = float2(wide, tall);
    float2 box = float2(0.0);
    float area;
    float detail;
    float halfWide = 0.5 * wide * aspect;
    if (!arched) {
        // A non-arched pane is a rectangle, including a thick masonry frame.
        // A foreshortened bay must not erase the floors along the other axis.
        box = boxPaneArea(local, size, width);
        area = box.x * box.y;
        detail = 1.0 - smoothstep(0.25, 1.0, max(width.x, width.y));
    } else {
        // The signed distance in pixels to the jamb, sill or semicircular head.
        float2 inside = (0.5 * size - abs(local)) / width;
        float edge = min(inside.x, inside.y);
        float headFrom = tall * 0.5 - halfWide;
        if (headFrom > -tall * 0.5 && local.y > headFrom) {
            float fromCentre = length(float2(local.x * aspect, local.y - headFrom));
            edge = min(edge, (halfWide - fromCentre) / max(width.y, width.x * aspect));
        }
        // From afar the windows are their share of the wall.
        detail = smoothstep(kDrawnWindowFadeStartPixels, kDrawnWindowFadeEndPixels, 1.0 / max(width.x, width.y));
        area = mix(wide * tall, saturate(edge + 0.5), detail);
    }

    float rate = max(frequency.x, frequency.y);
    if (daylight > 0.0 && rate > 0.1) {
        float weight = smoothstep(0.0, 1.0, daylight);
        float2 pane = size;
        float2 at = cell;
        if (arched) {
            // Below five pixels replace the arch by a pane with the same
            // sill and area. Its half-circle occupies pi/4 of its rectangle.
            float loss = halfWide < tall ? (1.0 - 0.78539816) * halfWide : 0.0;
            pane.y -= loss;
            at.y += 0.5 * loss;
            box = boxPaneArea(fract(at) - 0.5, pane, width);
            weight *= smoothstep(0.1, 0.2, rate);
        }
        float2 filtered = adaptivePaneArea(at, pane, frequency, box);
        area = mix(area, filtered.x * filtered.y, weight);
        // Suppress the discontinuous per-room tint and head shade first.
        float resolved = 1.0 - smoothstep(0.125, 1.0 / 3.0, rate);
        detail = mix(detail, min(detail, resolved), weight);
    }
    return float3(area, saturate(local.y / tall + 0.5), detail);
}

// How many storeys wide a bay is on the wall, from how the wall's place and
// its cells change across the screen: the cells run evenly over a flat face,
// so each has one size in the world.
static inline float drawnWindowAspect(float3 dPdx, float3 dPdy, float2 dCdx, float2 dCdy) {
    float aa = dot(dPdx, dPdx);
    float ab = dot(dPdx, dPdy);
    float bb = dot(dPdy, dPdy);
    float determinant = aa * bb - ab * ab;
    if (determinant <= 1.0e-20) {
        return 1.0;
    }
    // The squared length of a cell coordinate's gradient over the wall.
    float bay = (bb * dCdx.x * dCdx.x - 2.0 * ab * dCdx.x * dCdy.x + aa * dCdy.x * dCdy.x) / determinant;
    float storey = (bb * dCdx.y * dCdx.y - 2.0 * ab * dCdx.y * dCdy.y + aa * dCdy.y * dCdy.y) / determinant;
    if (bay <= 1.0e-20 || storey <= 1.0e-20) {
        return 1.0;
    }
    return clamp(sqrt(storey / bay), 0.05, 20.0);
}

// The glass of a curtain wall by day: the sky reflected in it, more at a
// grazing view, the horizon's colour low and the sky's high, and the sun's
// glint where the pane mirrors the sun to the eye. A reflection holds more of
// the pane's own colour. The sun's glint is gone in a shadow, the reflection
// is not: it is no diffuse light. The values are divided by the face's light
// the caller multiplies the wall by. A port of `daylightGlass` in the core's
// model-tile.wgsl.
constant float kGlassFresnelBase = 0.34;
constant float kGlassFresnelGrazing = 0.52;
constant float kGlassPaneOwnColour = 0.75;
constant float kGlassGlintPower = 128.0;
constant float3 kGlassGlintColour = float3(1.08, 1.06, 1.03);

static inline float3 daylightGlass(constant ModelTileLighting& lighting,
                                   constant Shadow& shadow,
                                   float3 eye,
                                   float3 worldPosition,
                                   uint window,
                                   float3 normal,
                                   float3 glass,
                                   float faceLight,
                                   float shadowFactor) {
    float4 sun = lighting.sunAndDaylight;
    float share = sun.w * sun.w * saturate(lighting.horizonAndReflection.w);
    if (share <= 0.0 || !isCurtainWindow(window)) {
        return glass;
    }
    float3 view = normalize(eye - worldPosition);
    float3 ray = reflect(-view, normal);
    float grazing = 1.0 - saturate(abs(dot(normal, view)));
    float fresnel = kGlassFresnelBase + kGlassFresnelGrazing * pow(grazing, 5.0);
    float3 sky = mix(lighting.horizonAndReflection.rgb, lighting.skyAndMetersPerUnit.rgb,
                     0.32 + 0.68 * smoothstep(0.0, 0.55, ray.z));
    float reflection = fresnel * (0.54 + 0.46 * smoothstep(-0.7, 0.0, ray.z));
    float3 pane = mix(glass, drawnWindowGlass(window), kGlassPaneOwnColour);
    float visible = 1.0 - saturate((1.0 - shadowFactor) / max(shadow.strength, 0.0001));
    float lobe = pow(saturate(dot(ray, sun.xyz)), kGlassGlintPower);
    float specular = mix(lobe, lobe * lobe * lobe * lobe, 0.82);
    float glint = visible * smoothstep(0.0, 0.12, dot(normal, sun.xyz)) * specular;
    float3 reflected = mix(pane, sky / faceLight, reflection);
    float3 sunlit = mix(reflected, kGlassGlintColour / faceLight, glint);
    return mix(glass, sunlit, share);
}

// The same for a tile of version 7, its color and light the vertices'. A
// wall with drawn windows is the wall's color and the glass by the window's
// coverage, and at night its light is its windows', a share of them.
fragment half4 compactModelTileFragmentShader(CompactModelTileVertexOut in [[stage_in]],
                                              constant Camera& camera [[buffer(1)]],
                                              constant Shadow& shadow [[buffer(4)]],
                                              constant ModelTileLighting& lighting [[buffer(5)]],
                                              constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                              texture2d_array<half> surfaces [[texture(0)]],
                                              sampler surfaceSampler [[sampler(0)]],
                                              depth2d_array<float> shadowMap [[texture(1)]]) {
    // Taken before the discard.
    float2 cellDx = dfdx(in.cell);
    float2 cellDy = dfdy(in.cell);
    float3 placeDx = dfdx(in.worldPosition);
    float3 placeDy = dfdy(in.worldPosition);
    if (kModelTileClipsBelowGround && in.worldPosition.z < 0.0) {
        discard_fragment();
    }
    float3 geometric = normalize(in.worldNormal);
    float shadowFactor = sampleShadowFactor(shadow, shadowMap, in.worldPosition, geometric);
    uint shape = in.window & 255;
    bool drawsWindows = (shape & 15) != 0;
    float3 base = in.color;
    float3 normal = geometric;
    if (shape == kSharedSurface) {
        uint albedo = (in.window >> 8) & 255;
        uint relief = (in.window >> 16) & 255;
        float strength = float(in.window >> 24) / 255.0;
        uint layers = surfaces.get_width() > 1 ? surfaces.get_array_size() : 0u;
        if (albedo < layers) {
            float4 texel = float4(surfaces.sample(surfaceSampler, in.cell, albedo, gradient2d(cellDx, cellDy)));
            base *= albedo == relief ? texel.aaa : texel.rgb;
            if (relief < layers && strength > 0.0) {
                float3 map = texel.rgb;
                if (albedo != relief) {
                    map = float3(surfaces.sample(surfaceSampler, in.cell, relief, gradient2d(cellDx, cellDy)).rgb);
                }
                // Tangents from the actual surface coordinates, including
                // mirrored faces and curved returns. Keep the geometric
                // normal for shadow bias and for the shade at street level.
                float side = sign(cellDx.x * cellDy.y - cellDx.y * cellDy.x);
                float3 du = (placeDx * cellDy.y - placeDy * cellDx.y) * side;
                float3 dv = (placeDy * cellDx.x - placeDx * cellDy.x) * side;
                float3 t = du - geometric * dot(geometric, du);
                float3 b = dv - geometric * dot(geometric, dv);
                float3 delta = map * 2.0 - 1.0;
                if (min(dot(t, t), dot(b, b)) > 1e-30f) {
                    normal = normalize(geometric * max(0.001f, delta.z) +
                        (normalize(t) * delta.x + normalize(b) * delta.y) * strength);
                }
            }
        }
    }
    float faceLight = modelTileFaceLight(normal, shadow.lightDirection);
    float3 lit = faceLight * shadowColorMultiplier(shadow, shadowFactor) * lighting.wall.xyz
        * modelWallShade(lighting, geometric, in.worldPosition.z, in.modelMeters);
    float glassShare = 0.0;
    if (drawsWindows) {
        // Gradient lengths are independent of screen rotation. The box and
        // the night lights still need the full pixel footprint on the wall.
        float2 frequency = sqrt(cellDx * cellDx + cellDy * cellDy);
        float3 cover = drawnWindowCoverage(in.cell, in.window, abs(cellDx) + abs(cellDy),
                                           drawnWindowAspect(placeDx, placeDy, cellDx, cellDy),
                                           frequency, lighting.sunAndDaylight.w);
        glassShare = cover.x;
        // Its own tone, told only where the windows are told apart.
        float tone = 1.0 + kDrawnWindowTone * (drawnWindowHash(in.cell, in.window).y * 2.0 - 1.0) * cover.z;
        float3 glass = drawnWindowGlass(in.window) * tone
            * (1.0 - kDrawnWindowHeadShade * smoothstep(0.55, 1.0, cover.y) * cover.z);
        base = mix(in.color,
                   daylightGlass(lighting, shadow, camera.eye, in.worldPosition, in.window, normal, glass, faceLight, shadowFactor),
                   glassShare);
    }
    float3 color = base * lit;
    if (lighting.wall.w > 0.0) {
        float dark = saturate(1.0 - max(lighting.wall.x, max(lighting.wall.y, lighting.wall.z)));
        if (shape == kUplight) {
            color = wallUplight(color, drawnWindowGlass(in.window), in.cell.y, dark);
        } else if (shape == kModelledPane) {
            // A physical pane carries the exact same logical room address
            // and shape as its painted counterpart, at every detail level.
            uint pane = ((in.window >> 8) & 255u) | (uint(round(in.color.r * 255.0)) << 8)
                | (uint(round(in.color.g * 255.0)) << 16) | (uint(round(in.color.b * 255.0)) << 24);
            color += (in.color * kDrawnWindowNightGlass + kDrawnWindowNightSky) * dark;
            float4 light = drawnWindowLight(lighting, in.light, in.cell, pane);
            if (light.w > 0.0) {
                color = light.w > 1.5 ? in.color * light.xyz : light.xyz;
            }
        } else if (drawsWindows) {
            // The wall does not burn: its windows do, each by its own light,
            // and the others keep a little of the night sky.
            color += (drawnWindowGlass(in.window) * kDrawnWindowNightGlass + kDrawnWindowNightSky) * glassShare * dark;
            if (in.light == kDrawnWindowHomeFirst || in.light == kDrawnWindowOfficeFirst) {
                float4 glow = filteredWindowLight(lighting, in.light, in.cell, in.window, abs(cellDx) + abs(cellDy));
                color += (glow.rgb - color * glow.a) * glassShare;
            } else {
                float4 light = drawnWindowLight(lighting, in.light, in.cell, in.window);
                if (light.w > 0.0) {
                    float3 burning = light.w > 1.5 ? drawnWindowGlass(in.window) * light.xyz : light.xyz;
                    color = mix(color, burning, glassShare);
                }
            }
        } else {
            float4 light = lightOfCode(lighting, in.light);
            if (light.w > 0.0) {
                color = light.w > 1.5 ? in.color * light.xyz : light.xyz;
            }
        }
    }
    return half4(applyGroundFog(half3(color), in.worldPosition, groundFog), 1.0h);
}
