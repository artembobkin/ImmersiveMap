// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

final class RendererLabelDrawer {
    private init() {}

    // Cache of the encoder state actually bound. Metal argument slots live
    // at the encoder level and survive pipeline state changes, so re-setting
    // the same value into the same slot can be skipped: for labels almost all
    // style runs of a batch share the font texture and label shift, and without the cache
    // GPU Frame Capture flagged dozens of such calls as redundant binding.
    private struct EncoderBindings {
        var isPoiPipelineBound = false
        var fragmentTexture: ObjectIdentifier?
        var vertexBuffer0: ObjectIdentifier?
        var vertexBuffer0Offset: Int?
        var labelShift: simd_int1?
        var textStyle: TextStyleUniform?
        var poiIconStyle: PoiIconStyleUniform?
        var routeShieldStyle: RouteShieldStyleUniform?
    }

    /// `palette` is the frame's colours (`TilePaletteFrame`).
    /// `labelOpacity` is the frame's factor over every label's own
    /// opacity (`FrameContextServices.labelOpacity`), the POIs' for a POI's
    /// plate and name.
    static func drawBaseLabels(renderEncoder: MTLRenderCommandEncoder,
                               screenMatrix: matrix_float4x4,
                               screenScale: ScreenScale,
                               textAtlas: TextAtlas,
                               pipelines: LabelPipelines,
                               poiSpriteAtlas: PoiSpriteAtlas,
                               screenPositionsBuffer: MTLBuffer,
                               labelRuntimeMetaBuffer: MTLBuffer,
                               baseLabelsDrawBatches: [BaseLabelDrawBatch],
                               palette: TilePaletteFrame,
                               labelOpacity: LabelOpacityFrame = .solid) {
        var screenMatrixValue = screenMatrix
        // Label geometry is authored in layout points; this is the one place the
        // base label pass converts it to the device pixels the screen matrix maps.
        var pixelsPerPoint = screenScale.pixelsPerPoint

        renderEncoder.setVertexBytes(&screenMatrixValue, length: MemoryLayout<matrix_float4x4>.stride, index: 1)
        renderEncoder.setVertexBuffer(screenPositionsBuffer, offset: 0, index: 2)
        renderEncoder.setVertexBytes(&pixelsPerPoint, length: MemoryLayout<Float>.stride, index: 7)
        renderEncoder.setVertexBuffer(labelRuntimeMetaBuffer, offset: 0, index: 6)

        var bindings = EncoderBindings()

        for drawBatch in baseLabelsDrawBatches {
            for poiIconRun in drawBatch.poiIconRuns {
                guard let poiIconVertices = poiIconRun.localVertices,
                      poiIconRun.localVertexCount > 0 else {
                    continue
                }

                if bindings.isPoiPipelineBound == false {
                    renderEncoder.setRenderPipelineState(pipelines.poiIcon)
                    setFragmentTexture(poiSpriteAtlas.texture, renderEncoder: renderEncoder, bindings: &bindings)
                    bindings.isPoiPipelineBound = true
                }
                let iconStyle = PoiIconStyleUniform(
                    backgroundColor: SIMD4<Float>(palette.rgb(poiIconRun.style.fillColor), 1.0),
                    iconColor: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                    opacity: labelOpacity.opacity(of: poiIconRun.style)
                )
                if bindings.poiIconStyle != iconStyle {
                    var iconStyleValue = iconStyle
                    renderEncoder.setFragmentBytes(&iconStyleValue,
                                                   length: MemoryLayout<PoiIconStyleUniform>.stride,
                                                   index: 0)
                    bindings.poiIconStyle = iconStyle
                }
                setVertexBuffer0(poiIconVertices, renderEncoder: renderEncoder, bindings: &bindings)
                setLabelShift(simd_int1(drawBatch.globalLabelStart), renderEncoder: renderEncoder, bindings: &bindings)
                renderEncoder.drawPrimitives(type: .triangle,
                                             vertexStart: 0,
                                             vertexCount: poiIconRun.localVertexCount)
            }
        }

        drawRouteShieldPlates(renderEncoder: renderEncoder,
                              pipelines: pipelines,
                              baseLabelsDrawBatches: baseLabelsDrawBatches,
                              palette: palette,
                              bindings: &bindings)

        renderEncoder.setRenderPipelineState(pipelines.label)
        drawBaseLabelText(renderEncoder: renderEncoder,
                          screenScale: screenScale,
                          textAtlas: textAtlas,
                          baseLabelsDrawBatches: baseLabelsDrawBatches,
                          palette: palette,
                          labelOpacity: labelOpacity,
                          bindings: &bindings)
    }

    /// `sceneDepth` is the world's depth the buildings paint over the road
    /// names with, and `sceneDepthUniforms` says whether it is read at all
    /// (`RoadLabelDrawSubsystem`); a texture is bound either way.
    static func drawRoadLabels(renderEncoder: MTLRenderCommandEncoder,
                               screenMatrix: matrix_float4x4,
                               screenScale: ScreenScale,
                               textAtlas: TextAtlas,
                               pipelines: LabelPipelines,
                               roadDrawLabels: [DrawRoadLabels],
                               sceneDepth: MTLTexture,
                               sceneDepthUniforms: RoadLabelSceneDepthUniforms,
                               palette: TilePaletteFrame,
                               labelOpacity: LabelOpacityFrame = .solid) {
        guard roadDrawLabels.isEmpty == false else {
            return
        }

        renderEncoder.setRenderPipelineState(pipelines.roadLabel)
        var sceneDepthUniformsValue = sceneDepthUniforms
        renderEncoder.setVertexBytes(&sceneDepthUniformsValue,
                                     length: MemoryLayout<RoadLabelSceneDepthUniforms>.stride,
                                     index: 8)
        renderEncoder.setFragmentBytes(&sceneDepthUniformsValue,
                                       length: MemoryLayout<RoadLabelSceneDepthUniforms>.stride,
                                       index: 1)
        renderEncoder.setFragmentTexture(sceneDepth, index: 1)
        var screenMatrixValue = screenMatrix
        renderEncoder.setVertexBytes(&screenMatrixValue, length: MemoryLayout<matrix_float4x4>.stride, index: 1)
        // Identical for all road labels - bound once per pass.
        var glyphShift: simd_int1 = 0
        renderEncoder.setVertexBytes(&glyphShift, length: MemoryLayout<simd_int1>.stride, index: 5)
        var screenOffset = SIMD2<Float>(repeating: 0.0)
        renderEncoder.setVertexBytes(&screenOffset,
                                     length: MemoryLayout<SIMD2<Float>>.stride,
                                     index: 6)
        var pixelsPerPoint = screenScale.pixelsPerPoint
        renderEncoder.setVertexBytes(&pixelsPerPoint, length: MemoryLayout<Float>.stride, index: 7)

        var bindings = EncoderBindings()
        for drawLabel in roadDrawLabels {
            guard drawLabel.localGlyphVertexCount > 0 else {
                continue
            }

            renderEncoder.setVertexBuffer(drawLabel.placementBuffer, offset: 0, index: 2)
            renderEncoder.setVertexBuffer(drawLabel.glyphInputBuffer, offset: 0, index: 3)
            renderEncoder.setVertexBuffer(drawLabel.runtimeMetaBuffer, offset: 0, index: 4)
            setVertexBuffer0(drawLabel.localGlyphVertices, renderEncoder: renderEncoder, bindings: &bindings)

            // One draw a look: the fragment stage resolves the fill and the
            // halo from the two distance fields at once (shadeGlyph), so
            // nothing is gained by an outline pass under a fill pass except
            // twice the fragments.
            var vertexStart = 0
            for run in drawLabel.styleRuns {
                // The runs of a cached tile are untrusted input: none reads past the vertices.
                let vertexCount = min(run.vertexCount, drawLabel.localGlyphVertexCount - vertexStart)
                guard vertexCount > 0 else {
                    break
                }
                let style = run.style
                setFragmentTexture(textAtlas.texture(for: style.weight), renderEncoder: renderEncoder, bindings: &bindings)
                var textStyle = TextStyleUniform(textColor: palette.rgb(style.fillColor),
                                                 strokeColor: palette.rgb(style.strokeColor),
                                                 strokeWidthPx: style.haloWidthPixels(screenScale: screenScale),
                                                 fillBiasPx: style.emboldenPixels(screenScale: screenScale),
                                                 opacity: labelOpacity.opacity(of: style),
                                                 haloSoftness: style.haloSoftness)
                textStyle.distanceRange = textAtlas.layout.source.atlasGeometry(for: style.weight).distanceRange
                setTextStyle(textStyle, renderEncoder: renderEncoder, bindings: &bindings)
                renderEncoder.drawPrimitives(type: .triangle,
                                             vertexStart: vertexStart,
                                             vertexCount: vertexCount)
                vertexStart += vertexCount
            }
        }
    }

    /// The plates of the route signs, one draw per plate run, over the POI
    /// discs and under every label's text: a sign's number is a glyph run
    /// of its own and draws over its plate with the rest of the text.
    private static func drawRouteShieldPlates(renderEncoder: MTLRenderCommandEncoder,
                                              pipelines: LabelPipelines,
                                              baseLabelsDrawBatches: [BaseLabelDrawBatch],
                                              palette: TilePaletteFrame,
                                              bindings: inout EncoderBindings) {
        var isPipelineBound = false
        for drawBatch in baseLabelsDrawBatches {
            for run in drawBatch.routeShieldRuns {
                guard let vertices = run.localVertices, run.localVertexCount > 0 else {
                    continue
                }
                if isPipelineBound == false {
                    renderEncoder.setRenderPipelineState(pipelines.routeShield)
                    isPipelineBound = true
                }
                let style = RouteShieldStyleUniform(run.style, palette: palette)
                if bindings.routeShieldStyle != style {
                    var styleValue = style
                    renderEncoder.setFragmentBytes(&styleValue,
                                                   length: MemoryLayout<RouteShieldStyleUniform>.stride,
                                                   index: 0)
                    bindings.routeShieldStyle = style
                    // The slot is shared with the other fragment uniforms.
                    bindings.poiIconStyle = nil
                    bindings.textStyle = nil
                }
                setVertexBuffer0(vertices, renderEncoder: renderEncoder, bindings: &bindings)
                setLabelShift(simd_int1(drawBatch.globalLabelStart), renderEncoder: renderEncoder, bindings: &bindings)
                renderEncoder.drawPrimitives(type: .triangle,
                                             vertexStart: 0,
                                             vertexCount: run.localVertexCount)
            }
        }
    }

    /// The base label text, one draw per style run: the fragment stage
    /// shades the fill and the halo together from the two distance fields
    /// (shadeGlyph), so the former outline pass under a fill pass only
    /// doubled the fragments. Where two labels touch, the later one's halo
    /// now covers the earlier one's fill, which the collision pass keeps
    /// rare and the halo width keeps small.
    private static func drawBaseLabelText(renderEncoder: MTLRenderCommandEncoder,
                                          screenScale: ScreenScale,
                                          textAtlas: TextAtlas,
                                          baseLabelsDrawBatches: [BaseLabelDrawBatch],
                                          palette: TilePaletteFrame,
                                          labelOpacity: LabelOpacityFrame,
                                          bindings: inout EncoderBindings) {
        for drawBatch in baseLabelsDrawBatches {
            for run in drawBatch.labelsByStyleRuns {
                guard let localGlyphVertices = run.localGlyphVertices,
                      run.localGlyphVertexCount > 0 else {
                    continue
                }

                let style = run.style
                let texture = textAtlas.texture(for: style.weight)
                // The colours are the frame's, the style's at the planning
                // zoom.
                var textStyle = TextStyleUniform(textColor: palette.rgb(style.fillColor),
                                                 strokeColor: palette.rgb(style.strokeColor),
                                                 strokeWidthPx: style.haloWidthPixels(screenScale: screenScale),
                                                 fillBiasPx: style.emboldenPixels(screenScale: screenScale),
                                                 opacity: labelOpacity.opacity(of: style),
                                                 haloSoftness: style.haloSoftness)
                textStyle.distanceRange = textAtlas.layout.source.atlasGeometry(for: style.weight).distanceRange

                setFragmentTexture(texture, renderEncoder: renderEncoder, bindings: &bindings)
                setTextStyle(textStyle, renderEncoder: renderEncoder, bindings: &bindings)
                setVertexBuffer0(localGlyphVertices, renderEncoder: renderEncoder, bindings: &bindings)
                setLabelShift(simd_int1(drawBatch.globalLabelStart), renderEncoder: renderEncoder, bindings: &bindings)
                renderEncoder.drawPrimitives(type: .triangle,
                                             vertexStart: 0,
                                             vertexCount: run.localGlyphVertexCount)
            }
        }
    }

    private static func setFragmentTexture(_ texture: MTLTexture?,
                                           renderEncoder: MTLRenderCommandEncoder,
                                           bindings: inout EncoderBindings) {
        guard let texture else { return }
        let identity = ObjectIdentifier(texture)
        guard bindings.fragmentTexture != identity else { return }
        renderEncoder.setFragmentTexture(texture, index: 0)
        bindings.fragmentTexture = identity
    }

    private static func setVertexBuffer0(_ view: TileBufferView,
                                         renderEncoder: MTLRenderCommandEncoder,
                                         bindings: inout EncoderBindings) {
        // Views of different tiles share one backing buffer per tile, so the
        // dedup key is (buffer, offset), not the buffer alone.
        let identity = ObjectIdentifier(view.buffer)
        guard bindings.vertexBuffer0 != identity || bindings.vertexBuffer0Offset != view.offset else { return }
        renderEncoder.setVertexBuffer(view.buffer, offset: view.offset, index: 0)
        bindings.vertexBuffer0 = identity
        bindings.vertexBuffer0Offset = view.offset
    }

    private static func setLabelShift(_ shift: simd_int1,
                                      renderEncoder: MTLRenderCommandEncoder,
                                      bindings: inout EncoderBindings) {
        guard bindings.labelShift != shift else { return }
        var shiftValue = shift
        renderEncoder.setVertexBytes(&shiftValue, length: MemoryLayout<simd_int1>.stride, index: 3)
        bindings.labelShift = shift
    }

    private static func setTextStyle(_ textStyle: TextStyleUniform,
                                     renderEncoder: MTLRenderCommandEncoder,
                                     bindings: inout EncoderBindings) {
        guard bindings.textStyle != textStyle else { return }
        var textStyleValue = textStyle
        renderEncoder.setFragmentBytes(&textStyleValue,
                                       length: MemoryLayout<TextStyleUniform>.stride,
                                       index: 0)
        bindings.textStyle = textStyle
    }
}
