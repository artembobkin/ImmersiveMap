// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#include <metal_stdlib>
using namespace metal;
#include "TileShading.h"
#include "../Relief/Shaders/GroundRelief.h"
#include "../../Render/Shaders/Shared/GroundFog.h"

// Ground shadow source. The flat world pass reads the per-pixel ground
// shadow mask (GroundShadowMask.metal), evaluated once per frame for the
// plane every blended ground layer lies on; the globe atlas bake, which never
// has shadows, keeps the direct cascade sampling path and binds a disabled
// uniform. A function constant so each pipeline only declares the texture it
// reads (the other argument is compiled out and needs no binding).
constant bool kGroundShadowMaskEnabled [[function_constant(0)]];

/// True when the pass carries the analytic line fields (the ribbons class,
/// the road buckets and the bridge overlay); the fills classes drop them,
/// exactly like the sphere's variants: no export, no interpolation, and a
/// fragment that is the colour as is.
constant bool kTileLineFields [[function_constant(1)]];
/// The fills classes carry the resolved colour; the lines classes carry the
/// flat style index and the fragment resolves the style itself
/// (tileLineFragmentColor), cutting a line vertex's interpolants to a third.
constant bool kTileFillFields = !kTileLineFields;
/// The rank depth rides in the vertex z as a scale of the projection's z
/// (out.position.z *= layerDepthScale / kFlatRealDepthScale): the depth
/// stays the ground plane's, perspective-correct under any blow-up of a
/// tile, the hardware clips at the real near plane, and a layer's rank is
/// a per-pixel scale, the same for every layer at a pixel, so the ranks
/// order the layers at every distance (FlatGroundStreetTiltOffscreenRenderTests).
/// The road ribbons: the road buckets of a tile whose ribbons are deferred
/// (the centreline and a direction, extruded right here). The vertex stage
/// puts the rim exactly on the style's edge, so the geometry is the road
/// and the fragment stage computes no coverage: the edge is hard. The
/// style's colour, with its fades folded into the alpha, rides from the
/// vertex stage, and the depth is the road's rank in its band
/// (RoadRankDepth), which is what orders the roads, not the order they are
/// drawn in. A lines class like every ribbon (kTileLineFields is set too).
constant bool kTileRoadRibbons [[function_constant(4)]];
/// The road ribbons that are not opaque this frame: a translucent colour, a
/// fade under way, a dash pattern. Blended, with the gaps of a dashed style
/// discarded. Without it a road ribbon is opaque: no blending, no discard,
/// so the GPU resolves which road owns a pixel before it shades one.
constant bool kTileRoadBlended [[function_constant(5)]];
/// The roads of a frame that draws road tiles (RoadTile.metal): a road is
/// not drawn inside the cells the draw names (LineDashUniform.hiddenRoadCells),
/// where a road tile draws every road as a mesh. A variant of its own, so
/// the roads of every other tile keep their early depth.
constant bool kTileRoadsHidden [[function_constant(7)]];
/// The roads that read their place in the tile, and the draw's uniform.
constant bool kTileRoadTilePosition = kTileRoadBlended || kTileRoadsHidden;
/// What each variant carries to its fragment stage: the resolved colour
/// (the fills and the roads), the fields of the analytic coverage (every
/// ribbon but a road), and the style index with the arc length (every
/// ribbon that may cut a dash pattern).
constant bool kTileColorField = kTileFillFields || kTileRoadRibbons;
constant bool kTileCoverageFields = kTileLineFields && !kTileRoadRibbons;
constant bool kTileStyleIndexField = kTileLineFields && (!kTileRoadRibbons || kTileRoadBlended);
constant bool kSamplesShadowCascades = !kGroundShadowMaskEnabled;
/// The flattened ground raised by a heightmap (GroundReliefStore): the
/// opaque fills of a flattened tile whose terrain is in. The vertex rises
/// by the terrain's height under it, read from the relief texture.
constant bool kTileGroundRelief [[function_constant(6)]];
/// A blended road on the plane carries the plane's depth as a function of
/// the pixel (tileRoadPlaneDepth). On the relief the ground is no plane.
constant bool kTileRoadPlaneDepth = kTileRoadBlended && !kTileGroundRelief;
/// The fills on the relief shade their slopes (groundReliefHillshade): the
/// fragment stage reads the terrain at the point's place in the terrain
/// texture, which the vertex stage passes on.
constant bool kTileGroundReliefShade = kTileGroundRelief && kTileFillFields;

// The terrain's sample and the uniform it reads: GroundRelief.h, shared
// with the raster ground.

// Mask pixels per drawable pixel; mirrors
// GroundShadowMaskPipeline.resolutionScale. The mask is sampled bilinearly
// at the pixel's position scaled by this, so a half-size mask upsamples
// smoothly instead of blocking.
constant float kGroundShadowMaskScale = 0.4;

// color and the fade mask are unit-range, so they interpolate as half: fewer
// interpolant registers and double-rate ALU on A-series GPUs (the same split
// the starfield shader uses). Positions stay float.
// The line distances stay float: the antialiasing band can be a small
// fraction of the normalized field on wide lines, below half's precision
// near 1.0, and the arc parameter spans thousands of tile units.
// The flat rank-depth step, one value with the sphere's
// (kTileSphereLayerDepthStep; mirrored by GlobeSurfaceDepthRank and pinned
// by TileClipDistanceContractTests).
constant float kFlatTileLayerDepthStep = 3.2e-6;
// The place of a draw in the rank-depth band (FlatMapSurfaceDrawer, buffer
// 7): the group's offset, and the step from one style rank to the next,
// kFlatTileLayerDepthStep for the layered ground and 0 for a flattened
// ground, whose fills overlap nowhere and all take the band's first step.
struct FlatDepthBand {
    float offset;
    float rankStep;
};
// The camera's near plane in view units (RenderCamera.nearPlane, pinned
// by TileClipDistanceContractTests). The surface writes its depth as the
// rank band, not the projection's z, which leaves Metal's z clip with
// nothing to cut at the near plane: a triangle running behind the eye is
// then cut at the eye's own plane (w = 0) and its cut vertex projects to
// infinity, which the rasterizer resolves differently from frame to
// frame, blocks of the near ground dropping out at a street tilt on the
// deepest zoom.
constant float kFlatCameraNearPlane = 0.01;
// The scale the camera's projection applies to the z of everything real
// (RenderCamera.realDepthScale, pinned by TileClipDistanceContractTests):
// the ground divides it out and applies its own layer's scale, 1 minus
// the layer's rank depth, so a wall is nearer than every ground layer by
// at least one step at every pixel, and the ground never covers its base.
constant float kFlatRealDepthScale = 1.0 - 1536.0 * kFlatTileLayerDepthStep;
// The ground relief's depth (kTileGroundRelief): a hill has to hide the
// buildings and the models behind it, so a flattened tile raised by its
// terrain keeps the real geometry's depth scale, which the camera applied
// (kFlatRealDepthScale is not divided out), and its band shrinks to a
// quarter and sits two steps behind the real geometry: the ground loses
// to a wall's base at its own depth as before, the roads and the lines
// over it keep their order among themselves, and anything real nearer
// than a road by more than the shrunken band hides it. The drawer adds a
// slope-scaled depth bias to the roads and the lines over such a ground,
// which is what keeps them over it where their triangles sample the
// terrain apart from the ground's (FlatMapSurfaceDrawer).
constant float kReliefBandScale = 0.25;
constant float kReliefGroundBehind = 2.0 * kFlatTileLayerDepthStep;
// The farthest a deferred ribbon's vertex moves, in tile units: a quarter
// of the tile, past which a width on screen is a camera at the vertex's
// own depth and the triangle only needs to stay finite.
constant float kTileDeferredRibbonMaximumUnits = 1024.0;
// The narrowest a road ribbon is extruded, in pixels from the centreline:
// half a pixel a side, so a road far down a tilted view is still a pixel
// wide for the rasterizer to hit in every row, instead of a sliver it hits
// and misses.
constant float kTileRoadMinimumHalfWidthPx = 0.5;
// The style ranks of one road band (RoadRankDepth.ranksPerBand, pinned by
// RoadRankDepthContractTests): a style past the last rank shares it.
constant float kTileRoadBandRanks = 12.0;
// The side of a tile's square in its own units (TileCoordinateSpace).
constant float kTileExtent = 4096.0;
// How far past its tile's square a blended road is still drawn
// (tileRoadFragmentColor), in tile units and in pixels, added: enough that
// no pixel on the seam of two tiles is left to neither, each finding the
// seam through its own matrix a thousandth of a unit apart, and little
// enough that a pixel's centre seldom falls where both draw.
constant float kTileRoadSeamOverlapUnits = 1.0 / 256.0;
constant float kTileRoadSeamOverlapPx = 1.0 / 1024.0;

// lineStyle packs the per-style constants (edge threshold, width points,
// dash points, gap points); constant per primitive, so half is exact enough.
struct VertexOut {
    float4 position [[position]];
    // No slot clip: a source draws at full extent, in every slot it stands
    // in at once, and the tile-priority stencil keeps it to the ground
    // the planner gave it (TileSourceStencilPriority), on the plane as on
    // the sphere.
    float3 worldPos;
    half4 color [[function_constant(kTileColorField)]];
    // Lines classes: the style index rides flat and the fragment resolves
    // colour, fade and line style itself; only the two genuinely
    // per-vertex line fields interpolate (the longitudinal parameter raw,
    // its decode scale being a style constant). A road ribbon carries the
    // index and the parameter only where it may cut a dash pattern.
    uint styleIndex [[flat, function_constant(kTileStyleIndexField)]];
    float lineDistance [[function_constant(kTileCoverageFields)]];
    float lineParameterRaw [[function_constant(kTileStyleIndexField)]];
    // A deferred ribbon's visible half-width in pixels, resolved here from
    // the style and the vertex's own scale on screen (the rim is extruded
    // one feather past it); zero for a pre-extruded ribbon.
    float deferredEdgePx [[flat, function_constant(kTileCoverageFields)]];
    // The ground direction a deferred ribbon's width is laid in: the
    // extrusion direction, interpolated, so across a fan it sweeps with the
    // rim and across a segment it keeps its axis (the sign flips through
    // the centreline, and only the axis is read). Zero where nothing is
    // deferred.
    float2 widthAxis [[function_constant(kTileCoverageFields)]];
    // The point's place in the terrain texture, for the slopes' shading.
    float2 reliefUV [[function_constant(kTileGroundReliefShade)]];
    // The point's place in its tile, in tile units: a blended road is cut
    // at its tile's square by it (tileRoadFragmentColor).
    float2 tilePosition [[function_constant(kTileRoadTilePosition)]];
    // The depth of a blended road on the plane, as a function of the pixel
    // (tileRoadPlaneDepth): the same for every vertex of its rank.
    float3 planeDepth [[flat, function_constant(kTileRoadPlaneDepth)]];
    // No near cut: the depth is the projection's, so the hardware clips
    // at the near plane. The one distance cuts a road ribbon invisible
    // this frame whole.
    float clipDistance [[clip_distance]] [1];
};

// The fragment stage's view of VertexOut: the same interpolants matched by
// name.
struct FragmentIn {
    float4 position [[position]];
    float3 worldPos;
    half4 color [[function_constant(kTileColorField)]];
    uint styleIndex [[flat, function_constant(kTileStyleIndexField)]];
    float lineDistance [[function_constant(kTileCoverageFields)]];
    float lineParameterRaw [[function_constant(kTileStyleIndexField)]];
    float deferredEdgePx [[flat, function_constant(kTileCoverageFields)]];
    float2 widthAxis [[function_constant(kTileCoverageFields)]];
    float2 reliefUV [[function_constant(kTileGroundReliefShade)]];
    float2 tilePosition [[function_constant(kTileRoadTilePosition)]];
    float3 planeDepth [[flat, function_constant(kTileRoadPlaneDepth)]];
};

// The depth of the ground's plane at a pixel, scaled by a layer's rank: the
// three numbers `depth = dot(planeDepth, float3(ndc, 1.0))` reads it by.
//
// The depth of a plane is linear across the screen, so it can be told from
// the pixel alone. A blended road writes this in place of the depth its
// triangle interpolates (tileRoadBlendedFragmentShader): two triangles of
// one rank over one pixel then carry the same depth to the last bit,
// whatever tile and whatever road each belongs to, and the test that fails
// an equal depth lets one of them through. The interpolated depths of two
// such triangles differ by a rounding, now one way and now the other.
//
// The plane's points map to the clip space by the camera's columns of the
// two ground axes and of the origin: `(x, y, w) = A * (X, Y, 1)` and
// `z = dot(zRow, (X, Y, 1))`, so
// `z / w = dot(transpose(inverse(A)) * zRow, (x / w, y / w, 1))`.
static inline float3 tileRoadPlaneDepth(float4x4 cameraMatrix, float planeZ, float depthScale) {
    float4 c0 = cameraMatrix[0];
    float4 c1 = cameraMatrix[1];
    float4 c3 = cameraMatrix[3] + cameraMatrix[2] * planeZ;
    float3 a0 = float3(c0.x, c0.y, c0.w);
    float3 a1 = float3(c1.x, c1.y, c1.w);
    float3 a2 = float3(c3.x, c3.y, c3.w);
    float3 zRow = float3(c0.z, c1.z, c3.z);
    float3 b0 = cross(a1, a2);
    float3 b1 = cross(a2, a0);
    float3 b2 = cross(a0, a1);
    float determinant = dot(a0, b0);
    return (b0 * zRow.x + b1 * zRow.y + b2 * zRow.z) * (depthScale / determinant);
}

vertex VertexOut tileVertexShader(VertexIn vertexIn [[stage_in]],
                                  constant Camera& camera [[buffer(1)]],
                                  constant Style* styles [[buffer(2)]],
                                  constant float4x4& modelMatrix [[buffer(3)]],
                                  constant float2* styleZoomFades [[buffer(4)]],
                                  constant LineStyle* lineStyles [[buffer(5)]],
                                  constant FlatDepthBand& depthBand [[buffer(7)]],
                                  constant TilePaletteColor* palette [[buffer(kTilePaletteBufferIndex)]],
                                  constant OverviewFadeUniform& overviewFade [[buffer(8)]],
                                  constant GroundReliefUniform& relief [[buffer(9), function_constant(kTileGroundRelief)]],
                                  texture2d<float> reliefHeights [[texture(0), function_constant(kTileGroundRelief)]]) {
    float2 localPosition = float2(vertexIn.position.xy);
    float deferredEdgePx = 0.0;
    float2 widthAxis = float2(0.0);
    if (kTileLineFields) {
        // A deferred ribbon: the vertex is a point of the centreline and
        // carries the direction to extrude along. The style's width is
        // resolved in pixels right here, from how many pixels one tile
        // unit spans at this vertex (the clip-space span of the direction,
        // divided out by the perspective), and the vertex moves out by
        // that plus the feather, in tile units. So the ribbon is as wide
        // on screen as the style says at every distance, a stroke's floor
        // holds in pixels to the horizon, and no ribbon is ever a sliver
        // thinner than a pixel for the rasterizer to hit and miss.
        float2 normal = vertexIn.normal;
        if (dot(normal, normal) > 0.25) {
            normal = normalize(normal);
            widthAxis = normal;
            LineStyle lineStyle = lineStyles[vertexIn.styleIndex];
            float4 clipCentre = camera.matrix * (modelMatrix * float4(localPosition, 0.0, 1.0));
            float4 clipAlong = camera.matrix * (modelMatrix * float4(normal, 0.0, 0.0));
            // Behind the near plane the span is meaningless: the depths are
            // floored so the width stays finite there. The vertex is cut,
            // but it still shapes its triangles (see the ground width
            // below), so only the feather may come from the span.
            float w0 = max(clipCentre.w, kFlatCameraNearPlane);
            float w1 = max(clipCentre.w + clipAlong.w, kFlatCameraNearPlane);
            float2 screenSpan = ((clipCentre.xy + clipAlong.xy) / w1 - clipCentre.xy / w0)
                * overviewFade.viewportSizePx * 0.5;
            float pixelsPerUnit = max(length(screenSpan), 1e-4);
            deferredEdgePx = tileLineEdgePixels(lineStyle, pixelsPerUnit,
                                                overviewFade.pixelsPerPoint, overviewFade.cameraZoom);
            // The pixels a unit spans at this depth whatever the direction:
            // the across-the-view scale at the screen centre, brought to
            // this depth. The span of the direction is nothing for a vertex
            // behind the near plane, whose screen point is nowhere, and a
            // floor or a feather stated in pixels over it would push the
            // rim a quarter tile out (kTileDeferredRibbonMaximumUnits),
            // which distorts the visible part of every triangle the vertex
            // shapes. The width itself keeps the span: a width in pixels
            // over it cancels back to units, and a point width never
            // reads it.
            float isotropicPixelsPerUnit = pixelsPerUnit;
            if (overviewFade.pointWidthReferenceDepth > 0.0
                && overviewFade.pointWidthCentrePixelsPerWorldUnit > 0.0) {
                isotropicPixelsPerUnit = max(overviewFade.pointWidthCentrePixelsPerWorldUnit
                                                 * overviewFade.pointWidthReferenceDepth / w0
                                                 * max(length(modelMatrix[0].xyz), 1e-9),
                                             1e-4);
            }
            float units;
            if (lineStyle.widthPoints > 0.0
                && overviewFade.pointWidthReferenceDepth > 0.0
                && overviewFade.pointWidthCentrePixelsPerWorldUnit > 0.0) {
                // A point-locked width lies on the ground
                // (tilePointWidthPerspectiveScale): one ground half-width
                // per style, the same at every vertex of every ribbon of
                // it, so the rim is stated as that width directly, the
                // pixels at the centre of the screen over the pixels a
                // world unit spans there, in tile units through the
                // model's scale. The fragment stage scales the flat
                // unscaled width by its own depth and direction, so the
                // edge is exact per pixel whatever depth range the
                // triangle spans. Resolving the rim through the screen
                // span gives the same number for a vertex in front of the
                // camera and a meaningless one for a vertex behind the
                // near plane, whose screen point is nowhere. That vertex
                // is cut, but it still shapes its triangles: a ribbon
                // extruded wider at one row than at the other is a
                // trapezoid, and the distance field a trapezoid cut into
                // two triangles interpolates bends at the diagonal, so the
                // visible part of every segment that began behind the
                // camera drew veering off its centreline, by more the
                // closer it came, the whole road swinging with the
                // camera's bearing (a straight bridge kinked at the tile
                // seam under a street tilt).
                float unitsPerWorld = 1.0 / max(length(modelMatrix[0].xyz), 1e-9);
                units = deferredEdgePx / overviewFade.pointWidthCentrePixelsPerWorldUnit * unitsPerWorld;
            } else {
                // A width on screen: the rim moves by the width at this
                // vertex's own scale.
                float rimEdgePx = deferredEdgePx;
                if (lineStyle.widthPoints > 0.0) {
                    rimEdgePx *= tilePointWidthPerspectiveScale(overviewFade, w0, normal, clipCentre.xy / w0);
                }
                units = rimEdgePx / pixelsPerUnit;
            }
            if (kTileRoadRibbons) {
                // A road: the rim is the style's edge itself, no feather,
                // and never under half a pixel from the centreline.
                units = max(units, kTileRoadMinimumHalfWidthPx / isotropicPixelsPerUnit);
            } else {
                // The feather at this vertex's scale on screen. Behind the
                // near plane the floored span is far too many pixels a unit
                // and the feather vanishes, which the cut vertex never
                // shows.
                units += kTileDeferredRibbonFeatherPx / isotropicPixelsPerUnit;
            }
            units = min(units, kTileDeferredRibbonMaximumUnits);
            localPosition += normal * units;
        }
    }
    float4 worldPosition = modelMatrix * float4(localPosition, 0.0, 1.0);
    if (kTileGroundRelief) {
        worldPosition.z += groundReliefLift(localPosition, reliefHeights, relief);
    }

    VertexOut out;
    out.position = camera.matrix * worldPosition;
    // The flat surface lies on one plane, so its depth is the projection's
    // z of that plane, scaled by the layer's rank: a scale of 1 minus a
    // place in the rank band, at most 1220 steps, under the real
    // geometry's kFlatRealDepthScale, which the projection already
    // applied and the ground divides out. At a pixel every layer shares
    // the plane's z, so the scales alone order the layers, and the opaque
    // fill layers can draw under a depth write (a pixel is shaded once by
    // its topmost opaque layer) while every real fragment stays nearer.
    // The per-draw offset places the group: ground fills at 0, ground
    // ribbons one class band nearer, the road buckets and the bridge
    // overlay nearer still (GlobeSurfaceDepthRank mirrors the constants).
    // A road's offset is its band (RoadRankDepth), and its style ranks
    // stay inside the band.
    // The rank step is the draw's: a flattened ground's fills
    // (GroundFlattening) overlap nowhere and all take one depth, the
    // band's first step.
    float styleRank = float(vertexIn.styleIndex);
    if (kTileRoadRibbons) {
        styleRank = min(styleRank, kTileRoadBandRanks - 1.0);
    }
    float layerDepthScale = 1.0 - depthBand.offset
        - styleRank * depthBand.rankStep - kFlatTileLayerDepthStep;
    if (kTileGroundRelief) {
        out.position.z *= 1.0 + kReliefGroundBehind - (1.0 - layerDepthScale) * kReliefBandScale;
    } else {
        out.position.z *= layerDepthScale / kFlatRealDepthScale;
    }
    out.worldPos = worldPosition.xyz;
    if (kTileGroundReliefShade) {
        out.reliefUV = groundReliefShadingUV(localPosition, relief);
    }
    if (kTileRoadTilePosition) {
        out.tilePosition = localPosition;
    }
    if (kTileRoadPlaneDepth) {
        out.planeDepth = tileRoadPlaneDepth(camera.matrix, worldPosition.z, layerDepthScale / kFlatRealDepthScale);
    }
    // Nothing cut: the hardware clips at the near plane.
    out.clipDistance[0] = 1.0;
    if (kTileStyleIndexField) {
        out.styleIndex = uint(vertexIn.styleIndex);
        out.lineParameterRaw = float(vertexIn.lineParameter);
    }
    if (kTileCoverageFields) {
        out.lineDistance = float(vertexIn.lineDistance) / 127.0;
        out.deferredEdgePx = deferredEdgePx;
        out.widthAxis = widthAxis;
    }
    if (kTileRoadRibbons) {
        // The road's colour is final here: the palette's for the frame,
        // with the zoom fade and the width ramp's alpha, all functions of
        // the style and the frame only.
        out.color = tileStyleColor(styles, palette, vertexIn.styleIndex);
        out.color.a *= tileStyleFade(styleZoomFades[vertexIn.styleIndex], overviewFade);
        out.color.a *= half(tilePointWidthRampAlpha(lineStyles[vertexIn.styleIndex], overviewFade.cameraZoom));
        // A road that is invisible this frame is cut whole, so it writes no
        // rank over the roads under it.
        if (out.color.a <= 0.0h) {
            out.clipDistance[0] = -1.0;
        }
    }
    if (kTileFillFields) {
        TileVertexStyle style = tileVertexStyle(vertexIn, styles, palette, styleZoomFades, lineStyles);
        out.color = style.color;
        // The zoom fade folds into the alpha here: a function of the style
        // and the frame only, so the fills fragment neither interpolates
        // the mask nor walks the fade bands.
        out.color.a *= tileStyleFade(style.zoomFade, overviewFade);
    }
    return out;
}

/// The point-locked width of a deferred ribbon at this pixel's depth (the
/// vertex stage moved the rim by the same rule). `position.w` is one over
/// the view depth.
static inline float tileFragmentDeferredEdgePx(FragmentIn in,
                                               constant LineStyle* lineStyles,
                                               constant OverviewFadeUniform& overviewFade) {
    float deferredEdgePx = in.deferredEdgePx;
    if (deferredEdgePx > 0.0 && lineStyles[in.styleIndex].widthPoints > 0.0) {
        // The pixel's place on screen in NDC, y up.
        float2 ndc = in.position.xy / max(overviewFade.viewportSizePx, float2(1.0)) * float2(2.0, -2.0)
            + float2(-1.0, 1.0);
        deferredEdgePx *= tilePointWidthPerspectiveScale(overviewFade,
                                                         1.0 / max(in.position.w, 1e-6),
                                                         in.widthAxis,
                                                         ndc);
    }
    return deferredEdgePx;
}

/// How much of the sun reaches the ground at a fragment, and how much of the
/// light the ground shade leaves there (1 without it): the flat world pass
/// reads both in the per-pixel mask, the atlas bake samples the cascades.
static inline float2 tileGroundShadowFactor(FragmentIn in,
                                            constant Shadow& shadow,
                                            depth2d_array<float> shadowMap,
                                            texture2d<half> groundShadowMask) {
    if (kGroundShadowMaskEnabled) {
        // One bilinear tap of the mask instead of a cascade lookup in every
        // ground layer. The strength guard mirrors sampleShadowFactor's, so a
        // frame without the mask pass (shadows off, no casters) never samples
        // the 1x1 fallback.
        constexpr sampler maskSampler(coord::pixel, filter::linear, address::clamp_to_edge);
        return shadow.strength > 0.0
            ? float2(groundShadowMask.sample(maskSampler, in.position.xy * kGroundShadowMaskScale).rg)
            : float2(1.0);
    }
    // Zero normal: the ground always faces the sun and keeps its tight
    // contact (no normal-offset shift).
    return float2(sampleShadowFactor(shadow, shadowMap, in.worldPos, float3(0.0)), 1.0);
}

// Nothing here discards: a retained substitute is kept out of covered
// slots by the tile-priority stencil test (early, before shading), so the
// GPU can resolve visibility before the fragment runs. The body is shared
// by the two entries below: the plain one returns the colour and leaves
// the depth to the rasterizer, the exact one writes the rank depth too.
static inline half4 tileFragmentColor(FragmentIn in,
                                      constant OverviewFadeUniform& overviewFade,
                                      constant Shadow& shadow,
                                      constant LineDashUniform& lineDash,
                                      constant Style* styles,
                                      constant TilePaletteColor* palette,
                                      constant float2* styleZoomFades,
                                      constant LineStyle* lineStyles,
                                      depth2d_array<float> shadowMap,
                                      texture2d<half> groundShadowMask,
                                      constant GroundReliefUniform& relief,
                                      texture2d<float> reliefHeights,
                                      texture2d<float> reliefOcclusion) {
    float2 shadowFactor = tileGroundShadowFactor(in, shadow, shadowMap, groundShadowMask);
    // The fills classes carry no line fields: their coverage is identically
    // 1 and the colour (fade already folded in the vertex stage) is final.
    // The lines classes resolve colour, fade and coverage from the flat
    // style index right here.
    half4 color;
    if (kTileLineFields) {
        float deferredEdgePx = tileFragmentDeferredEdgePx(in, lineStyles, overviewFade);
        color = tileLineFragmentColor(in.styleIndex, in.lineDistance, in.lineParameterRaw,
                                      styles, palette, styleZoomFades, lineStyles,
                                      overviewFade, lineDash, deferredEdgePx);
    } else {
        color = in.color;
    }
    if (kTileGroundReliefShade) {
        color.rgb = groundReliefHillshade(color.rgb, in.reliefUV, in.worldPos, reliefHeights, relief);
        color.rgb = groundReliefOcclude(color.rgb, in.reliefUV, reliefOcclusion, relief);
    }
    color.rgb *= shadowColorMultiplier(shadow, half(shadowFactor.x)) * half(shadowFactor.y);
    return color;
}

fragment half4 tileFragmentShader(FragmentIn in [[stage_in]],
                                  constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                  constant OverviewFadeUniform& overviewFade [[buffer(0)]],
                                  constant Shadow& shadow [[buffer(3)]],
                                  constant LineDashUniform& lineDash [[buffer(4)]],
                                  constant Style* styles [[buffer(5), function_constant(kTileLineFields)]],
                                  constant float2* styleZoomFades [[buffer(6), function_constant(kTileLineFields)]],
                                  constant LineStyle* lineStyles [[buffer(7), function_constant(kTileLineFields)]],
                                  constant TilePaletteColor* palette [[buffer(kTilePaletteBufferIndex), function_constant(kTileLineFields)]],
                                  depth2d_array<float> shadowMap [[texture(0), function_constant(kSamplesShadowCascades)]],
                                  texture2d<half> groundShadowMask [[texture(1), function_constant(kGroundShadowMaskEnabled)]],
                                  constant GroundReliefUniform& relief [[buffer(9), function_constant(kTileGroundReliefShade)]],
                                  texture2d<float> reliefHeights [[texture(3), function_constant(kTileGroundReliefShade)]],
                                  texture2d<float> reliefOcclusion [[texture(4), function_constant(kTileGroundReliefShade)]]) {
    half4 color = tileFragmentColor(in, overviewFade, shadow, lineDash, styles, palette, styleZoomFades, lineStyles,
                                    shadowMap, groundShadowMask, relief, reliefHeights, reliefOcclusion);
    color.rgb = applyGroundFog(color.rgb, in.worldPos, groundFog);
    return color;
}

// The road ribbons (kTileRoadRibbons): the geometry is the road, so there
// is no coverage to compute. Which road owns a pixel is the depth test's
// work, over the rank the vertex stage wrote (RoadRankDepth):
// - An opaque road writes its rank with blending off, so a pixel several
//   roads cover is shaded once, by the road of the highest rank, whatever
//   order they are drawn in.
// - A road that is not opaque this frame (kTileRoadBlended) blends, and
//   writes its rank too, under a test that fails an equal rank: every pixel
//   takes one fragment of a rank, so a translucent road does not darken
//   where two pieces of it overlap. The drawer draws these nearest first,
//   so the pixel belongs to the highest road that covers it. The gaps of a
//   dash pattern are discarded and claim nothing.
//
// A road runs past its tile's square, so that two tiles overlap and show no
// seam (tile-parse, the separate-road path), and the neighbour draws the
// same road there at the same rank. The depth test cannot tell the two
// apart: each tile's depth comes through its own matrix, so the second is
// now a hair nearer and now a hair farther, and a blended road was painted
// twice in patches that moved with the camera. So a blended road is drawn
// inside its tile's square alone, where the neighbour's copy is cut the
// same way. An opaque road keeps its overlap: painted twice, it is the
// same colour.
static inline half4 tileRoadFragmentColor(FragmentIn in,
                                          constant Shadow& shadow,
                                          constant LineDashUniform& lineDash,
                                          constant LineStyle* lineStyles,
                                          depth2d_array<float> shadowMap,
                                          texture2d<half> groundShadowMask) {
    half4 color = in.color;
    float2 shadowFactor = tileGroundShadowFactor(in, shadow, shadowMap, groundShadowMask);
    if (kTileRoadBlended) {
        // The derivative is taken before the discard: fwidth needs the
        // whole 2x2 quad.
        float parameterSpan = fwidth(in.lineParameterRaw);
        float2 seamReach = fwidth(in.tilePosition) * kTileRoadSeamOverlapPx + kTileRoadSeamOverlapUnits;
        if (any(in.tilePosition < -seamReach) || any(in.tilePosition > float2(kTileExtent) + seamReach)) {
            discard_fragment();
        }
        LineStyle lineStyle = lineStyles[in.styleIndex];
        // A vanishing gradient is a saturated parameter (a decoration
        // sharing the style), not an arc: no pattern there.
        if (lineStyle.dashLengthPoints > 0.0 && parameterSpan > 2e-5) {
            // The arc length rides in half tile units (TileVertexIn).
            float unitScale = lineStyle.dashInTileUnits > 0.0 ? 1.0 : lineDash.unitsPerPoint;
            float dashUnits = lineStyle.dashLengthPoints * unitScale;
            float gapUnits = lineStyle.dashGapPoints * unitScale;
            if (dashUnits > 0.0 && gapUnits > 0.0
                && tileDashEdgeDistance(in.lineParameterRaw * 0.5, dashUnits, dashUnits + gapUnits) < 0.0) {
                discard_fragment();
            }
        }
    } else {
        color.a = 1.0h;
    }
    if (kTileRoadsHidden) {
        // After every derivative above. A road past its tile's square is of
        // the cell at the edge. The tile's own y runs north from its south
        // edge, and the cells are counted from the north.
        uint2 cell = uint2(clamp(in.tilePosition / kTileExtent * 4.0, float2(0.0), float2(3.0)));
        if (((lineDash.hiddenRoadCells >> ((3 - cell.y) * 4 + cell.x)) & 1) != 0) {
            discard_fragment();
        }
    }
    color.rgb *= shadowColorMultiplier(shadow, half(shadowFactor.x)) * half(shadowFactor.y);
    return color;
}

fragment half4 tileRoadFragmentShader(FragmentIn in [[stage_in]],
                                      constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                      constant Shadow& shadow [[buffer(3)]],
                                      constant LineDashUniform& lineDash [[buffer(4), function_constant(kTileRoadTilePosition)]],
                                      constant LineStyle* lineStyles [[buffer(7), function_constant(kTileRoadBlended)]],
                                      depth2d_array<float> shadowMap [[texture(0), function_constant(kSamplesShadowCascades)]],
                                      texture2d<half> groundShadowMask [[texture(1), function_constant(kGroundShadowMaskEnabled)]]) {
    half4 color = tileRoadFragmentColor(in, shadow, lineDash, lineStyles, shadowMap, groundShadowMask);
    color.rgb = applyGroundFog(color.rgb, in.worldPos, groundFog);
    return color;
}

struct RoadBlendedOut {
    half4 color [[color(0)]];
    float depth [[depth(any)]];
};

// The blended road ribbons on the plane: the colour, and the depth of the
// plane at the pixel in place of the triangle's (tileRoadPlaneDepth), so
// that a pixel takes one fragment of a rank. On the relief the ground is no
// plane, and the blended roads draw by tileRoadFragmentShader.
fragment RoadBlendedOut tileRoadBlendedFragmentShader(FragmentIn in [[stage_in]],
                                                      constant OverviewFadeUniform& overviewFade [[buffer(0)]],
                                                      constant GroundFog& groundFog [[buffer(kGroundFogBufferIndex)]],
                                                      constant Shadow& shadow [[buffer(3)]],
                                                      constant LineDashUniform& lineDash [[buffer(4)]],
                                                      constant LineStyle* lineStyles [[buffer(7)]],
                                                      depth2d_array<float> shadowMap [[texture(0), function_constant(kSamplesShadowCascades)]],
                                                      texture2d<half> groundShadowMask [[texture(1), function_constant(kGroundShadowMaskEnabled)]]) {
    // The pixel's place on screen in NDC, y up.
    float2 ndc = in.position.xy / max(overviewFade.viewportSizePx, float2(1.0)) * float2(2.0, -2.0)
        + float2(-1.0, 1.0);
    RoadBlendedOut out;
    out.color = tileRoadFragmentColor(in, shadow, lineDash, lineStyles, shadowMap, groundShadowMask);
    out.color.rgb = applyGroundFog(out.color.rgb, in.worldPos, groundFog);
    out.depth = clamp(dot(in.planeDepth, float3(ndc, 1.0)), 0.0, 1.0);
    return out;
}
