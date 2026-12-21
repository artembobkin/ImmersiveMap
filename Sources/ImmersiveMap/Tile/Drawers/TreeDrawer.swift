// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

enum TreeDrawer {
    /// A stand of trees shared by the world and ground-shadow passes:
    /// one kind on one tile, in the visible part of the frame's buffer.
    struct Item {
        let tile: Tile
        let kind: ImmersiveMapTreeKind
        let uniform: TreeTileUniform
        let instances: Range<Int>

        /// The first `share` of each run of `starts` that `quarters`
        /// draws (`TileQuarters.runs`, a quarter at a time, never joined:
        /// each is thinned on its own), at least one tree of a run that
        /// has any. `count` is the tile's trees.
        static func instanceRanges(count: Int, starts: [Int], quarters: UInt8, share: Float) -> [Range<Int>] {
            let runs: [Range<Int>]
            if starts.count == TileQuarters.count + 1 {
                runs = (0..<TileQuarters.count).compactMap { quarter in
                    quarters & (1 << quarter) != 0 ? starts[quarter]..<starts[quarter + 1] : nil
                }
            } else {
                runs = quarters == TileQuarters.all ? [0..<count] : []
            }
            return runs.compactMap { run in
                guard run.isEmpty == false else { return nil }
                let drawn = min(run.count, max(Int((Float(run.count) * share).rounded(.up)), 1))
                return run.lowerBound..<(run.lowerBound + drawn)
            }
        }
    }

    /// One kind of tree as the frame draws it: its model and its colours.
    struct Species {
        let kind: ImmersiveMapTreeKind
        let mesh: TreeModelMesh
        let palette: ImmersiveMapTreePalette
    }

    /// The trees of the frame's tiles, instanced from the level `level` of
    /// each kind's model, opaque with depth test and depth write, straight
    /// into the world pass as the buildings are, in the kind's colours.
    /// `lightDirection` points towards the light.
    static func draw(renderEncoder: MTLRenderCommandEncoder,
                     cameraUniform: CameraUniform,
                     items: [Item],
                     species: [Species],
                     level: Int,
                     zoom: Double,
                     instances: MTLBuffer,
                     lightDirection: SIMD3<Float>,
                     pipeline: TreePipeline,
                     stencilTestState: MTLDepthStencilState,
                     depthDisabledState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }
        var cameraUniformValue = cameraUniform

        // The models' triangles are wound counter-clockwise seen from
        // outside; the ground is declared the same in this encoder.
        renderEncoder.setFrontFacing(.counterClockwise)
        renderEncoder.setCullMode(.back)
        renderEncoder.setRenderPipelineState(pipeline.pipelineState)
        renderEncoder.setDepthStencilState(stencilTestState)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)

        for species in species {
            var frameUniform = TreeFrameUniform(species: species, zoom: zoom, lightDirection: lightDirection)
            renderEncoder.setVertexBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            renderEncoder.setFragmentBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            drawModels(items: items, species: species, level: level, instances: instances, renderEncoder: renderEncoder) { tile in
                renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.reference(sourceZoom: tile.z)
                                                       | TileSourceStencilPriority.surfaceMaskBit)
            }
        }

        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthStencilState(depthDisabledState)
    }

    /// The shadows of the same trees on the ground, each the model laid flat
    /// along the sun's rays, into the ground shadow mask's pass:
    /// `shadowUniform` gives the strength and the fade with the distance the
    /// shadow map gives every other shadow.
    static func drawShadows(renderEncoder: MTLRenderCommandEncoder,
                            cameraUniform: CameraUniform,
                            shadowUniform: ShadowUniform,
                            items: [Item],
                            species: [Species],
                            level: Int,
                            zoom: Double,
                            instances: MTLBuffer,
                            lightDirection: SIMD3<Float>,
                            pipeline: TreePipeline,
                            depthDisabledState: MTLDepthStencilState) {
        guard items.isEmpty == false, shadowUniform.strength > 0 else { return }
        var cameraUniformValue = cameraUniform
        var shadowUniformValue = shadowUniform

        renderEncoder.setCullMode(.none)
        renderEncoder.setRenderPipelineState(pipeline.shadowPipelineState)
        renderEncoder.setDepthStencilState(depthDisabledState)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)
        renderEncoder.setFragmentBytes(&shadowUniformValue, length: MemoryLayout<ShadowUniform>.stride, index: 5)
        for species in species {
            var frameUniform = TreeFrameUniform(species: species, zoom: zoom, lightDirection: lightDirection)
            renderEncoder.setVertexBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            drawModels(items: items, species: species, level: level, instances: instances, renderEncoder: renderEncoder)
        }
    }

    /// The species' model, its level `level`, at every tree of the items that
    /// stand it. `willDraw` is handed each tile before its draw.
    private static func drawModels(items: [Item],
                                   species: Species,
                                   level: Int,
                                   instances: MTLBuffer,
                                   renderEncoder: MTLRenderCommandEncoder,
                                   willDraw: (Tile) -> Void = { _ in }) {
        let mesh = species.mesh
        let levelOfDetail = mesh.contents.levels[min(max(level, 0), mesh.contents.levels.count - 1)]
        renderEncoder.setVertexBuffer(mesh.buffer, offset: levelOfDetail.vertexOffset, index: 0)
        for item in items where item.kind == species.kind {
            var uniform = item.uniform
            renderEncoder.setVertexBytes(&uniform, length: MemoryLayout<TreeTileUniform>.stride, index: 3)
            renderEncoder.setVertexBuffer(instances,
                                          offset: item.instances.lowerBound * MemoryLayout<TreeInstance>.stride,
                                          index: 4)
            willDraw(item.tile)
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: levelOfDetail.indexCount,
                                                indexType: .uint16,
                                                indexBuffer: mesh.buffer,
                                                indexBufferOffset: levelOfDetail.indexOffset,
                                                instanceCount: item.instances.count)
        }
    }
}

/// Mirror of `TreeTile` in Trees.metal (vertex buffer 3).
struct TreeTileUniform {
    var modelMatrix: matrix_float4x4
    var heightScale: Float
}

/// Mirror of `TreeFrame` in Trees.metal (vertex and fragment buffer 7):
/// the direction towards the light and one kind's colours at the camera zoom.
struct TreeFrameUniform {
    var lightDirection: SIMD4<Float>
    var crownColor: SIMD4<Float>
    var crownShadeColor: SIMD4<Float>
    var trunkColor: SIMD4<Float>

    init(species: TreeDrawer.Species, zoom: Double, lightDirection: SIMD3<Float>) {
        let palette = species.palette
        self.lightDirection = SIMD4<Float>(simd_normalize(lightDirection), 0)
        crownColor = SIMD4<Float>(palette.crownColor.value(atZoom: zoom), 1)
        crownShadeColor = SIMD4<Float>(palette.crownShadeColor.value(atZoom: zoom), 1)
        trunkColor = SIMD4<Float>(palette.trunkColor.value(atZoom: zoom), 1)
    }
}
