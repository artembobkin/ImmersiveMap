// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "../../Render/Shaders/Shared/RenderUniforms.h"
#include "../../Render/Shaders/Shared/GroundFog.h"

// The roads of a road tile (PreparedRoadTile): the decks, their undersides
// and sides and what holds them up, one vertex buffer and one index buffer
// a tile, drawn in one call under the tile's matrix. They draw on the flat
// map only, as the buildings and the models do.
//
// A vertex stands on the tile's own grid: x east and y north in steps, its
// height in centimetres over the tile's base. The draw's matrix takes the
// three from there into the flat world.
//
// A vertex names its object, and the fragment reads the object's records
// from the tile's paint table: its material, whose colour the frame's style
// has, and, for a deck, what is painted on it. Paint is decided by the
// fragment from the deck's own u and v, metres across and along the road,
// so a line stays where it is on the road however the deck is cut into
// triangles and tiles: v never starts over at a tile's edge.
//
// A port of ImmersiveMapCore's road-tile.wgsl, which the other engines
// share, and a change to the drawing is made there first.

constant uint kRoadMaterialCount = 16;
constant uint kRoadPaintCount = 4;

// The frame's colours (RoadTileStyleUniform): a material's by its code and
// a paint's by its code, and in `light` what a surface's colour is
// multiplied by, 1 by day.
struct RoadStyle {
    float4 materials[kRoadMaterialCount];
    float4 paints[kRoadPaintCount];
    float4 light;
};

constant uint kRoadObjectRecords = 3;
constant uint kRoadLineRecords = 3;
constant uint kRoadMarkRecords = 2;
constant uint kRoadHatchRecords = 10;
constant uint kRoadMostLines = 8;
constant uint kRoadMostMarks = 8;
constant uint kRoadMostHatches = 4;
constant uint kRoadMostHatchPoints = 16;
constant float kRoadKindDeck = 0.0;
constant uint kRoadTakesShadows = 2;
constant uint kRoadMarkStopLine = 0;
constant uint kRoadMarkCrossing = 1;
constant uint kRoadMarkArrow = 3;
constant uint kRoadMarkText = 4;

struct RoadTileVertexIn {
    // The place, the height and the object, four unsigned shorts.
    uint4 placeAndObject [[attribute(0)]];
    float2 normal [[attribute(1)]];
    float2 uv [[attribute(2)]];
};

struct RoadTileVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 worldNormal;
    float2 uv;
    uint object [[flat]];
};

// A direction out of its place on the octahedron (ModelTile.metal has the
// same under its own name).
static inline float3 roadOctahedralNormal(float2 stored) {
    float z = 1.0 - abs(stored.x) - abs(stored.y);
    float fold = max(-z, 0.0);
    return float3(stored + select(float2(fold), float2(-fold), stored >= 0.0), z);
}

vertex RoadTileVertexOut roadTileVertexShader(RoadTileVertexIn in [[stage_in]],
                                              constant Camera& camera [[buffer(1)]],
                                              constant float4x4& modelMatrix [[buffer(2)]]) {
    float4 worldPosition = modelMatrix * float4(float3(in.placeAndObject.xyz), 1.0);
    RoadTileVertexOut out;
    out.position = camera.matrix * worldPosition;
    out.worldPosition = worldPosition.xyz;
    out.worldNormal = normalize(roadOctahedralNormal(in.normal));
    out.uv = in.uv;
    out.object = in.placeAndObject.w;
    return out;
}

struct RoadTileShadowVertexIn {
    // The place and the height, the first three of four unsigned shorts.
    uint4 place [[attribute(0)]];
};

// The casters: the tile's shadow mesh under the light's projection-view
// and the tile's matrix. Depth-only: no fragment function, the rasterizer
// writes bare depth, clamped onto the near plane by the draw.
vertex float4 roadTileShadowVertexShader(RoadTileShadowVertexIn in [[stage_in]],
                                         constant ShadowCasterMatrices& casters [[buffer(1)]],
                                         constant float4x4& modelMatrix [[buffer(2)]]) {
    return casters.lightProjectionView * (modelMatrix * float4(float3(in.place.xyz), 1.0));
}

// The light of a face by how it is turned, the models' own numbers
// (modelTileFaceLight): a deck under the default sun comes out at about 1.
static inline float roadFaceLight(float3 normal, float3 lightDirection) {
    return 0.74 + 0.26 * max(dot(normal, lightDirection), 0.0) + 0.05 * normal.z;
}

// How much of a pixel `width` wide at `x` lies in the stretch from `start`
// to `end`: a box filter, so a stripe narrower than a pixel is its share of
// it.
static inline float roadSpanCover(float x, float width, float start, float end) {
    float w = max(width, 1.0e-6);
    return saturate((min(x + 0.5 * w, end) - max(x - 0.5 * w, start)) / w);
}

// The length of paint from 0 to x of a pattern that paints the first `on`
// of every `period`.
static inline float roadDashArea(float x, float on, float period) {
    float whole = floor(x / period);
    return whole * on + min(x - whole * period, on);
}

// How much of a pixel `width` wide at `x` such a pattern paints. A pixel
// that holds whole periods takes the pattern's share.
static inline float roadDashCover(float x, float width, float on, float period) {
    float w = max(width, 1.0e-6);
    return saturate((roadDashArea(x + 0.5 * w, on, period) - roadDashArea(x - 0.5 * w, on, period)) / w);
}

// The paint of one line at a place of the deck: its colour code and how
// much of the pixel it covers.
static float2 roadLineCover(constant float4* roadPaint, uint first, float2 uv, float2 pixel) {
    float4 run = roadPaint[first];
    float4 style = roadPaint[first + 1];
    float4 more = roadPaint[first + 2];
    float along = roadSpanCover(uv.y, pixel.y, run.x, run.y);
    if (along <= 0.0) { return float2(0.0); }
    float share = saturate((uv.y - run.x) / (run.y - run.x));
    float off = abs(uv.x - mix(run.z, run.w, share));
    float across;
    if (more.x > 0.0) {
        across = roadSpanCover(off, pixel.x, 0.5 * more.x, 0.5 * more.x + style.y);
    } else {
        across = roadSpanCover(uv.x - mix(run.z, run.w, share), pixel.x, -0.5 * style.y, 0.5 * style.y);
    }
    float dash = 1.0;
    if (style.w > 0.0) {
        dash = roadDashCover(uv.y + style.x, pixel.y, style.z, style.w);
    }
    return float2(more.y, along * across * dash);
}

// Whether a place of an arrow's box is paint: `along` from its tail to its
// tip and `across` to the right of its middle, in metres from the middle.
// A shaft 16 cm wide, a head at the tip for the way ahead, and a stub with
// a head of its own to each side the arrow turns to.
static bool roadArrowPaint(float along, float across, float2 size, uint ways) {
    float quarterLength = 0.25 * size.y;
    float quarterWidth = 0.25 * size.x;
    bool ahead = (ways & 1) != 0;
    // With no way ahead the shaft ends at the turn.
    if (abs(across) < 0.08 && (along < 0.08 || ahead)) { return true; }
    if (ahead) {
        float t = (along - quarterLength) / quarterLength;
        if (t >= 0.0 && t <= 1.0 && abs(across) <= 0.25 * (1.0 - t)) { return true; }
    }
    for (uint side = 0; side < 2; side++) {
        // Left is the second bit and right the third.
        if ((ways & (2u << side)) == 0) { continue; }
        float outward = across * (side == 1 ? 1.0 : -1.0);
        if (abs(along) < 0.08 && outward > 0.0 && outward < quarterWidth) { return true; }
        float t = (outward - quarterWidth) / quarterWidth;
        if (t >= 0.0 && t <= 1.0 && abs(along) <= 0.25 * (1.0 - t)) { return true; }
    }
    return false;
}

// The letters of the texts a road carries, five dots wide and seven tall,
// a row a number with its left dot the highest bit: B U S O N L Y.
constant uint kRoadLetterRows[49] = {
    30, 17, 17, 30, 17, 17, 30,
    17, 17, 17, 17, 17, 17, 14,
    15, 16, 16, 14, 1, 1, 30,
    14, 17, 17, 17, 17, 17, 14,
    17, 25, 25, 21, 19, 19, 17,
    16, 16, 16, 16, 16, 16, 31,
    17, 17, 10, 4, 4, 4, 4
};

// Whether a place of a text's box is paint. The text is BUS ONLY: two
// words one after the other along the road, the first met the first read,
// their letters standing with their tops ahead.
static bool roadTextPaint(float along, float across, float2 size) {
    bool second = along > 0.0;
    // A word takes 45 hundredths of the box's length, a tenth left between
    // the two.
    float up = (second ? along - 0.05 * size.y : along + 0.5 * size.y) / (0.45 * size.y);
    if (up < 0.0 || up >= 1.0) { return false; }
    uint letters = second ? 4 : 3;
    // A letter is five dots and a dot after it: the longer word fills the
    // width.
    float dotSize = size.x / 23.0;
    uint columns = letters * 6 - 1;
    float right = across + 0.5 * float(columns) * dotSize;
    if (right < 0.0) { return false; }
    uint column = uint(right / dotSize);
    if (column >= columns || column % 6 == 5) { return false; }
    uint letter = (second ? 3 : 0) + column / 6;
    uint row = 6 - min(uint(up * 7.0), 6u);
    return ((kRoadLetterRows[letter * 7 + row] >> (4 - column % 6)) & 1) != 0;
}

// A figure painted once: a stop line fills its rectangle, a crossing
// paints half of every step across it, and an arrow and a text are drawn
// dot by dot.
static float2 roadMarkCover(constant float4* roadPaint, uint first, float2 uv, float2 pixel) {
    float4 place = roadPaint[first];
    float4 size = roadPaint[first + 1];
    uint code = uint(size.w);
    uint kind = code & 15;
    float2 d = uv - place.xy;
    // Along the figure and across it: the turn is from v to the right.
    float along = d.y * place.w + d.x * place.z;
    float across = d.x * place.w - d.y * place.z;
    float alongPixel = abs(pixel.y * place.w) + abs(pixel.x * place.z);
    float acrossPixel = abs(pixel.x * place.w) + abs(pixel.y * place.z);
    float cover = roadSpanCover(along, alongPixel, -0.5 * size.y, 0.5 * size.y)
        * roadSpanCover(across, acrossPixel, -0.5 * size.x, 0.5 * size.x);
    if (cover <= 0.0) { return float2(0.0); }
    if (kind == kRoadMarkCrossing && size.z > 0.0) {
        cover *= roadDashCover(across + 0.5 * size.x, acrossPixel, 0.5 * size.z, size.z);
    } else if (kind == kRoadMarkArrow || kind == kRoadMarkText) {
        // A figure with no span to measure: four places of the pixel, the
        // share of them that are paint.
        uint detail = (code >> 4) & 255;
        float painted = 0.0;
        for (uint tap = 0; tap < 4; tap++) {
            float a = along + alongPixel * ((tap & 1) == 1 ? 0.25 : -0.25);
            float b = across + acrossPixel * ((tap & 2) == 2 ? 0.25 : -0.25);
            if (abs(a) > 0.5 * size.y || abs(b) > 0.5 * size.x) { continue; }
            if (kind == kRoadMarkArrow) {
                if (roadArrowPaint(a, b, size.xy, detail)) { painted += 0.25; }
            } else if (detail == 0 && roadTextPaint(a, b, size.xy)) {
                painted += 0.25;
            }
        }
        cover = painted;
    } else if (kind != kRoadMarkStopLine && kind != kRoadMarkCrossing) {
        return float2(0.0);
    }
    return float2(float(code >> 12), cover);
}

static inline float2 roadHatchPoint(constant float4* roadPaint, uint first, uint point) {
    float4 pair = roadPaint[first + 2 + point / 2];
    return (point & 1) == 1 ? pair.zw : pair.xy;
}

// Stripes inside a ring of the deck, whose points are v and then u.
static float2 roadHatchCover(constant float4* roadPaint, uint first, float2 uv, float2 pixel) {
    float4 stripes = roadPaint[first];
    float4 ring = roadPaint[first + 1];
    uint count = min(uint(ring.y), kRoadMostHatchPoints);
    if (count == 0) { return float2(0.0); }
    float2 at = float2(uv.y, uv.x);
    bool inside = false;
    float2 last = roadHatchPoint(roadPaint, first, count - 1);
    for (uint point = 0; point < count; point++) {
        float2 next = roadHatchPoint(roadPaint, first, point);
        if ((next.y > at.y) != (last.y > at.y)) {
            if (at.x < (last.x - next.x) * (at.y - next.y) / (last.y - next.y) + next.x) { inside = !inside; }
        }
        last = next;
    }
    if (!inside) { return float2(0.0); }
    float along = uv.y * stripes.z - uv.x * stripes.w;
    float alongPixel = abs(pixel.y * stripes.z) + abs(pixel.x * stripes.w);
    return float2(ring.x, roadDashCover(along, alongPixel, stripes.x, stripes.y));
}

// A surface is its material's colour, and a deck is painted over it: the
// lines, then the hatches, then the marks, each over what is under it. The
// colour takes the face's light and darkens where the shadow map says the
// sun is occluded, the fog over both.
fragment half4 roadTileFragmentShader(RoadTileVertexOut in [[stage_in]],
                                      constant float4* roadPaint [[buffer(2)]],
                                      constant RoadStyle& roadStyle [[buffer(3)]],
                                      constant Shadow& shadow [[buffer(4)]],
                                      constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                      depth2d_array<float> shadowMap [[texture(1)]]) {
    float2 pixel = fwidth(in.uv);
    float4 object = roadPaint[in.object * kRoadObjectRecords];
    float4 ranges = roadPaint[in.object * kRoadObjectRecords + 1];
    float4 more = roadPaint[in.object * kRoadObjectRecords + 2];
    float3 color = roadStyle.materials[min(uint(object.x), kRoadMaterialCount - 1)].rgb;
    if (object.y == kRoadKindDeck) {
        uint lineCount = min(uint(object.w), kRoadMostLines);
        for (uint line = 0; line < lineCount; line++) {
            float2 paint = roadLineCover(roadPaint, uint(ranges.x) + line * kRoadLineRecords, in.uv, pixel);
            color = mix(color, roadStyle.paints[min(uint(paint.x), kRoadPaintCount - 1)].rgb, paint.y);
        }
        uint hatchCount = min(uint(ranges.w), kRoadMostHatches);
        for (uint hatch = 0; hatch < hatchCount; hatch++) {
            float2 paint = roadHatchCover(roadPaint, uint(more.x) + hatch * kRoadHatchRecords, in.uv, pixel);
            color = mix(color, roadStyle.paints[min(uint(paint.x), kRoadPaintCount - 1)].rgb, paint.y);
        }
        uint markCount = min(uint(ranges.y), kRoadMostMarks);
        for (uint mark = 0; mark < markCount; mark++) {
            float2 paint = roadMarkCover(roadPaint, uint(ranges.z) + mark * kRoadMarkRecords, in.uv, pixel);
            color = mix(color, roadStyle.paints[min(uint(paint.x), kRoadPaintCount - 1)].rgb, paint.y);
        }
    }
    float3 normal = normalize(in.worldNormal);
    // 1 is fully lit.
    float shadowFactor = 1.0;
    if ((uint(object.z) & kRoadTakesShadows) != 0) {
        shadowFactor = sampleShadowFactor(shadow, shadowMap, in.worldPosition, normal);
    }
    color *= roadFaceLight(normal, shadow.lightDirection) * float3(shadowColorMultiplier(shadow, shadowFactor))
        * roadStyle.light.xyz;
    return half4(applyGroundFog(half3(color), in.worldPosition, groundFog), 1.0h);
}
