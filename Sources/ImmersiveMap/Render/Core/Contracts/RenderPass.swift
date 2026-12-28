// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  RenderPass.swift
//  ImmersiveMap
//

import Foundation

enum RenderLayer: String, CaseIterable {
    /// The casters of the shadow map's near window, in its own depth-only
    /// pass (`ShadowCascadeSlot.near`).
    case shadowCasters
    /// The same casters into the far window, in a second pass of its own
    /// (`ShadowCascadeSlot.far`), run only when the frame has that window
    /// and it went stale.
    case farShadowCasters
    /// The casters of the ground shade, the buildings and the model tiles,
    /// drawn from straight above into the shade's heights
    /// (`GroundShadeWindow`), in a pass of its own that runs only when the
    /// heights went stale.
    case groundShadeCasters
    /// The ground shade's coverage made of its heights, in the pass after
    /// them (GroundShadeFilter.metal).
    case groundShadeCoverage
    /// The per-pixel shadow factor of the flat ground plane, written by its
    /// own pass right after the shadow map and read by every ground layer of
    /// the world pass in place of a cascade lookup per layer.
    case groundShadowMask
    /// The stars around the globe, painted first over the pass's clear
    /// color (which is space); the tile geometry blends over them.
    case starfield
    /// The tile geometry of the globe drawn straight onto the sphere; it
    /// neither tests nor writes depth: what the planet hides is clipped
    /// against the sphere itself, see `GlobeVectorSurfaceRenderSubsystem`.
    case globeVectorSurface
    case globeCap
    /// The placement prepass of either surface, right before its ground:
    /// the planner's decision in the tile-priority stencil, see
    /// `PlacementStencilRenderSubsystem`.
    case placementStencil
    /// The flat map's ground: the fills, as geometry and as textures. The
    /// roads and the lines over it are a layer of their own.
    case flatMapSurface
    /// What lies on the flat map's ground: the ground's line ribbons, the
    /// roads and the bridges, after the buildings and the models, which
    /// have raised the surface mask bit where they stand
    /// (`TileSourceStencilPriority.surfaceMaskBit`), so nothing of this
    /// layer paints over a building or a model, whatever the depth says
    /// over a relief, see `FlatMapSurfaceRenderSubsystem`.
    case flatMapRoads
    /// The layers of the app's own data, on the ground of either surface:
    /// after the flat map's roads and the trees' shadows, after the globe's
    /// ground, and before the labels painted on the map, which come over
    /// them. Left out of a frame that draws no layer, see
    /// `LayerRenderSubsystem`.
    case appLayers
    /// The labels painted on the map, after the ground and the roads on
    /// either surface: over them, under the buildings and the models, see
    /// `SurfaceLabelRenderSubsystem`.
    case surfaceLabels
    case buildingExtrusion
    case sceneModels
    /// The air around the surface's edge, last of the world layers on both
    /// surfaces: the globe's atmosphere and limb feather, the flat map's fog
    /// band, and their handover through the morph. Two depth-split
    /// fullscreen draws, see `HorizonRenderSubsystem`.
    case horizon
    /// The glow around the bright parts of the world, in passes of its own
    /// after the world pass, each into a small texture (`BloomStep`). The
    /// post-processing layer adds their result.
    case bloom
    /// The finished world carried from the post-processing input into the
    /// target, through FXAA, with the glow, or both: the first draws of
    /// the overlay pass, in a frame that has either
    /// (`PostProcessingRenderSubsystem`).
    case postProcessing
    case labels
    /// The grid of tiles an app's user picks tiles on, in the overlay pass:
    /// over the whole world and over the map's names, so the borders and
    /// the tiles' numbers are never covered by what the map draws, and
    /// under the pins, which are the app's own. Left out of a frame that
    /// shows no grid, see `TileGridRenderSubsystem`.
    case tileGrid
    case pins
    case debugOverlay
}

enum RenderSkipReason: String, CaseIterable, Hashable {
    case zeroDrawableSize
    case missingScreenMatrix
    case missingCameraState
    case inFlightSlotsExhausted
    case missingDrawable
    case missingCommandBuffer
    case noLabelContent
    case noPinContent
    case noSceneModelContent
    case noAppLayerContent
    case noTileGridContent
    case debugOverlayDisabled
    /// Extruded buildings are switched off in the style: the tiles carry no
    /// building geometry, so the building layer and the ownership prepass
    /// that exists only for it are left out of the flat world pass.
    /// The starfield layer, which paints the space background and the stars,
    /// is off because space is configured transparent.
    case transparentSpace
}

struct RenderPassAvailability {
    let renderSurfaceMode: ViewMode
    let labelsEnabled: Bool
    let pinsEnabled: Bool
    let debugOverlayEnabled: Bool
    /// False when space is configured transparent: nothing outside the globe is
    /// painted, so the space background and the stars are skipped.
    let starfieldEnabled: Bool
    /// True when the frame has scene models to draw; without any the model
    /// layer is left out of the world pass instead of encoding nothing.
    var sceneModelsEnabled: Bool = true
    /// True when the frame has layers of the app's data to draw.
    var appLayersEnabled: Bool = true
    /// True when the frame has tiles of the tile grid to draw.
    var tileGridEnabled: Bool = true
}

struct RenderLayerPlanItem {
    let layer: RenderLayer
    let enabled: Bool
    let skipReason: RenderSkipReason?
}

struct RenderLayerPlanner {
    static func plan(availability: RenderPassAvailability) -> [RenderLayerPlanItem] {
        let worldLayers: [RenderLayer] = switch availability.renderSurfaceMode {
        case .flat:
            // The ground, then what stands on it (the buildings before the
            // ground in the drawn order, `RenderPassGraph.worldLayerOrder`,
            // the models after), then what lies on it, the roads, which
            // the standing things have marked their pixels against. The
            // horizon last: the fog band hazes everything painted near the
            // horizon line, buildings and models included, and the labels,
            // which come after, stay crisp.
            [.placementStencil, .flatMapSurface, .buildingExtrusion, .sceneModels, .flatMapRoads, .appLayers, .surfaceLabels, .horizon]
        case .spherical:
            // Sky first: nothing writes surface depth any more (the
            // placeholder grid is gone), so the space background and the
            // stars paint the whole frame and the tile geometry blends over
            // them, opaque where its background quad lands. The horizon last,
            // over the models near the limb.
            [.starfield, .placementStencil, .globeVectorSurface, .appLayers, .surfaceLabels, .globeCap, .sceneModels, .horizon]
        }

        return worldLayers.map { layer in
            switch layer {
            case .starfield where availability.starfieldEnabled == false:
                return RenderLayerPlanItem(layer: layer, enabled: false, skipReason: .transparentSpace)
            case .sceneModels where availability.sceneModelsEnabled == false:
                return RenderLayerPlanItem(layer: layer, enabled: false, skipReason: .noSceneModelContent)
            case .appLayers where availability.appLayersEnabled == false:
                return RenderLayerPlanItem(layer: layer, enabled: false, skipReason: .noAppLayerContent)
            default:
                return RenderLayerPlanItem(layer: layer, enabled: true, skipReason: nil)
            }
        } + [
            RenderLayerPlanItem(layer: .labels,
                                enabled: availability.labelsEnabled,
                                skipReason: availability.labelsEnabled ? nil : .noLabelContent),
            RenderLayerPlanItem(layer: .tileGrid,
                                enabled: availability.tileGridEnabled,
                                skipReason: availability.tileGridEnabled ? nil : .noTileGridContent),
            RenderLayerPlanItem(layer: .pins,
                                enabled: availability.pinsEnabled,
                                skipReason: availability.pinsEnabled ? nil : .noPinContent),
            RenderLayerPlanItem(layer: .debugOverlay,
                                enabled: availability.debugOverlayEnabled,
                                skipReason: availability.debugOverlayEnabled ? nil : .debugOverlayDisabled)
        ]
    }
}
