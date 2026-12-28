// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

public enum ImmersiveMapSettingsChangeDomain: String, CaseIterable, Equatable {
    case renderLoop
    case camera
    case presentation
    case tiles
    case labels
    case scene
    case style
    case pins
    case attribution
    case postProcessing
    case debug
    case controls
    case modelArchive
    case tileGrid
    case buildingTiles
    case roadArchive
}

public enum ImmersiveMapSettingsApplyAction: String, CaseIterable, Equatable {
    case liveApply
    case invalidateCaches
    case rebuildPreparedData
    case rebuildGPUResources
    case recreateRenderer
}

public struct ImmersiveMapSettingsApplicationPlan: Equatable {
    public let changedDomains: Set<ImmersiveMapSettingsChangeDomain>
    public let actions: Set<ImmersiveMapSettingsApplyAction>

    public var requiresRendererRecreation: Bool {
        actions.contains(.recreateRenderer)
    }
}

public enum ImmersiveMapSettingsApplicationPlanner {
    /// Builds a plan for applying new settings, separating live updates from changes
    /// that require recreating the renderer because of caches, prepared data, or GPU resources.
    /// This logic lives outside `ImmersiveMapSettings` because settings describe state,
    /// while deciding how to apply them belongs to the map's runtime policy.
    public static func makePlan(from oldValue: ImmersiveMapSettings,
                                to newValue: ImmersiveMapSettings) -> ImmersiveMapSettingsApplicationPlan {
        var changedDomains = Set<ImmersiveMapSettingsChangeDomain>()
        var actions = Set<ImmersiveMapSettingsApplyAction>()

        func mark(_ domain: ImmersiveMapSettingsChangeDomain,
                  actions domainActions: [ImmersiveMapSettingsApplyAction]) {
            changedDomains.insert(domain)
            actions.formUnion(domainActions)
        }

        if oldValue.renderLoop != newValue.renderLoop {
            mark(.renderLoop, actions: [.liveApply])
        }
        if oldValue.camera != newValue.camera {
            mark(.camera, actions: [.liveApply])
        }
        if oldValue.presentation != newValue.presentation {
            mark(.presentation, actions: [.liveApply])
        }
        // A style that draws from the same prepared tiles and differs only
        // by its colours (the palette and the base colours, read by every
        // frame) recolours the open map. Any other change of the style
        // prepares the tiles again, behind the ones on screen
        // (`TileRenderStore.reconfigure`). Only another reading of the
        // tiles, a schema, makes the renderer anew.
        if oldValue.mapStyle != newValue.mapStyle {
            if oldValue.mapStyle.preparesTilesAlike(newValue.mapStyle) {
                mark(.style, actions: [.liveApply])
            } else if oldValue.mapStyle.readsTilesAlike(newValue.mapStyle) {
                mark(.style, actions: [.invalidateCaches, .rebuildPreparedData])
            } else {
                mark(.style, actions: [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
            }
        }
        if oldValue.debug.enableDebugPanel != newValue.debug.enableDebugPanel {
            mark(.debug, actions: [.recreateRenderer])
        } else if oldValue.debug != newValue.debug {
            mark(.debug, actions: [.liveApply])
        }

        // Light, shadows, the atmosphere and the models' lighting are
        // per-frame uniforms read from `FrameContext`; the shadow-map texture is reallocated lazily on
        // resolution change, so all of them apply live without recreating the
        // renderer.
        let sceneLiveChanged = oldValue.scene.space != newValue.scene.space
            || oldValue.scene.light != newValue.scene.light
            || oldValue.scene.shadows != newValue.scene.shadows
            || oldValue.scene.atmosphere != newValue.scene.atmosphere
            || oldValue.scene.fog != newValue.scene.fog
            || oldValue.scene.groundFog != newValue.scene.groundFog
            || oldValue.scene.mountainGroundFog != newValue.scene.mountainGroundFog
            || oldValue.scene.modelLighting != newValue.scene.modelLighting
            || oldValue.scene.cityLighting != newValue.scene.cityLighting
        if sceneLiveChanged {
            mark(.scene, actions: [.liveApply])
        }
        // The stars are made anew in place when their settings change.
        if oldValue.scene.starfield != newValue.scene.starfield {
            mark(.scene, actions: [.liveApply])
        }
        // The buildings' and the trees' drawers read their settings per
        // frame. What the parser keeps of a tile by them (whether a
        // tile stands trees and how many) is
        // part of the tiles' identity: a change of those prepares the
        // tiles again behind the ones on screen.
        if oldValue.scene.extrusion != newValue.scene.extrusion
            || oldValue.scene.trees != newValue.scene.trees {
            let before = TileParseOptions(settings: oldValue)
            let after = TileParseOptions(settings: newValue)
            let parsedAlike = before.treeMinimumSourceZoom == after.treeMinimumSourceZoom
                && before.treeMaximumPerTile == after.treeMaximumPerTile
            mark(.scene, actions: parsedAlike ? [.liveApply] : [.invalidateCaches, .rebuildPreparedData])
        }

        // The depth decides how the tiles are parsed (the quarters a tile
        // coarser than the deepest keeps its trees by) and the prepared tiles' namespace,
        // both built with the renderer. The rest of the coverage is read
        // per frame.
        if oldValue.tiles.coverage.resolvedMaximumZoomLevel != newValue.tiles.coverage.resolvedMaximumZoomLevel {
            mark(.tiles, actions: [.rebuildPreparedData, .recreateRenderer])
        } else if oldValue.tiles.coverage != newValue.tiles.coverage {
            mark(.tiles, actions: [.liveApply])
        }
        // The source, its headers and the caches are the loader's, which
        // the tile store makes again in place: the tiles of another source
        // are prepared behind the ones on screen, and a header's value or
        // a budget changes no tile.
        if oldValue.tiles.network != newValue.tiles.network
            || oldValue.tiles.cache != newValue.tiles.cache {
            mark(.tiles, actions: [.invalidateCaches])
        }
        if oldValue.tiles.parsing != newValue.tiles.parsing {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData])
        }
        // The flattening's grid is how the tiles are parsed and part of
        // their identity, and the drawers that walk it are built with the
        // renderer.
        if oldValue.tiles.groundFlattening != newValue.tiles.groundFlattening {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        }
        // The relief's terrain store is built with the renderer, and
        // whether the relief stands and the zoom it appears at are part of
        // the prepared tiles' identity. How the frames draw it (its
        // height, where it collapses, its shadows, the camera's clearance,
        // the surroundings it reports) is taken in place.
        var reliefDrawnAsBefore = newValue.tiles.groundRelief
        reliefDrawnAsBefore.castsShadows = oldValue.tiles.groundRelief.castsShadows
        reliefDrawnAsBefore.surroundings = oldValue.tiles.groundRelief.surroundings
        reliefDrawnAsBefore.exaggeration = oldValue.tiles.groundRelief.exaggeration
        reliefDrawnAsBefore.collapseZoom = oldValue.tiles.groundRelief.collapseZoom
        reliefDrawnAsBefore.collapsesWhereTerrainIsMissing = oldValue.tiles.groundRelief.collapsesWhereTerrainIsMissing
        reliefDrawnAsBefore.transitionSeconds = oldValue.tiles.groundRelief.transitionSeconds
        reliefDrawnAsBefore.cameraClearanceMetres = oldValue.tiles.groundRelief.cameraClearanceMetres
        if oldValue.tiles.groundRelief != reliefDrawnAsBefore {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        } else if oldValue.tiles.groundRelief != newValue.tiles.groundRelief {
            mark(.tiles, actions: [.liveApply])
        }
        // The raster tiles' textures do not depend on how they are sampled:
        // the sampler is made again in place.
        if oldValue.tiles.rasterization != newValue.tiles.rasterization {
            mark(.tiles, actions: [.liveApply])
        }
        // The overview is laid into the tiles by the load pipeline and
        // baked into the prepared tiles, whose identity it and its archive
        // are part of. The archive of an overview that is off is nothing.
        let overviewBefore = oldValue.tiles.overview
        let overviewAfter = newValue.tiles.overview
        if overviewBefore.isEnabled != overviewAfter.isEnabled
            || (overviewAfter.isEnabled && overviewBefore.source != overviewAfter.source) {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData])
        }

        // What a prepared tile carries of its labels is baked by the
        // parser: the language and its fallback, and `isPrepared`, without
        // which no text is baked at all. A change prepares the tiles again
        // behind the ones on screen. The glyphs' source is another atlas,
        // which the tiles on screen and the ones prepared anew cannot
        // share: the renderer is made anew. The rest is read every frame:
        // whether the labels show, and what the frames place and collide
        // them by (`base`, `road`).
        if oldValue.labels.glyphs != newValue.labels.glyphs {
            mark(.labels, actions: [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
        } else if oldValue.labels.language != newValue.labels.language
            || oldValue.labels.fallbackPolicy != newValue.labels.fallbackPolicy
            || oldValue.labels.isPrepared != newValue.labels.isPrepared {
            mark(.labels, actions: [.invalidateCaches, .rebuildPreparedData])
        } else if oldValue.labels != newValue.labels {
            mark(.labels, actions: [.liveApply])
        }
        // The pins' renderer takes the frame's settings and makes again
        // only the atlas or the shape a change touches.
        if oldValue.pins != newValue.pins {
            mark(.pins, actions: [.liveApply])
        }
        // The badge shows the resolved attribution, which the overview's
        // credit is part of: its zoom is badge text, applied in place.
        if oldValue.attribution != newValue.attribution
            || oldValue.tiles.overview != newValue.tiles.overview {
            mark(.attribution, actions: [.liveApply])
        }
        // The controls are views over the map: hidden and shown in place.
        if oldValue.controls != newValue.controls {
            mark(.controls, actions: [.liveApply])
        }
        // FXAA and the glow are pass-plan flags read per frame. The sample
        // count is baked into every pipeline state, so it rebuilds the renderer.
        if oldValue.postProcessing != newValue.postProcessing {
            if oldValue.postProcessing.multisampleCount == newValue.postProcessing.multisampleCount {
                mark(.postProcessing, actions: [.liveApply])
            } else {
                mark(.postProcessing, actions: [.rebuildGPUResources, .recreateRenderer])
            }
        }

        // Another archive or other budgets for it are another store of
        // the models, made in place. The map's own tiles are untouched:
        // they do not depend on the models. The depth bias and the zooms
        // of the levels of detail are read per frame.
        if oldValue.modelArchive != newValue.modelArchive {
            mark(.modelArchive, actions: [.liveApply])
        }

        // The road tiles are not drawn by this engine yet: nothing is built of them.
        if oldValue.roadArchive != newValue.roadArchive {
            mark(.roadArchive, actions: [.liveApply])
        }

        // The grid is rebuilt from the settings every frame.
        if oldValue.tileGrid != newValue.tileGrid {
            mark(.tileGrid, actions: [.liveApply])
        }

        // Another source of the buildings, or other budgets, are another
        // store of them, made in place. The map's own tiles hold no
        // building either way.
        if oldValue.buildingTiles != newValue.buildingTiles {
            mark(.buildingTiles, actions: [.liveApply])
        }

        return ImmersiveMapSettingsApplicationPlan(changedDomains: changedDomains, actions: actions)
    }
}
