// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "../../Render/Shaders/Shared/RenderUniforms.h"
#include "../../Render/Shaders/Shared/GroundFog.h"
#include "TilePalette.h"

// Mirror of ExtrudedVertexIn (12 bytes on the CPU side): positions arrive
// as raw Int16 values in 14.2 fixed point, converted to float by the vertex
// fetch, and normals as char3Normalized, slightly short of unit length until
// the normalize below.
struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
    unsigned char styleIndex [[attribute(2)]];
    ushort buildingOrdinal [[attribute(3)]];
};

/// The ground relief (GroundReliefStore): the building rises by its lift,
/// one per building of the tile at vertex buffer 4, the terrain's metres
/// under its anchor (BuildingExtrusionRenderSubsystem), the metres less
/// the frame's datum, times the frame's strength and the world units a
/// metre spans over the tile, at vertex buffer 5 (BuildingLift), so it stands
/// level on the slope under it. The lifts are metres so a tile keeps them
/// across the zooms, whose world units differ, and across the frames,
/// whose datum moves with the camera and whose strength moves with the
/// zoom.
constant bool kExtrudedRelief [[function_constant(0)]];

// What a tile's lifts are drawn with this frame (BuildingExtrusionDrawer,
// mirrored by BuildingLiftUniform): the world units a metre spans over
// the tile, the datum in metres, the terrain under the point the camera
// looks at (GroundReliefCameraLift), and the frame's strength, as the
// ground's (GroundReliefUniform, GroundRelief.h).
struct BuildingLift {
    float unitsPerMetre;
    float datumMetres;
    float strength;
    float padding;
};

// The world z a building rises by: its lift's metres over the datum at
// the frame's strength.
static inline float buildingLiftZ(float lift, BuildingLift uniform) {
    return (lift - uniform.datumMetres) * uniform.strength * uniform.unitsPerMetre;
}

// The CPU quantizes positions to quarter tile units; see
// ExtrudedVertexIn.positionScale.
constant float kExtrudedPositionInverseScale = 0.25;

// color and the unit normal are unit-range, so they interpolate as half:
// fewer interpolant registers and double-rate ALU on A-series GPUs. World
// position stays float for the shadow projection.
struct VertexOut {
    float4 position [[position]];
    float3 worldPosition;
    half3 worldNormal;
    half4 color;
    // How far up its wall a point is, 0 at the ground and 1 at the wall's
    // top: a vertex on the ground says 0 and every other 1, and a wall is
    // one quad from the ground to its top. A part that starts above the
    // ground says 1 throughout.
    float rise;
    // The world z of the ground the building stands on, its lift: the
    // shade counts the height from it.
    float groundZ [[flat]];
};

// What the plain entry and the look's (tileExtrudedLookVertexShader) both
// make of a vertex. `groundZ` is the building's lift, 0 on the plane.
static inline VertexOut extrudedVertexOut(VertexIn vertexIn,
                                          constant Camera& camera,
                                          constant Style* styles,
                                          constant float4x4& modelMatrix,
                                          float groundZ,
                                          constant TilePaletteColor* palette) {
    float4x4 matrix = camera.matrix;

    float3 localPosition = vertexIn.position * kExtrudedPositionInverseScale;
    float4 worldPosition = modelMatrix * float4(localPosition, 1.0);
    worldPosition.z += groundZ;
    float4 clipPosition = matrix * worldPosition;
    float3x3 normalMatrix = float3x3(modelMatrix[0].xyz, modelMatrix[1].xyz, modelMatrix[2].xyz);
    float3 worldNormal = normalize(normalMatrix * vertexIn.normal);

    VertexOut out;
    out.position = clipPosition;
    out.color = tileStyleColor(styles, palette, vertexIn.styleIndex);
    out.worldPosition = worldPosition.xyz;
    out.worldNormal = half3(worldNormal);
    out.rise = vertexIn.position.z <= 0.0 ? 0.0 : 1.0;
    out.groundZ = groundZ;
    return out;
}

vertex VertexOut tileExtrudedVertexShader(VertexIn vertexIn [[stage_in]],
                                          constant Camera& camera [[buffer(1)]],
                                          constant Style* styles [[buffer(2)]],
                                          constant float4x4& modelMatrix [[buffer(3)]],
                                          constant float* buildingLifts [[buffer(4), function_constant(kExtrudedRelief)]],
                                          constant BuildingLift& lift [[buffer(5), function_constant(kExtrudedRelief)]],
                                          constant TilePaletteColor* palette [[buffer(kTilePaletteBufferIndex)]]) {
    float groundZ = 0.0;
    if (kExtrudedRelief) {
        groundZ = buildingLiftZ(buildingLifts[vertexIn.buildingOrdinal], lift);
    }
    return extrudedVertexOut(vertexIn, camera, styles, modelMatrix, groundZ, palette);
}


// Depth cues without an analytic lighting model (the shading contract stays
// "flat base color + shadow map"): two subtle tonal terms multiply the base
// color so that faces separate where flat shading would merge them.
// - Hemisphere term: roofs keep the base color, walls darken slightly, and
//   the sun-facing side of a wall is lighter than the far side, so the edge
//   between two differently oriented walls is always visible and a block
//   reads as a lit solid: even a wall square to the sun stays a step under
//   the roof, so the roof edge never dissolves into a lit facade, and one
//   turned away drops toward the self-shadow the shadow map gives it, so
//   roof, lit wall, side wall and shaded wall are four distinct tones.
// - Vertical gradient: walls darken toward the ground, faking the ambient
//   occlusion of street canyons and visually grounding the buildings
//   by the building's own height, so a short one is not darker as a whole.
// Both are tonal cues, not lighting: they never exceed 1 and compose with
// the shadow factor and the geometric self-shadow untouched.
constant half kWallShadeBase = 0.90h;
constant half kWallShadeSunSwing = 0.07h;

// Unit-range tonal math runs in half. The wall's shade toward the ground
// (`wallBaseShade`, RenderUniforms.h) takes the height in float.
// How far a face is turned toward the sun's side, -1 to 1, 0 for a roof.
static inline half extrudedSunSide(half3 worldNormal, half3 lightDirection) {
    half2 horizontalNormal = worldNormal.xy;
    half2 horizontalSun = lightDirection.xy;
    half normalLength = length(horizontalNormal);
    half sunLength = length(horizontalSun);
    // Degenerate cases (roof fragments, shadows disabled with the vertical
    // placeholder sun) fall back to the neutral wall tone.
    if (normalLength > 1.0e-3h && sunLength > 1.0e-3h) {
        return dot(horizontalNormal / normalLength, horizontalSun / sunLength);
    }
    return 0.0h;
}

static inline half extrudedDepthCueShade(half3 worldNormal,
                                         float heightMeters,
                                         float buildingMeters,
                                         half3 lightDirection) {
    half upness = saturate(worldNormal.z);
    half sunSide = extrudedSunSide(worldNormal, lightDirection);
    half wallShade = kWallShadeBase + kWallShadeSunSwing * sunSide;
    half orientationShade = mix(wallShade, 1.0h, upness);

    return orientationShade * half(wallBaseShade(float3(worldNormal), heightMeters, buildingMeters));
}

// No analytic lighting model: faces keep their flat base color and darken
// only where the shadow map says the static sun is occluded. Walls turned
// away from the sun are occluded by their own building in the map, so they
// come out shadowed exactly like cast shadows: one consistent system.
// Building geometry is always drawn opaque with a regular depth test and MSAA,
// directly into the world pass.
static inline half4 shadeExtrudedFragment(VertexOut in,
                                          constant Shadow& shadow,
                                          constant float& metersToWorldZ,
                                          depth2d_array<float> shadowMap) {
    half shadowFactor = half(sampleShadowFactor(shadow, shadowMap,
                                                in.worldPosition, float3(in.worldNormal)));

    // The meters conversion stays float: metersToWorldZ can be tiny and the
    // guard ratio overflows half, which the saturating ramp then absorbs.
    float heightMeters = (in.worldPosition.z - in.groundZ) / max(metersToWorldZ, 1e-20);
    // The height of the wall's top: the point's own height over its share of the wall.
    float buildingMeters = min(max(heightMeters, 0.0) / max(in.rise, 1.0e-4), 1.0e4);
    half depthCueShade = extrudedDepthCueShade(in.worldNormal,
                                               min(heightMeters, 1.0e4),
                                               buildingMeters,
                                               half3(shadow.lightDirection));
    // The cues fade out with the shadow factor: a self-shadowed or cast-shadowed
    // face keeps the pure shadow color instead of stacking darkening on
    // darkening (dark x dark reads unnatural). With shadows disabled the
    // factor is 1 and the cues apply fully. The factor is applied through
    // the tinted multiplier, so shadowed faces take on the sky cast the
    // ground under them takes on: one shadow color across the scene.
    half appliedCue = mix(1.0h, depthCueShade, shadowFactor);
    return half4(in.color.rgb * appliedCue * shadowColorMultiplier(shadow, shadowFactor), 1.0h);
}

fragment half4 tileExtrudedFragmentShader(VertexOut in [[stage_in]],
                                          constant Shadow& shadow [[buffer(5)]],
                                          constant float& metersToWorldZ [[buffer(6)]],
                                          constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                          depth2d_array<float> shadowMap [[texture(0)]]) {
    half4 color = shadeExtrudedFragment(in, shadow, metersToWorldZ, shadowMap);
    color.rgb = applyGroundFog(color.rgb, in.worldPosition, groundFog);
    return color;
}

// The buildings with a look of their own, drawn in place of the plain
// entries by a frame that asks for one (BuildingLook.swift): the colours by
// the height of the roof (ExtrusionSettings.buildingHeightColors) and the
// city's daylight (CityLightingSettings), which is a tone a building,
// lighter roofs and walls tinted by their side. A frame with neither draws
// the plain entries, which know nothing of what follows. A port of the
// core's tile-extruded-look.wgsl.

constant uint kHeightColorCount = 256;

// Mirror of BuildingLookUniform (fragment buffer 7). The strengths are the
// building variation, the roof light and the wall tint at the camera's
// zoom, all zero on the relief.
struct BuildingLook {
    float4 strengths;
    float4 variationTint;
    float4 wallTintAxis;
};

// Mirror of BuildingLookDrawUniform (fragment buffer 6): the plain entry's
// metres, and the places in the height colours a metre of the building's
// finished height spans, zero without them.
struct BuildingLookDraw {
    float metersToWorldZ;
    float heightColorScale;
};

struct LookVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    half3 worldNormal;
    half4 color;
    float rise;
    float groundZ [[flat]];
    // The building's tone, 1 to 8, or 0 for the style's own colour
    // (TilePolygonStyle.buildingToneShift).
    uint tone [[flat]];
};

vertex LookVertexOut tileExtrudedLookVertexShader(VertexIn vertexIn [[stage_in]],
                                                  constant Camera& camera [[buffer(1)]],
                                                  constant Style* styles [[buffer(2)]],
                                                  constant float4x4& modelMatrix [[buffer(3)]],
                                                  constant float* buildingLifts [[buffer(4), function_constant(kExtrudedRelief)]],
                                                  constant BuildingLift& lift [[buffer(5), function_constant(kExtrudedRelief)]],
                                                  constant TilePaletteColor* palette [[buffer(kTilePaletteBufferIndex)]]) {
    float groundZ = 0.0;
    if (kExtrudedRelief) {
        groundZ = buildingLiftZ(buildingLifts[vertexIn.buildingOrdinal], lift);
    }
    VertexOut plain = extrudedVertexOut(vertexIn, camera, styles, modelMatrix, groundZ, palette);
    LookVertexOut out;
    out.position = plain.position;
    out.worldPosition = plain.worldPosition;
    out.worldNormal = plain.worldNormal;
    out.color = plain.color;
    out.rise = plain.rise;
    out.groundZ = plain.groundZ;
    out.tone = (styles[vertexIn.styleIndex].flags >> 8) & 255u;
    return out;
}

// The style's fill with the colour of the building's height mixed in: the
// height of the wall's top for the whole wall. The colours are a ramp from
// the ground to the highest stop, each a colour and its share in the alpha.
static inline float3 buildingHeightFill(float3 base, float buildingMeters, float scale,
                                        constant float4* heightColors) {
    if (scale <= 0.0) {
        return base;
    }
    uint last = kHeightColorCount - 1u;
    float index = min(buildingMeters * scale, float(last));
    uint lo = uint(index);
    float4 tint = mix(heightColors[lo], heightColors[min(lo + 1u, last)], fract(index));
    return mix(base, tint.rgb, tint.a);
}

fragment half4 tileExtrudedLookFragmentShader(LookVertexOut in [[stage_in]],
                                              constant Shadow& shadow [[buffer(5)]],
                                              constant BuildingLookDraw& draw [[buffer(6)]],
                                              constant BuildingLook& look [[buffer(7)]],
                                              constant float4* heightColors [[buffer(8)]],
                                              constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                              depth2d_array<float> shadowMap [[texture(0)]]) {
    float3 normal = float3(in.worldNormal);
    float shadowFactor = sampleShadowFactor(shadow, shadowMap, in.worldPosition, normal);
    float heightMeters = (in.worldPosition.z - in.groundZ) / max(draw.metersToWorldZ, 1e-20);
    float buildingMeters = min(max(heightMeters, 0.0) / max(in.rise, 1.0e-4), 1.0e4);
    half3 lightDirection = half3(shadow.lightDirection);
    float3 strengths = look.strengths.xyz;

    float3 fill = buildingHeightFill(float3(in.color.rgb), buildingMeters, draw.heightColorScale, heightColors);
    if (in.tone != 0u) {
        // The eight tones from the darkest to the lightest, -1 to 1.
        float variation = (float(in.tone) - 4.5) / 3.5;
        fill *= float3(1.0) + look.variationTint.rgb * (variation * strengths.x);
    }

    // The plain depth cue with the roof lifted and the wall tinted by its
    // side. The cues fade out with the shadow, as the plain ones do.
    float upness = saturate(normal.z);
    float sunSide = float(extrudedSunSide(in.worldNormal, lightDirection));
    float cue = float(extrudedDepthCueShade(in.worldNormal, min(heightMeters, 1.0e4), buildingMeters, lightDirection));
    float roof = upness * upness * strengths.y * wallBaseShade(normal, min(heightMeters, 1.0e4), buildingMeters);
    float3 tint = float3(1.0) + look.wallTintAxis.rgb * (strengths.z * sunSide * (1.0 - upness));
    float3 appliedCue = mix(float3(1.0), tint * (cue + roof), shadowFactor);
    half3 color = half3(fill * appliedCue) * shadowColorMultiplier(shadow, half(shadowFactor));
    return half4(applyGroundFog(color, in.worldPosition, groundFog), 1.0h);
}

// Depth-only path of the shadow map pass: one window, so one draw per
// geometry into a plain 2D depth attachment (no instancing, no array slice
// routing).
struct ExtrudedShadowVertexOut {
    float4 position [[position]];
};

vertex ExtrudedShadowVertexOut tileExtrudedShadowVertexShader(VertexIn vertexIn [[stage_in]],
                                                              constant ShadowCasterMatrices& casters [[buffer(1)]],
                                                              constant float4x4& modelMatrix [[buffer(3)]],
                                                              constant float* buildingLifts [[buffer(4), function_constant(kExtrudedRelief)]],
                                                              constant BuildingLift& lift [[buffer(5), function_constant(kExtrudedRelief)]]) {
    float3 localPosition = vertexIn.position * kExtrudedPositionInverseScale;
    float4 worldPosition = modelMatrix * float4(localPosition, 1.0);
    if (kExtrudedRelief) {
        worldPosition.z += buildingLiftZ(buildingLifts[vertexIn.buildingOrdinal], lift);
    }
    ExtrudedShadowVertexOut out;
    out.position = casters.lightProjectionView * worldPosition;
    return out;
}
