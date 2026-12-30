// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The placeIn clip of a retained substitute (a parent drawn in a missing
/// child's slot) is applied by the rasterizer through vertex-stage clip
/// distances, never by a fragment discard. A discard in either tile shader
/// would turn every ground and building draw into punch-through geometry
/// that the GPU must shade before it knows the coverage, which defeats
/// hidden surface removal for the whole world pass; the clip distances give
/// the same slot edge, cut geometrically, with no fragment ever born outside
/// it. Reads the shader sources off the checkout, so it cannot run on a
/// device.
final class TileClipDistanceContractTests: XCTestCase {
    func testGroundShaderClipsWithClipDistancesAndNeverDiscards() throws {
        let source = try shaderSource("Tile/Shaders/Tile.metal")
        // The ground never discards: it would block hidden surface removal
        // for every ground draw. The discards are the roads', inside their
        // own colour function. Two are the blended ribbons': the gaps of a
        // dash pattern, and what lies past the road's own tile, where the
        // neighbour draws the same road. The third is behind a function
        // constant of its own: the cells a road tile's meshes draw instead.
        let roadColor = try XCTUnwrap(source.range(of: "static inline half4 tileRoadFragmentColor("))
        let roadColorEnd = try XCTUnwrap(source.range(of: "\nfragment ", range: roadColor.upperBound ..< source.endIndex))
        XCTAssertEqual(source.components(separatedBy: "discard_fragment").count - 1, 3,
                       "Three discards in the tile shaders: a dash's gap, a tile's seam and a hidden cell")
        let roadColorSource = String(source[roadColor.upperBound ..< roadColorEnd.lowerBound])
        XCTAssertEqual(roadColorSource.components(separatedBy: "discard_fragment").count - 1, 3,
                       "The discards are the roads' alone")
        let blended = try XCTUnwrap(roadColorSource.range(of: "if (kTileRoadBlended) {"))
        XCTAssertNil(roadColorSource.range(of: "discard_fragment", range: roadColorSource.startIndex ..< blended.lowerBound),
                     "An opaque road discards nothing")
        let hidden = try XCTUnwrap(roadColorSource.range(of: "if (kTileRoadsHidden) {"))
        XCTAssertEqual(roadColorSource[hidden.upperBound...].components(separatedBy: "discard_fragment").count - 1, 1,
                       "The hidden cells cost a discard only the pipelines that hide them")
        // The flat tiles carry NO slot clip distances any more: a retained
        // substitute draws at full extent and the tile-priority stencil
        // rejects it wherever a finer tile painted, exactly like the
        // sphere. The buildings carry none either (TileExtruded).
        // The one clip distance here cuts a road ribbon invisible this
        // frame; no near cut (the depth is the projection's, so the
        // hardware clips at the near plane), no slot's edge, and no road
        // distance cut: the roads draw wherever their tile does.
        XCTAssertNil(source.range(of: "localClipBounds"))
        XCTAssertNil(source.range(of: "[[clip_distance]] [4]"))
        XCTAssertTrue(source.contains("float clipDistance [[clip_distance]] [1];"))
        XCTAssertTrue(source.contains("out.clipDistance[0] = 1.0;"))
        XCTAssertNil(source.range(of: "out.position.w - kFlatCameraNearPlane"),
                     "No near cut by clip distance: a triangle cut by it at w = 0 overflows the rasterizer")
        XCTAssertTrue(source.contains("constant float kFlatCameraNearPlane = \(RenderCamera.nearPlane);"),
                      "The shader's near plane is the camera's")
        // The ground's depth is the projection's z scaled by the layer's
        // rank, under the scale the projection gives everything real.
        XCTAssertTrue(source.contains("constant float kFlatRealDepthScale = 1.0 - 1536.0 * kFlatTileLayerDepthStep;"))
        XCTAssertEqual(RenderCamera.realDepthScale, 1 - 1536 * 3.2e-6)
        XCTAssertTrue(source.contains("out.position.z *= layerDepthScale / kFlatRealDepthScale;"))
        XCTAssertNil(source.range(of: "roadFade"), "No road distance fade: the roads are not faded with the distance")
        // The flat rank-depth step is one value with the sphere's, both
        // mirrored by GlobeSurfaceDepthRank.
        XCTAssertTrue(source.contains("constant float kFlatTileLayerDepthStep = 3.2e-6;"))
        XCTAssertTrue(source.contains("constant FlatDepthBand& depthBand [[buffer(7)]]"))
        // The rank rides in the vertex z and no fragment entry of the
        // ground or of an opaque road writes a depth, so those draws keep
        // the early depth test. The band holds a level past the tiles'
        // zoom (FlatGroundStreetTiltOffscreenRenderTests). The one entry
        // that writes a depth is the blended roads' on the plane, which
        // discards already: it writes the plane's depth at the pixel, the
        // same for every fragment of a rank, so a pixel takes one of them.
        XCTAssertEqual(source.components(separatedBy: "[[depth(").count - 1, 1,
                       "One fragment entry writes a depth, the blended roads' on the plane")
        let blendedOut = try XCTUnwrap(source.range(of: "struct RoadBlendedOut {"))
        XCTAssertNotNil(source.range(of: "float depth [[depth(any)]];", range: blendedOut.upperBound ..< source.endIndex))
        XCTAssertTrue(source.contains("fragment RoadBlendedOut tileRoadBlendedFragmentShader("))
        XCTAssertTrue(source.contains("constant bool kTileRoadPlaneDepth = kTileRoadBlended && !kTileGroundRelief;"),
                      "On the relief the ground is no plane")
        XCTAssertNil(source.range(of: "ExactRankDepth"))
        XCTAssertTrue(source.contains("fragment half4 tileFragmentShader("))
        XCTAssertTrue(source.contains("fragment half4 tileRoadFragmentShader("))
        XCTAssertNil(source.range(of: "out.position.z = layerNdcZ * out.position.w;"))
    }

    func testBuildingShadersNeitherClipNorDiscard() throws {
        let source = try shaderSource("Tile/Shaders/TileExtruded.metal")
        XCTAssertNil(source.range(of: "discard_fragment"),
                     "The building shaders must not discard, on the main path or the shadow-caster path")
        // The building coverage draws the tiles of one zoom, each in its
        // own place (BuildingCoveragePlanner): no tile is ever cut to a
        // slot, so neither vertex stage carries a clip distance.
        XCTAssertNil(source.range(of: "[[clip_distance]]"))
        XCTAssertNil(source.range(of: "localClipBounds"))
        XCTAssertNil(source.range(of: "tileExtrudedShadowFragmentShader"),
                     "The shadow-caster pass is depth-only")
    }

    /// The flat ground reads its shadow from the per-pixel mask instead of
    /// sampling the cascades in every blended layer; the atlas bake keeps
    /// the direct path behind the function constant.
    func testGroundShaderReadsTheGroundShadowMaskBehindAFunctionConstant() throws {
        let source = try shaderSource("Tile/Shaders/Tile.metal")
        XCTAssertTrue(source.contains("constant bool kGroundShadowMaskEnabled [[function_constant(0)]];"))
        XCTAssertTrue(source.contains("texture2d<half> groundShadowMask [[texture(1), function_constant(kGroundShadowMaskEnabled)]]"))
        XCTAssertTrue(source.contains("depth2d_array<float> shadowMap [[texture(0), function_constant(kSamplesShadowCascades)]]"),
                      "The two shadow windows are the slices of one array")
        XCTAssertTrue(source.contains("groundShadowMask.sample(maskSampler, in.position.xy * kGroundShadowMaskScale)"))
        XCTAssertTrue(source.contains("constant float kGroundShadowMaskScale = \(GroundShadowMaskPipeline.resolutionScale);"),
                      "The shader's mask scale must mirror GroundShadowMaskPipeline.resolutionScale")
        let mask = try shaderSource("Shadows/Shaders/GroundShadowMask.metal")
        XCTAssertTrue(mask.contains("fragment half4 groundShadowMaskFragmentShader("))
        // The mask takes no screen derivatives, which is what licenses its
        // early exits: a pixel above the horizon or beyond the fade returns
        // lit without touching the map.
        XCTAssertNil(mask.range(of: "sampleShadowFactor("),
                     "The mask uses the specialized ground-plane path, not the generic receiver sampling")
        XCTAssertNil(mask.range(of: "dfdx"), "No screen derivatives: control flow may diverge")
        XCTAssertTrue(mask.contains("if (blend.fade <= 0.0) {"),
                      "Pixels beyond the shadow fade exit before sampling")
        XCTAssertTrue(mask.contains("shadowCascadeBlend(shadow, worldPosition.xy)"),
                      "The fade is radial from the windows' centre, not from the eye, the blend every receiver takes")
        XCTAssertTrue(mask.contains("shadowMapVisibility(shadow, shadowMap, world, float3(0.0), blend, false)"),
                      "The mask reads the shared sampler, the same one every receiver reads")
        // One kernel wherever the shadows are near: the tent, on the ground
        // and on a wall alike. The far window alone takes one compare on a
        // wall, a roof or a model, and the ground keeps the tent there too.
        let uniforms = try shaderSource("Render/Shaders/Shared/RenderUniforms.h")
        XCTAssertEqual(uniforms.components(separatedBy: "sample_compare(").count - 1, 5,
                       "The tent's four taps and the far window's one are the only places that sample the shadow map")
        XCTAssertNil(mask.range(of: "sample_compare("),
                     "The mask must not grow a kernel of its own")
        let extruded = try shaderSource("Tile/Shaders/TileExtruded.metal")
        XCTAssertNil(extruded.range(of: "sample_compare("),
                     "Buildings must not grow a kernel of their own")
        let sceneModel = try shaderSource("SceneModels/Shaders/SceneModel.metal")
        XCTAssertNil(sceneModel.range(of: "sample_compare("),
                     "Scene models must not grow a kernel of their own")
        XCTAssertNil(mask.range(of: "for ("),
                     "One window: nothing to loop over, and no cascade cross-fade")
    }

    /// The sphere tile shader: the same clip, one more distance for the
    /// horizon, no textures, lit through the shared globe surface shading.
    /// The one discard is the ribbons' phases keeping their share of a
    /// ribbon (kTileSphereRibbonPhase): the fills never discard.
    func testSphereShaderClipsWithSlotDistancesAndNeverDiscards() throws {
        let source = try shaderSource("Tile/Shaders/TileSphere.metal")
        XCTAssertEqual(source.components(separatedBy: "discard_fragment(").count - 1, 1,
                       "The ribbon phases discard the other phase's fragments, and nothing else discards")
        let fragment = try XCTUnwrap(source.range(of: "fragment half4 tileSphereFragmentShader"))
        let discard = try XCTUnwrap(source.range(of: "discard_fragment("))
        let lineFields = try XCTUnwrap(source.range(of: "if (kTileSphereLineFields) {", range: fragment.lowerBound ..< source.endIndex))
        XCTAssertLessThan(lineFields.lowerBound, discard.lowerBound, "The discard sits under the ribbons' branch")
        // The resting sphere carries the four slot clips; the morph adds the
        // unroll's cut as a fifth.
        // The sphere carries NO slot clip distances at all: unique sources
        // draw at full extent, on the resting sphere and during the morph
        // alike, and the source-zoom depth band rejects a coarse
        // substitute's overflow (kTileSphereLayerDepthStep). The morph
        // keeps exactly one clip: the unroll's cut.
        XCTAssertNil(source.range(of: "[[clip_distance]] [4]"))
        XCTAssertNil(source.range(of: "[[clip_distance]] [5]"))
        XCTAssertTrue(source.contains("float clipDistance [[clip_distance]] [1];"))
        XCTAssertTrue(source.contains("globeUnrollCutClearance("))
        XCTAssertNil(source.range(of: "localClipBounds"))
        // Which tile owns a pixel is the stencil's job now, not depth's.
        XCTAssertNil(source.range(of: "depthBias"))
        // The depth constants are a binding contract with the CPU mirror.
        XCTAssertTrue(source.contains("constant float kTileSphereLayerDepthStep = 3.2e-6;"))
        XCTAssertEqual(GlobeSurfaceDepthRank.layerDepthStep, 3.2e-6)
        XCTAssertEqual(GlobeSurfaceDepthRank.classDepthBand, 257 * 3.2e-6)
        XCTAssertTrue(source.contains("constant GlobeSurfaceTile& surfaceTile [[buffer(9)]]"))
        XCTAssertNil(source.range(of: "shadowMap"))
        XCTAssertNil(source.range(of: "groundShadowMask"))
        XCTAssertNil(source.range(of: "OcclusionClearance"),
                     "The sphere needs no occlusion clip: back-face culling removes the far side; the morph clips only the unroll's cut")
        XCTAssertTrue(source.contains("globeWorldUVUnitDirection("))
    }

    /// A tile's vertices unwrap their flat morph target around the tile's
    /// centre, on the sphere pipeline, the label kernel and the placeholder
    /// grid alike, so no triangle spans the map at the seam of the wrap.
    func testTileGeometryUnwrapsAroundTheTileCentre() throws {
        let projection = try shaderSource("Globe/Shaders/GlobeTileProjection.h")
        XCTAssertTrue(projection.contains("static inline float globeTileReferenceWorldX(int3 tile)"))
        XCTAssertGreaterThanOrEqual(projection.components(separatedBy: "globeTileReferenceWorldX(tile)").count - 1, 1,
                       "The tile projection passes the tile's centre")
        let transition = try shaderSource("Globe/Shaders/GlobeTransitionProjection.h")
        XCTAssertTrue(transition.contains("float referenceNormalizedWorldX,"))
        XCTAssertTrue(transition.contains("return reference + wrap(value - reference, mapSize);"))
        let sphere = try shaderSource("Tile/Shaders/TileSphere.metal")
        XCTAssertTrue(sphere.contains("surfaceTile.referenceWorldX)"))
    }



    private func shaderSource(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/ImmersiveMap/\(relativePath)"), encoding: .utf8)
    }
}
