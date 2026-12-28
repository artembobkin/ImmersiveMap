// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Draws the trees of the flat map's woods and parks: the engine's tree
/// models (`TreeModelStore`), instanced over each tile's trees
/// (`TreeInstance`, placed by the parser), opaque into the world pass
/// with the buildings, the ones too low on the screen for their model to
/// show as sprites of four vertices (`TreeImpostor`, `TreeDetailSplit`,
/// `TreeSettings.spriteScreenHeight`). Which model a tile's trees are drawn
/// from follows the land it is in (`TreeZones`). The trees draw from the map's tiles
/// (`TreeCoveragePlanner`), off the ground the frame's buildings stand on
/// (`TreeBuildingClearance`), from the camera zoom the settings name (`TreeSettings.minimumZoom`), and rise
/// out of the ground with the buildings (`ExtrusionRise`). Below
/// `TreeSettings.fullDensityZoom` a tile draws a prefix of its trees,
/// which are sorted by priority, so the trees thin evenly with the
/// distance and a far zoom's trees are among a near zoom's. The trees
/// stand on the plane: at their zooms the ground relief is not drawn.
///
/// Their shadows are not the shadow map's: each tree lays a quad with the
/// picture of its kind's shadow, the model laid flat on the ground along the
/// sun's rays (`TreeImpostor.shadow`), into the ground shadow mask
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
    private var level = 0
    private let buildingClearance = TreeBuildingClearance()
    /// Which quarters of a tile's trees the camera may see.
    private let quarterCulling = TreeQuarterCulling()
    private let detailSplit = TreeDetailSplit()
    private let impostors = TreeImpostorStore()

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
        // The first finer tiles add the mapped trees and have a limit of
        // their own each: the trees their parent had not grow over the
        // style's zooms (`TreeSettings.infillGrowthZooms`).
        let infillZoom = TreeCoveragePlanner.coarsestZoom + 1
        let growth = settings.infillGrowthZooms
        let infillReduction = growth > 0 ? Float(min(max(1 - (zoom - Double(infillZoom)) / growth, 0), 1)) : 0

        let roofs = frameContext.state[BuildingFrameState.self].roofs
        // How many times its distance from the eye a tree's height must be
        // for the tree to stand `spriteScreenHeight` of the view's height
        // tall: the projection's vertical scale is the view's half height
        // at a distance of one.
        let projection = frameContext.cameraMatrices.projectionView * frameContext.cameraMatrices.view.inverse
        let verticalScale = abs(projection.columns.1.y)
        let detailRatio = verticalScale.isFinite && verticalScale > 0
            ? Float(max(settings.spriteScreenHeight, 0)) * 2 / verticalScale
            : 0
        let flatRenderState = frameContext.resolvedPresentation.flatRenderState
        let eye = frameContext.cameraEye
        let frustum = Frustum(pv: frameContext.cameraMatrices.projectionView)
        // How far a shadow lies from its tree, in heights of the tree.
        let shadowReach: Float = ShadowPassGateResolver.resolve(frameContext: frameContext).map { shadows in
            let sun = shadows.projectionDirection
            return simd_length(SIMD2<Float>(sun.x, sun.y)) / max(sun.z, 0.2)
        } ?? 0
        items.removeAll(keepingCapacity: true)
        for (index, placement) in placements.enumerated() {
            guard let key = drawnKeys[index] else { continue }
            let scale = rise.heightScale(of: key, time: time)
            guard scale > 0 else { continue }
            let tile = placement.metalTile.tile
            let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                             y: tile.y,
                                                                             z: tile.z,
                                                                             worldWrap: placement.placeIn.worldWrap,
                                                                             flatRenderPan: flatRenderState.pan,
                                                                             renderMapSize: flatRenderState.renderMapSize)
            let unit = originAndSize.z / Float(TileCoordinateSpace.tileExtent)
            // The quarters the camera may see: twice the tallest tree for a
            // stretched crown, and the room its shadow lies in.
            let ceiling = 2 * quarterCulling.tallestTree(of: placement.metalTile) * unit
            let quarters = TreeQuarterCulling.visibleQuarters(
                of: placement.quarters,
                byQuarters: placement.metalTile.tileBuffers.treeQuarterStarts.count == TileQuarters.count + 1,
                origin: SIMD2<Float>(originAndSize.x, originAndSize.y),
                size: originAndSize.z,
                ceiling: ceiling,
                margin: ceiling * (1 + shadowReach),
                frustum: frustum)
            guard quarters != 0 else { continue }
            guard let trees = buildingClearance.trees(of: placement.metalTile, off: roofs) else { continue }
            let ranges = TreeDrawer.Item.instanceRanges(count: trees.instances.count,
                                                        starts: trees.quarterStarts,
                                                        quarters: quarters,
                                                        share: share)
            guard ranges.isEmpty == false else { continue }
            // The eye in the tile's own space, where its trees are.
            let tileEye = SIMD3<Float>(eye.x - originAndSize.x, eye.y - originAndSize.y, eye.z) / unit
            let runs = detailSplit.runs(of: placement.metalTile,
                                        instances: trees.instances,
                                        ranges: ranges,
                                        eye: tileEye,
                                        ratio: detailRatio)
            items.append(TreeDrawer.Item(placement: placement,
                                         stands: zones?.stands(in: tile)
                                             ?? [TreeZones.Stand(kind: .broadleaf, share: .all)],
                                         models: runs.models, sprites: runs.sprites, riseScale: scale,
                                         infillReduction: tile.z == infillZoom ? infillReduction : 0))
        }
        frameContext.state[TreeFrameState.self].castsShadows = items.isEmpty == false
        frameContext.state[ExtrusionRiseFrameState.self].isRising = frameContext.state[ExtrusionRiseFrameState.self].isRising || rise.isAnimating
    }

    /// Whether two squares share ground: one of them holds the other, in
    /// the same world copy.
    private static func overlap(_ lhs: VisibleTile, _ rhs: VisibleTile) -> Bool {
        guard lhs.worldWrap == rhs.worldWrap else { return false }
        let (coarse, fine) = lhs.z <= rhs.z ? (lhs, rhs) : (rhs, lhs)
        return fine.tile.findParentTile(atZoom: coarse.z) == coarse.tile
    }

    /// The pictures the frame's trees draw by, ahead of its passes.
    func prepareGPU(frameContext: FrameContext) {
        guard frameContext.renderSurfaceMode == .flat,
              items.isEmpty == false,
              let commandBuffer = frameContext.commandBuffer else {
            return
        }
        impostors.prepare(meshes: modelStore.meshes,
                          // The silhouettes lie along the shadow map's own direction. The canopy keeps the sun.
                          lightDirection: ShadowPassGateResolver.resolve(frameContext: frameContext)?.projectionDirection
                              ?? frameContext.services.settings.scene.light.direction,
                          commandBuffer: commandBuffer,
                          pipeline: pipeline)
    }

    func frameCommitted() {
        impostors.frameCommitted()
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
            meshes[kind].map { mesh in
                let impostor = impostors.impostor(of: kind)
                return TreeDrawer.Species(kind: kind, mesh: mesh, palette: palettes[kind.rawValue],
                                          impostor: impostor?.mesh === mesh ? impostor : nil)
            }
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
                            flatRenderState: frameContext.resolvedPresentation.flatRenderState,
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
                                   flatRenderState: frameContext.resolvedPresentation.flatRenderState,
                                   lightDirection: shadowState.projectionDirection,
                                   pipeline: pipeline,
                                   depthDisabledState: depthDisabledState)
        default:
            return
        }
    }

}
