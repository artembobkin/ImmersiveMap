// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  PinRenderSubsystem.swift
//  ImmersiveMap
//

import Metal

final class PinRenderSubsystem: RenderSubsystem, RenderPassAvailabilityProvider {
    let name: String = "Pins"

    private let pinsRenderer: PinsRenderer
    private let pinSource: PinRenderSource
    private let depthDisabledState: MTLDepthStencilState

    var hasRenderablePins: Bool {
        pinsRenderer.hasRenderablePins
    }

    init(pinsRenderer: PinsRenderer,
         pinSource: PinRenderSource,
         depthDisabledState: MTLDepthStencilState) {
        self.pinsRenderer = pinsRenderer
        self.pinSource = pinSource
        self.depthDisabledState = depthDisabledState
    }

    func contributePassAvailability(settings _: ImmersiveMapSettings,
                                    builder: inout RenderPassAvailabilityBuilder) {
        builder.pinsEnabled = builder.pinsEnabled || hasRenderablePins
    }

    func update(frameContext: FrameContext) {
        pinsRenderer.apply(config: frameContext.services.settings.pins,
                           labels: frameContext.services.settings.labels.base)
        pinsRenderer.update(controller: pinSource.currentPinController,
                               time: frameContext.time)
        frameContext.state[PinState.self].hasActiveAnimations = pinsRenderer.hasActiveAnimations
    }

    func prepareGPU(frameContext: FrameContext) {
        guard let commandBuffer = frameContext.commandBuffer else {
            frameContext.services.diagnostics.recordSkipReason(.missingCommandBuffer)
            return
        }

        pinsRenderer.compute(drawSize: frameContext.drawSize,
                                cameraUniform: frameContext.cameraUniform,
                                resolvedPresentation: frameContext.resolvedPresentation,
                                time: frameContext.time,
                                commandBuffer: commandBuffer,
                                frameSlotIndex: frameContext.frameSlotIndex)
        frameContext.state[PinState.self].hasActiveAnimations = pinsRenderer.hasActiveAnimations
        frameContext.state[SelectionFrameState.self].pickData.append(
            pinsRenderer.selectionSnapshot.withFrameIndex(frameContext.frameIndex))
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard layer == .pins else { return }
        encoder.setDepthStencilState(depthDisabledState)
        RendererPinDrawer.drawPins(renderEncoder: encoder,
                                         screenMatrix: frameContext.cameraMatrices.screen,
                                         time: Float(frameContext.time),
                                         frameSlotIndex: frameContext.frameSlotIndex,
                                         pinsRenderer: pinsRenderer)
    }

}
