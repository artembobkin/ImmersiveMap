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
        // prepares the tiles again.
        if oldValue.mapStyle != newValue.mapStyle {
            if oldValue.mapStyle.preparesTilesAlike(newValue.mapStyle) {
                mark(.style, actions: [.liveApply])
            } else {
                mark(.style, actions: [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
            }
        }
        if oldValue.debug.enableDebugPanel != newValue.debug.enableDebugPanel {
            mark(.debug, actions: [.recreateRenderer])
        } else if oldValue.debug != newValue.debug {
            mark(.debug, actions: [.liveApply])
        }

        // Light, shadows and the atmosphere are per-frame uniforms read from
        // `FrameContext`; the shadow-map texture is reallocated lazily on
        // resolution change, so all of them apply live without recreating the
        // renderer.
        let sceneLiveChanged = oldValue.scene.space != newValue.scene.space
            || oldValue.scene.light != newValue.scene.light
            || oldValue.scene.shadows != newValue.scene.shadows
            || oldValue.scene.atmosphere != newValue.scene.atmosphere
            || oldValue.scene.fog != newValue.scene.fog
            || oldValue.scene.groundFog != newValue.scene.groundFog
            || oldValue.scene.mountainGroundFog != newValue.scene.mountainGroundFog
        if sceneLiveChanged {
            mark(.scene, actions: [.liveApply])
        }
        let sceneBootstrapChanged = oldValue.scene.starfield != newValue.scene.starfield
        if sceneBootstrapChanged {
            mark(.scene, actions: [.rebuildGPUResources, .recreateRenderer])
        }

        // The depth decides how the tiles are parsed (the quarters a tile
        // coarser than the deepest keeps) and the prepared tiles' namespace,
        // both built with the renderer. The rest of the coverage is read
        // per frame.
        if oldValue.tiles.coverage.resolvedMaximumZoomLevel != newValue.tiles.coverage.resolvedMaximumZoomLevel {
            mark(.tiles, actions: [.rebuildPreparedData, .recreateRenderer])
        } else if oldValue.tiles.coverage != newValue.tiles.coverage {
            mark(.tiles, actions: [.liveApply])
        }
        if oldValue.tiles.network != newValue.tiles.network
            || oldValue.tiles.cache != newValue.tiles.cache {
            mark(.tiles, actions: [.invalidateCaches, .recreateRenderer])
        }
        if oldValue.tiles.parsing != newValue.tiles.parsing {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        }
        // The raster tiles' sampler is built with the renderer, and the
        // textures are drawn anew every frame.
        if oldValue.tiles.rasterization != newValue.tiles.rasterization {
            mark(.tiles, actions: [.recreateRenderer])
        }
        // The overview is laid into the tiles by the load pipeline, built
        // with the renderer, and baked into the prepared tiles, whose
        // identity it is part of.
        if oldValue.tiles.overview.isEnabled != newValue.tiles.overview.isEnabled {
            mark(.tiles, actions: [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        }

        // Whether the labels show is read every frame. Every other label
        // field changes what a prepared tile carries, `isPrepared` among
        // them: without it the parser bakes no text.
        var shownAsBefore = newValue.labels
        shownAsBefore.isEnabled = oldValue.labels.isEnabled
        if oldValue.labels != shownAsBefore {
            mark(.labels, actions: [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        } else if oldValue.labels.isEnabled != newValue.labels.isEnabled {
            mark(.labels, actions: [.liveApply])
        }
        if oldValue.pins != newValue.pins {
            mark(.pins, actions: [.rebuildGPUResources, .recreateRenderer])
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
        // FXAA is a pass-plan flag read per frame; the sample count is baked
        // into every pipeline state, so it rebuilds the renderer.
        if oldValue.postProcessing != newValue.postProcessing {
            if oldValue.postProcessing.multisampleCount == newValue.postProcessing.multisampleCount {
                mark(.postProcessing, actions: [.liveApply])
            } else {
                mark(.postProcessing, actions: [.rebuildGPUResources, .recreateRenderer])
            }
        }

        // The archive client, the disk cache and the memory budget are
        // built with the renderer. The map's own tiles are untouched: they
        // do not depend on the models. The depth bias and the zooms of the
        // levels of detail are read per frame.
        if oldValue.modelArchive != newValue.modelArchive {
            if oldValue.modelArchive.withDrawing(of: newValue.modelArchive) == newValue.modelArchive {
                mark(.modelArchive, actions: [.liveApply])
            } else {
                mark(.modelArchive, actions: [.recreateRenderer])
            }
        }

        // The grid is rebuilt from the settings every frame.
        if oldValue.tileGrid != newValue.tileGrid {
            mark(.tileGrid, actions: [.liveApply])
        }

        return ImmersiveMapSettingsApplicationPlan(changedDomains: changedDomains, actions: actions)
    }
}
