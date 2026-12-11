// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The polar caps: the sphere beyond the Mercator edge, drawn after the tile
/// geometry in the constant colours the style states for them (see
/// ImmersiveMapBaseColors). Nothing is
/// baked: the caps are two fan draws with one colour each.
final class GlobeCapRenderSubsystem: RenderSubsystem {
    let name: String = "GlobeCap"

    private let globeCapDepthState: MTLDepthStencilState
    private let depthDisabledState: MTLDepthStencilState
    private let globeCapRenderer: GlobeCapRenderer

    init(globeCapDepthState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         globeCapRenderer: GlobeCapRenderer) {
        self.globeCapDepthState = globeCapDepthState
        self.depthDisabledState = depthDisabledState
        self.globeCapRenderer = globeCapRenderer
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard layer == .globeCap,
              frameContext.renderSurfaceMode == .spherical else {
            return
        }

        encoder.setDepthStencilState(globeCapDepthState)
        globeCapRenderer.draw(renderEncoder: encoder,
                              globeFrame: GlobeFrameConstantsUniform.make(globe: frameContext.globeRenderUniform,
                                                                          cameraMatrix: frameContext.cameraUniform.matrix),
                              globe: frameContext.globeRenderUniform,
                              palette: GlobeCapRenderer.makePalette(baseColors: frameContext.services.baseColors),
                              globeLight: GlobeLightUniform.resolve(frameContext: frameContext))
        encoder.setDepthStencilState(depthDisabledState)
    }

}
