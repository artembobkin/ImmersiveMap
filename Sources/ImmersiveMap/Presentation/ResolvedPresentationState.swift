// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

enum ScreenSpaceProjectionMode {
    case globe
    case flat
}

struct ImmersiveMapPresentationState {
    var transition: Float
}

struct SemanticWorldState {
    let cameraState: ImmersiveMapCameraState
}

struct RenderNormalizationState {
    let zoomScale: Double
    let globeRenderRadius: Double
    let flatRenderMapSize: Double
}

struct GlobeRenderState {
    var pan: SIMD2<Double>
    var renderRadius: Double
    var globeUniform: GlobeUniform
}

struct FlatRenderState {
    var pan: SIMD2<Double>
    var renderMapSize: Double

    /// A point of the flat render world (y up, the world `renderMapSize`
    /// wide and panned by `pan`) in normalized Mercator: the inverse of
    /// `ImmersiveMapProjection.flatTileOriginAndSize` at zoom 0.
    func normalizedMercator(ofWorldPoint point: SIMD2<Double>) -> SIMD2<Double> {
        let half = renderMapSize * 0.5
        return SIMD2<Double>((point.x + half - pan.x * half) / renderMapSize,
                             1 - (point.y + half + pan.y * half) / renderMapSize)
    }
}

struct ResolvedPresentationState {
    let semanticWorldState: SemanticWorldState
    let presentationState: ImmersiveMapPresentationState
    let renderNormalizationState: RenderNormalizationState
    let renderSurfaceMode: ViewMode
    let screenSpaceProjectionMode: ScreenSpaceProjectionMode
    let globeRenderState: GlobeRenderState
    let flatRenderState: FlatRenderState

    var transition: Float {
        presentationState.transition
    }

    var globeRenderUniform: GlobeUniform {
        globeRenderState.globeUniform
    }

    var cameraState: ImmersiveMapCameraState {
        semanticWorldState.cameraState
    }

    var flatProjectionInputsEnabled: Bool {
        screenSpaceProjectionMode == .flat
    }
}
