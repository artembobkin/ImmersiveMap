// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Draws the trees of the flat map's woods and parks: the engine's tree
/// models (`TreeModelStore`), instanced over each tile's trees
/// (`TreeInstance`, placed by the parser), opaque into the world pass
/// with the buildings. Which model a tile's trees are drawn from follows the
/// land it is in (`TreeZones`). The trees draw from the map's tiles
/// (`TreeCoveragePlanner`), off the ground the frame's buildings stand on
/// (`TreeBuildingClearance`), from the camera zoom the settings name (`TreeSettings.minimumZoom`), and rise
/// out of the ground with the buildings (`ExtrusionRise`). Below
/// `TreeSettings.fullDensityZoom` a tile draws a prefix of its trees,
/// which are sorted by priority, so the trees thin evenly with the
/// distance and a far zoom's trees are among a near zoom's. The trees
/// stand on the plane: at their zooms the ground relief is not drawn.
///
/// Their shadows are not the shadow map's: each tree's model is laid flat on
/// the ground along the sun's rays and drawn into the ground shadow mask
/// (Trees.metal), which the ground and the roads read, with the shadow map's
/// strength and fade, and not at all while the shadows are off. Runs after
/// `GroundShadowMaskRenderSubsystem`, which fills the mask first.
final class TreeRenderSubsystem: RenderSubsystem {
    let name: String = "Trees"

    private let modelStore: TreeModelStore
    private let zones: TreeZones?
    private let pipeline: TreePipeline
    /// World-pass trees: scene depth plus the tile-priority stencil test,
    /// raising the surface mask bit where a tree stands, as a building.
    private let stencilTestState: MTLDepthStencilState
    private let depthDisabledState: MTLDepthStencilState
    private var settings: ImmersiveMapSettings.TreeSettings
    private var riseSeconds: TimeInterval
    private var rise = ExtrusionRise<VisibleTile>()
    private var items: [TreeDrawer.Item] = []
    private var visible: [TreeInstance] = []
    private let instances: FrameSlottedDynamicMetalBuffer<TreeInstance>
    private var level = 0
    private let buildingClearance = TreeBuildingClearance()

    init(modelStore: TreeModelStore,
         pipeline: TreePipeline,
         stencilTestState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         settings: ImmersiveMapSettings.TreeSettings,
         riseSeconds: TimeInterval) {
        self.modelStore = modelStore
        zones = TreeZones.bundled()
        assert(zones != nil, "The tree zones are missing from the package resources")
        self.pipeline = pipeline
        instances = FrameSlottedDynamicMetalBuffer(metalDevice: pipeline.pipelineState.device,
                                                   slotsCount: InFlightFramePool.inFlightFramesCount,
                                                   options: .storageModeShared)
        self.stencilTestState = stencilTestState
        self.depthDisabledState = depthDisabledState
        self.settings = settings
        self.riseSeconds = riseSeconds
    }

    func update(frameContext: FrameContext) {
        // The frame's settings: a change applies to the open map.
        settings = frameContext.services.settings.scene.trees
        riseSeconds = frameContext.services.settings.scene.extrusion.riseSeconds
        let zoom = frameContext.planningZoom
        let isRaised = settings.isEnabled
            && frameContext.renderSurfaceMode == .flat
            && zoom >= settings.minimumZoom
        let placements = frameContext.state[TilePlacementState.self].treePlaceTilesContext.tilePlacements
        let drawnKeys: [VisibleTile?] = placements.map { placement in
            guard isRaised, placement.metalTile.tileBuffers.treesCount > 0 else { return nil }
            return placement.placeIn
        }
        let time = frameContext.time
        rise.advance(keys: drawnKeys.compactMap { $0 },
                     time: time,
                     seconds: riseSeconds,
                     overlaps: Self.overlap)
        // The share of a tile's trees drawn at this zoom: all from the
        // full-density zoom, halving with every zoom below it.
        let share = Float(min(1, pow(2.0, zoom - settings.fullDensityZoom)))
        level = zoom >= settings.nearDetailZoom ? 0 : 1

        let roofs = frameContext.state[BuildingFrameState.self].roofs
        let meshes = modelStore.meshes
        let flat = frameContext.resolvedPresentation.flatRenderState
        let projection = frameContext.cameraUniform.matrix
        let light = frameContext.services.settings.scene.light.direction
        items.removeAll(keepingCapacity: true)
        visible.removeAll(keepingCapacity: true)
        for (index, placement) in placements.enumerated() {
            guard let key = drawnKeys[index] else { continue }
            let scale = rise.heightScale(of: key, time: time)
            guard scale > 0 else { continue }
            guard let trees = buildingClearance.trees(of: placement.metalTile, off: roofs) else { continue }
            let ranges = TreeDrawer.Item.instanceRanges(count: trees.instances.count,
                                                        starts: trees.quarterStarts,
                                                        quarters: placement.quarters,
                                                        share: share)
            guard !ranges.isEmpty else { continue }
            let tile = placement.metalTile.tile
            let square = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x, y: tile.y, z: tile.z,
                                                                       worldWrap: key.worldWrap,
                                                                       flatRenderPan: flat.pan,
                                                                       renderMapSize: flat.renderMapSize)
            let unit = square.z / TileCoordinateSpace.tileExtent
            let matrix = Matrix.translationMatrix(x: square.x, y: square.y, z: 0)
                * Matrix.scaleMatrix(sx: unit, sy: unit, sz: unit)
            let view = TreeVisibility(projection: projection * matrix, lightDirection: light)
            let bytes = trees.instances.buffer.contents() + trees.instances.offset
            let source = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: TreeInstance.self),
                                             count: trees.instances.count)
            let stands = zones?.stands(in: tile) ?? [TreeZones.Stand(kind: .broadleaf, share: .all)]
            for stand in stands {
                guard let mesh = meshes[stand.kind] else { continue }
                let range = view.append(source, ranges: ranges, share: stand.share,
                                        reach: mesh.reach * scale, into: &visible)
                guard !range.isEmpty else { continue }
                let uniform = TreeTileUniform(modelMatrix: matrix, heightScale: scale / mesh.contents.heightMetres)
                items.append(TreeDrawer.Item(tile: tile, kind: stand.kind, uniform: uniform, instances: range))
            }
        }
        frameContext.state[ExtrusionRiseFrameState.self].isRising = frameContext.state[ExtrusionRiseFrameState.self].isRising || rise.isAnimating
    }

    /// Whether two squares share ground: one of them holds the other, in
    /// the same world copy.
    private static func overlap(_ lhs: VisibleTile, _ rhs: VisibleTile) -> Bool {
        guard lhs.worldWrap == rhs.worldWrap else { return false }
        let (coarse, fine) = lhs.z <= rhs.z ? (lhs, rhs) : (rhs, lhs)
        return fine.tile.findParentTile(atZoom: coarse.z) == coarse.tile
    }

    func prepareGPU(frameContext: FrameContext) {
        guard !visible.isEmpty else { return }
        let buffer = instances.ensureCapacity(slot: frameContext.frameSlotIndex, count: visible.count)
        visible.withUnsafeBytes { bytes in
            buffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
        }
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard frameContext.renderSurfaceMode == .flat,
              items.isEmpty == false else {
            return
        }
        let lightDirection = frameContext.services.settings.scene.light.direction
        // The models that have landed, each in its colours
        // (`ImmersiveMapTreePalette`), the settings' style's, read every frame.
        let meshes = modelStore.meshes
        let palettes = frameContext.services.settings.mapStyle.frameLook.treePalettes
        let species = ImmersiveMapTreeKind.allCases.compactMap { kind in
            meshes[kind].map { TreeDrawer.Species(kind: kind, mesh: $0, palette: palettes[kind.rawValue]) }
        }
        switch layer {
        case .buildingExtrusion:
            GroundFogUniform.bind(GroundFogUniform.resolveForBuildings(frameContext: frameContext), encoder: encoder)
            TreeDrawer.draw(renderEncoder: encoder,
                            cameraUniform: frameContext.cameraUniform,
                            items: items,
                            species: species,
                            level: level,
                            zoom: frameContext.planningZoom,
                            instances: instances.buffer(for: frameContext.frameSlotIndex),
                            lightDirection: lightDirection,
                            pipeline: pipeline,
                            stencilTestState: stencilTestState,
                            depthDisabledState: depthDisabledState)
        case .groundShadowMask:
            guard let shadowState = ShadowPassGateResolver.resolve(frameContext: frameContext) else { return }
            TreeDrawer.drawShadows(renderEncoder: encoder,
                                   cameraUniform: frameContext.cameraUniform,
                                   shadowUniform: shadowState.shadowUniform,
                                   items: items,
                                   species: species,
                                   level: level,
                                   zoom: frameContext.planningZoom,
                                   instances: instances.buffer(for: frameContext.frameSlotIndex),
                                   lightDirection: lightDirection,
                                   pipeline: pipeline,
                                   depthDisabledState: depthDisabledState)
        default:
            return
        }
    }

}
