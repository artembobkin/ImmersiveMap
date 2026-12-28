// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

enum TreeDrawer {
    /// A run of trees in a buffer: `count` of them from the byte `offset`.
    struct Run {
        let buffer: MTLBuffer
        let offset: Int
        let count: Int
    }

    /// One tile's trees this frame: the placement they draw from, which
    /// of its trees draw as their models and which as sprites
    /// (`TreeDetailSplit`, over a prefix of each quarter drawn, a quarter's
    /// trees being sorted by priority, or of the whole tile's), and how far
    /// the tile has risen out of the ground (`ExtrusionRise`).
    struct Item {
        let placement: PlaceTile
        /// The trees the tile stands (`TreeZones`): one kind, or two that
        /// share its trees.
        let stands: [TreeZones.Stand]
        /// The trees near the camera, of the tile's own instances, of the
        /// ones off the buildings (`TreeBuildingClearance`) or of a copy by
        /// detail.
        let models: [Run]
        /// The trees far from it.
        let sprites: [Run]
        let riseScale: Float
        /// How much smaller the trees the tile adds to its parent's stand
        /// this frame, 0 for whole (`TreeInstance.infill`).
        var infillReduction: Float = 0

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

    /// One kind of tree as the frame draws it: its model, its colours and
    /// its pictures, nil until they are made.
    struct Species {
        let kind: ImmersiveMapTreeKind
        let mesh: TreeModelMesh
        let palette: ImmersiveMapTreePalette
        let impostor: TreeImpostor?
    }

    /// The trees of the frame's tiles, opaque with depth test and depth
    /// write, straight into the world pass as the buildings are, in the
    /// kind's colours: the near ones instanced from the level `level` of
    /// each kind's model, the far ones as sprites, or from the model's last
    /// level while the kind's pictures are not drawn. `lightDirection`
    /// points towards the light.
    static func draw(renderEncoder: MTLRenderCommandEncoder,
                     cameraUniform: CameraUniform,
                     items: [Item],
                     species: [Species],
                     level: Int,
                     zoom: Double,
                     flatRenderState: FlatRenderState,
                     lightDirection: SIMD3<Float>,
                     pipeline: TreePipeline,
                     stencilTestState: MTLDepthStencilState,
                     depthDisabledState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }
        var cameraUniformValue = cameraUniform

        // Clip W decreases by the cosine of pitch per unit of height.
        // Fade out the overhead correction by the time the vertical
        // through the camera reaches the edge of the view.
        let overhead = smoothstep(edge0: cos(RenderCamera.verticalFovRadians * 0.5),
                                  edge1: 1, x: -cameraUniform.matrix.columns.2.w)

        renderEncoder.setFrontFacing(.counterClockwise)
        renderEncoder.setRenderPipelineState(pipeline.pipelineState)
        renderEncoder.setDepthStencilState(stencilTestState)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)
        let setStencil: (Tile) -> Void = { tile in
            renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.reference(sourceZoom: tile.z)
                                                   | TileSourceStencilPriority.surfaceMaskBit)
        }

        for species in species {
            // A frond can change winding between its side and top outlines.
            renderEncoder.setCullMode(species.kind == .palm ? .none : .back)
            renderEncoder.setFragmentTexture(pipeline.brushes[species.kind], index: 0)
            var frameUniform = TreeFrameUniform(species: species, zoom: zoom, lightDirection: lightDirection)
            renderEncoder.setVertexBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            renderEncoder.setFragmentBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            let hasSprites = species.impostor?.canDrawSprites == true
            drawModels(items: items, runs: \.models, species: species, level: level,
                       overhead: overhead, flatRenderState: flatRenderState, renderEncoder: renderEncoder, willDraw: setStencil)
            if hasSprites == false {
                drawModels(items: items, runs: \.sprites, species: species, level: Int.max,
                           overhead: overhead, flatRenderState: flatRenderState, renderEncoder: renderEncoder, willDraw: setStencil)
            }
        }

        // The sprites after every model, so the pipeline changes once.
        renderEncoder.setCullMode(.none)
        renderEncoder.setRenderPipelineState(pipeline.spritePipelineState)
        renderEncoder.setFragmentSamplerState(pipeline.pictureSampler, index: 0)
        for species in species {
            guard let impostor = species.impostor, impostor.canDrawSprites else { continue }
            var frameUniform = TreeFrameUniform(species: species, zoom: zoom, lightDirection: lightDirection)
            var spriteUniform = TreeSpriteUniform(impostor: impostor)
            renderEncoder.setFragmentBytes(&frameUniform, length: MemoryLayout<TreeFrameUniform>.stride, index: 7)
            renderEncoder.setVertexBytes(&spriteUniform, length: MemoryLayout<TreeSpriteUniform>.stride, index: 8)
            renderEncoder.setFragmentTexture(impostor.normals, index: 0)
            renderEncoder.setFragmentTexture(impostor.shading, index: 1)
            forEachTile(items: items, runs: \.sprites, species: species, overhead: overhead, flatRenderState: flatRenderState, renderEncoder: renderEncoder) { tile, instanceCount in
                setStencil(tile)
                renderEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instanceCount)
            }
        }

        renderEncoder.setDepthStencilState(depthDisabledState)
    }

    /// The shadows of the same trees on the ground, each a quad with the
    /// picture of its kind's shadow (`TreeImpostor.shadow`), into the ground
    /// shadow mask's pass: `shadowUniform` gives the strength and the fade
    /// with the distance the shadow map gives every other shadow. A kind
    /// whose picture is not drawn yet lays none.
    static func drawShadows(renderEncoder: MTLRenderCommandEncoder,
                            cameraUniform: CameraUniform,
                            shadowUniform: ShadowUniform,
                            items: [Item],
                            species: [Species],
                            flatRenderState: FlatRenderState,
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
        renderEncoder.setFragmentSamplerState(pipeline.pictureSampler, index: 0)
        for species in species {
            guard let impostor = species.impostor else { continue }
            var shape = impostor.shadowShape(lightDirection: lightDirection)
            guard impostor.canDrawShadow(shape) else { continue }
            renderEncoder.setVertexBytes(&shape, length: MemoryLayout<TreeShadowShape>.stride, index: 8)
            renderEncoder.setFragmentTexture(impostor.shadow, index: 0)
            for runs in [\Item.models, \Item.sprites] {
                forEachTile(items: items, runs: runs, species: species, flatRenderState: flatRenderState, renderEncoder: renderEncoder) { _, instanceCount in
                    renderEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instanceCount)
                }
            }
        }
    }

    /// The species' model, its level `level` or its last, at every tree of
    /// the items' `runs` that stand it. `willDraw` is handed each tile
    /// before its draw.
    private static func drawModels(items: [Item],
                                   runs: KeyPath<Item, [Run]>,
                                   species: Species,
                                   level: Int,
                                   overhead: Float,
                                   flatRenderState: FlatRenderState,
                                   renderEncoder: MTLRenderCommandEncoder,
                                   willDraw: (Tile) -> Void) {
        let mesh = species.mesh
        let levelOfDetail = mesh.contents.levels[min(max(level, 0), mesh.contents.levels.count - 1)]
        renderEncoder.setVertexBuffer(mesh.buffer, offset: levelOfDetail.vertexOffset, index: 0)
        forEachTile(items: items, runs: runs, species: species, overhead: overhead, flatRenderState: flatRenderState, renderEncoder: renderEncoder) { tile, instanceCount in
            willDraw(tile)
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: levelOfDetail.indexCount,
                                                indexType: .uint16,
                                                indexBuffer: mesh.buffer,
                                                indexBufferOffset: levelOfDetail.indexOffset,
                                                instanceCount: instanceCount)
        }
    }

    /// Binds each item's tile that stands the species (its matrix and its
    /// share of the trees at vertex buffer 3) and, for each of its `runs`,
    /// the trees of the run at vertex buffer 4, and hands the tile to `draw`
    /// with the run's count.
    private static func forEachTile(items: [Item],
                                    runs: KeyPath<Item, [Run]>,
                                    species: Species,
                                    overhead: Float = 0,
                                    flatRenderState: FlatRenderState,
                                    renderEncoder: MTLRenderCommandEncoder,
                                    _ draw: (Tile, Int) -> Void) {
        for item in items where item[keyPath: runs].isEmpty == false {
            guard let stand = item.stands.first(where: { $0.kind == species.kind }) else { continue }
            let metalTile = item.placement.metalTile
            let tile = metalTile.tile
            let placeIn = item.placement.placeIn
            let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                             y: tile.y,
                                                                             z: tile.z,
                                                                             worldWrap: placeIn.worldWrap,
                                                                             flatRenderPan: flatRenderState.pan,
                                                                             renderMapSize: flatRenderState.renderMapSize)
            let scale = originAndSize.z / Float(TileCoordinateSpace.tileExtent)
            var tileUniform = TreeTileUniform(
                modelMatrix: Matrix.translationMatrix(x: originAndSize.x, y: originAndSize.y, z: 0)
                    * Matrix.scaleMatrix(sx: scale, sy: scale, sz: scale),
                heightScale: item.riseScale / species.mesh.contents.heightMetres,
                share: stand.share)
            tileUniform.overhead = overhead
            tileUniform.infillReduction = item.infillReduction
            renderEncoder.setVertexBytes(&tileUniform, length: MemoryLayout<TreeTileUniform>.stride, index: 3)
            for run in item[keyPath: runs] {
                renderEncoder.setVertexBuffer(run.buffer, offset: run.offset, index: 4)
                draw(tile, run.count)
            }
        }
    }
}

/// Mirror of `TreeTile` in Trees.metal (vertex buffer 3): the tile's
/// matrix, what a unit of a tree's height is in the model's metres, times
/// the tile's rise, and which of its trees the draw takes.
struct TreeTileUniform {
    var modelMatrix: matrix_float4x4
    var heightScale: Float
    var share: UInt32
    /// How far to blend the model and its sprite into a vertical view.
    var overhead: Float = 0
    /// How much smaller the trees the tile adds to its parent's stand.
    var infillReduction: Float = 0

    init(modelMatrix: matrix_float4x4, heightScale: Float, share: TreeShare) {
        self.modelMatrix = modelMatrix
        self.heightScale = heightScale
        self.share = share.rawValue
    }
}

/// Mirror of `TreeSprite` in Trees.metal (vertex buffer 8): the model's
/// size, in its metres, and the pictures there are of it.
struct TreeSpriteUniform {
    var shape: SIMD4<Float>
    var views: SIMD4<Float>

    init(impostor: TreeImpostor) {
        shape = SIMD4<Float>(impostor.radiusMetres, impostor.heightMetres, impostor.centreHeightMetres, 0)
        views = SIMD4<Float>(Float(TreeImpostor.elevationCount), Float(TreeImpostor.azimuthCount), 0, 0)
    }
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
