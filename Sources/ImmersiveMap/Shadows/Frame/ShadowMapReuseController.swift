// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Keeps the rendered shadow map alive across frames. The sun is static and
/// the buildings do not move, so a rendered window only goes stale when the
/// camera leaves its fitted window, the light or resolution changes, the
/// set of tiles with buildings changes, the buildings left out for models
/// or the models of the model tiles change, a rising caster reaches its
/// next step (`riseSteps`), the terrain under the mountains changes, or
/// scene models (which animate) cast.
/// Everything else is the common case: the receivers keep sampling the map
/// rendered some frames ago, through matrices re-materialized for the
/// current pan, and the caster pass simply does not run.
///
/// Each window of the map (`ShadowCascadeSlot`) is fitted and recorded on
/// its own: the near window follows the camera closely and refits often,
/// the far one is wide and seldom does, and a refit of the near window
/// does not redraw the far one, whose casters are the many tiles of the
/// relief.
///
/// A fit is computed with an inflated receiver footprint (`radiusMargin`),
/// so the camera can travel and turn inside the rendered window for a while
/// before a refit; the fitted centre snaps to whole texels in pan-anchored
/// space, so a refit moves the window by whole texels and shadow edges do not
/// crawl. The window follows the view, so turning the camera spends that
/// slack faster than panning does: a refit is a re-render of the caster pass.
///
/// The far window leaves out the casters whose whole shadow falls where the
/// receivers read the near window alone (`farCasterHoleShare`), and goes
/// stale when the camera's near disc no longer holds that hole.
///
/// A change of the casters alone may wait a frame: while the buildings rise
/// or tiles land, the two windows take turns (`deferrableSlot`), so such a
/// frame pays for one caster pass, not two.
final class ShadowMapReuseController {
    /// Footprint inflation of the fit, about the camera. The slack is travel
    /// budget: ~10% before the window needs a refit. The price is up to 10%
    /// coarser texels than a frame-exact fit, on top of the √2 quantization
    /// the fit always had.
    static let radiusMargin: Float = 1.1

    /// The far window's caster hole (`ShadowCasterHole`) as a share of the
    /// radius where the receivers start reading the far window (the near
    /// window's fade start), less the longest shadow a caster of
    /// `ShadowSettings.maxCasterHeightMeters` throws. The rest of the radius
    /// is the slack the camera spends before the far window is drawn again:
    /// about half a zoom level in, or 30% of the radius of travel. Not a
    /// setting: it changes which casters are drawn and never the picture.
    static let farCasterHoleShare: Float = 0.7

    /// The steps a caster rising out of the ground (`ExtrusionRise`) casts
    /// in: the casters are keyed and drawn at their rise floored to a sixth
    /// (`riseStep`), so the windows are drawn again six times over a tile's
    /// rise, not every frame of it. Not a setting: it trades caster passes
    /// against how smoothly a shadow grows over a fraction of a second,
    /// which is no look a map's author chooses.
    static let riseSteps: Float = 6

    /// The step of its rise a caster casts at (`riseSteps`): 0 below the
    /// first step, then whole sixths up to 1 at full height.
    static func riseStep(_ heightScale: Float) -> Float {
        (min(max(heightScale, 0), 1) * riseSteps).rounded(.down) / riseSteps
    }

    /// One caster's identity in the rendered map: the parsed tile object
    /// (re-parsing the same coordinates makes a new object, which correctly
    /// reads as a new caster), the slot it draws in (a parent clipped to a
    /// slot casts from that slot only), the world-wrap copy and the step
    /// of its rise it casts at.
    struct CasterKey: Hashable {
        let tile: ObjectIdentifier
        let placeIn: Tile
        let worldWrap: Int8
        /// The quarters the tile casts from (`BuildingPlacement.quarters`): a
        /// quarter handed to its child changes the casters.
        var quarters: UInt8 = TileQuarters.all
        /// The step of its rise the tile casts at (`riseStep`), 1 at full
        /// height: a step up changes the casters.
        var riseStep: Float = 1
    }

    /// What a rendered window holds, compared against the frame to decide
    /// whether its pass runs again.
    private struct RenderedWindow: Equatable {
        let fitGeneration: UInt64
        let textureIdentity: ObjectIdentifier
        let casterKeys: Set<CasterKey>
        let staticModelCasters: Set<StaticModelCasterKey>
        let drawnModelIDs: Set<String>
        /// The mountains the window holds (`GroundReliefFrame.shadowSignature`).
        let terrain: GroundReliefFrame.ShadowSignature?
    }

    private var fits: [ShadowCascadeSlot: ShadowAnchoredFit] = [:]
    private var fitGenerations: [ShadowCascadeSlot: UInt64] = [:]
    private var rendered: [ShadowCascadeSlot: RenderedWindow] = [:]
    /// The windows whose render the last frame put off: they render on
    /// this one if they still differ.
    private var casterRenderDeferred: Set<ShadowCascadeSlot> = []
    /// The frame's inputs, from `resolveFrameState`, and the size of the
    /// flat world they are in: the far window's hole is measured on them.
    private var inputs: ShadowFrameStateResolver.FitInputs?
    private var renderMapSize = 0.0
    /// The hole the far window's slice was drawn without, in the
    /// coordinates that move with the map, nil for one drawn whole.
    private var renderedHole: AnchoredHole?
    /// What the ground shade's heights were last drawn of.
    private var renderedGroundShade: RenderedGroundShade?
    /// Flips every frame that plans the windows: whose turn it is to wait.
    private var parity = false

    /// The per-frame shadow state: every window's cached fit
    /// re-materialized under the current pan when it still covers the
    /// frame, a fresh (margined) fit otherwise. Same inputs contract as
    /// `ShadowFrameStateResolver.resolve`.
    func resolveFrameState(renderSurfaceMode: ViewMode,
                           projectionView: matrix_float4x4,
                           cameraEye: SIMD3<Float>,
                           centerWorldMercator: SIMD2<Double>,
                           flatRenderPan: SIMD2<Double>,
                           renderMapSize: Double,
                           groundHeights: ClosedRange<Float>? = nil,
                           drawableLongEdge: Int? = nil,
                           zoom: Double,
                           scene: ImmersiveMapSettings.SceneSettings) -> ShadowFrameState? {
        self.inputs = nil
        guard let inputs = ShadowFrameStateResolver.resolveInputs(renderSurfaceMode: renderSurfaceMode,
                                                                  projectionView: projectionView,
                                                                  cameraEye: cameraEye,
                                                                  centerWorldMercator: centerWorldMercator,
                                                                  flatRenderPan: flatRenderPan,
                                                                  renderMapSize: renderMapSize,
                                                                  groundHeights: groundHeights,
                                                                  drawableLongEdge: drawableLongEdge,
                                                                  zoom: zoom,
                                                                  scene: scene) else {
            return nil
        }
        self.inputs = inputs
        self.renderMapSize = renderMapSize
        for slot in ShadowCascadeSlot.allCases {
            // A window the frame has not got keeps no fit: when it is back
            // it is fitted afresh and its pass runs.
            guard inputs.cascade(slot) != nil else {
                fits[slot] = nil
                casterRenderDeferred.remove(slot)
                continue
            }
            if let fit = fits[slot], ShadowFrameStateResolver.fitCovers(fit: fit,
                                                                        inputs: inputs,
                                                                        slot: slot,
                                                                        radiusMargin: Self.radiusMargin) {
                continue
            }
            guard let freshFit = ShadowFrameStateResolver.resolveAnchoredFit(inputs: inputs,
                                                                             slot: slot,
                                                                             radiusMargin: Self.radiusMargin) else {
                fits[slot] = nil
                if slot == .near { return nil }
                continue
            }
            fits[slot] = freshFit
            fitGenerations[slot, default: 0] &+= 1
        }
        return ShadowFrameStateResolver.materialize(fits: fits, inputs: inputs)
    }

    /// The windows whose caster pass runs this frame, of `slots` (the
    /// frame's windows, `ShadowFrameState.slots`), each render recorded so
    /// the next frames can reuse it. A window put off for its turn
    /// (`deferrableSlot`) raises `ShadowRenderFrameState.isRenderDeferred`,
    /// so the next frame comes to draw it.
    func planShadowRenders(frameContext: FrameContext,
                           texture: MTLTexture,
                           slots: [ShadowCascadeSlot]) -> [ShadowCascadeSlot] {
        let deferrable = deferrableSlot(slots: slots)
        let rendering = slots.filter { slot in
            planShadowRender(frameContext: frameContext,
                             texture: texture,
                             slot: slot,
                             mayDeferCasterChange: slot == deferrable)
        }
        frameContext.state[ShadowRenderFrameState.self].isRenderDeferred = casterRenderDeferred.isEmpty == false
        return rendering
    }

    /// The window that may put a change of its casters off to the next
    /// frame (`planShadowRender`'s `mayDeferCasterChange`), called once a
    /// frame: the near one and the far one by turns, nil while the frame
    /// has the near window alone, which then never waits.
    func deferrableSlot(slots: [ShadowCascadeSlot]) -> ShadowCascadeSlot? {
        parity.toggle()
        guard slots.contains(.far) else { return nil }
        return parity ? .near : .far
    }

    /// The single render-or-reuse decision for one window, made once per
    /// frame at pass planning. Returns true when the window's caster pass
    /// must run this frame, and then also records the render, so the next
    /// frames can reuse it.
    func planShadowRender(frameContext: FrameContext,
                          texture: MTLTexture,
                          slot: ShadowCascadeSlot,
                          mayDeferCasterChange: Bool = false) -> Bool {
        let sceneModelState = frameContext.state[SceneModelFrameState.self]
        let buildings = frameContext.state[BuildingFrameState.self]
        return planShadowRender(casterKeys: Self.casterKeys(standingPlacements: buildings.standingPlacements,
                                                            riseSteps: buildings.standingRiseSteps),
                                hasModelCasters: sceneModelState.hasMovingShadowCasters,
                                staticModelCasters: sceneModelState.staticShadowCasters,
                                // A building casts whole, by its far faces
                                // for the model that stands in for it, or
                                // not at all for a model the app has hidden.
                                drawnModelIDs: Self.casterModelIDs(drawn: sceneModelState.drawnModelIDs,
                                                                   hidden: sceneModelState.hiddenDrawnModelIDs),
                                terrain: frameContext.services.groundRelief?.shadowSignature,
                                texture: texture,
                                slot: slot,
                                mayDeferCasterChange: mayDeferCasterChange)
    }

    /// A caster hole that outlives its frame: its centre less the pan.
    private struct AnchoredHole {
        let center: SIMD2<Double>
        let radius: Float
        let maxCasterHeight: Float
        let renderMapSize: Double
    }

    /// The hole of a window whose pass runs this frame, in the frame's flat
    /// world, nil for a window that draws every caster.
    func casterHole(for slot: ShadowCascadeSlot) -> ShadowCasterHole? {
        guard slot == .far, let hole = renderedHole, let inputs else { return nil }
        let center = hole.center + SIMD2<Double>(inputs.panShift.x, inputs.panShift.y)
        return ShadowCasterHole(center: SIMD2<Float>(center), radius: hole.radius, maxCasterHeight: hole.maxCasterHeight)
    }

    /// Where the camera stands over the ground, in the coordinates that move
    /// with the map.
    private static func anchoredCamera(_ inputs: ShadowFrameStateResolver.FitInputs) -> SIMD2<Double> {
        SIMD2<Double>(Double(inputs.cameraEye.x) - inputs.panShift.x, Double(inputs.cameraEye.y) - inputs.panShift.y)
    }

    /// The far window's hole for this frame: a disc about the camera's
    /// ground point (`farCasterHoleShare`). Nil without a far window, or
    /// when nothing is left of the disc.
    private func farCasterHole() -> AnchoredHole? {
        guard let inputs, let far = inputs.far else { return nil }
        let light = inputs.lightDirection
        let longestShadow = far.spec.maxCasterHeight * simd_length(SIMD2<Float>(light.x, light.y)) / light.z
        let radius = ShadowFrameStateResolver.fadeDistances(farRadius: inputs.near.radius).start * Self.farCasterHoleShare
            - longestShadow
        guard radius > 0, radius.isFinite else { return nil }
        return AnchoredHole(center: Self.anchoredCamera(inputs),
                            radius: radius,
                            maxCasterHeight: far.spec.maxCasterHeight,
                            renderMapSize: renderMapSize)
    }

    /// Whether this frame's receivers read the near window alone over the
    /// whole of a hole.
    private func serves(_ hole: AnchoredHole) -> Bool {
        guard let inputs, hole.renderMapSize == renderMapSize else { return false }
        let nearOnly = ShadowFrameStateResolver.fadeDistances(farRadius: inputs.near.radius).start
        return simd_distance(Self.anchoredCamera(inputs), hole.center) + Double(hole.radius) <= Double(nearOnly)
    }

    /// What the ground shade's heights hold: the window they were drawn
    /// for, the texture, and the casters, the buildings and the model tiles.
    private struct RenderedGroundShade: Equatable {
        let window: GroundShadeWindow.Key
        let textureIdentity: ObjectIdentifier
        let casterKeys: Set<CasterKey>
        let staticModelCasters: Set<StaticModelCasterKey>
        let drawnModelIDs: Set<String>
    }

    /// Whether the ground shade's heights are drawn again this frame: only
    /// when the window moved, the texture is new, or a caster came, went or
    /// rose. A frame between reads the coverage made some frames ago.
    func planGroundShadeRender(frameContext: FrameContext,
                               window: GroundShadeWindow,
                               texture: MTLTexture) -> Bool {
        let sceneModelState = frameContext.state[SceneModelFrameState.self]
        let buildings = frameContext.state[BuildingFrameState.self]
        let wanted = RenderedGroundShade(window: window.key,
                                         textureIdentity: ObjectIdentifier(texture),
                                         casterKeys: Self.casterKeys(standingPlacements: buildings.standingPlacements,
                                                                     riseSteps: buildings.standingRiseSteps),
                                         staticModelCasters: sceneModelState.staticShadowCasters,
                                         drawnModelIDs: Self.casterModelIDs(drawn: sceneModelState.drawnModelIDs,
                                                                            hidden: sceneModelState.hiddenDrawnModelIDs))
        guard wanted != renderedGroundShade else { return false }
        renderedGroundShade = wanted
        return true
    }

    /// The heights are gone with their texture: the next ones are drawn anew.
    func forgetGroundShade() {
        renderedGroundShade = nil
    }

    /// Names how the buildings of the drawn models cast: the drawn models,
    /// and the ones of them the app has hidden under a mark of their own.
    static func casterModelIDs(drawn: Set<String>, hidden: Set<String>) -> Set<String> {
        hidden.isEmpty ? drawn : drawn.union(hidden.lazy.map { "hidden " + $0 })
    }

    /// `hasModelCasters` counts the models that can move. The models of the
    /// model tiles never do and come as `staticModelCasters`.
    /// `mayDeferCasterChange` lets a render whose only cause is the
    /// casters (the building tiles, their rise steps, the model tiles, the
    /// buildings left out for models) wait for the next frame: the window's
    /// fit and texture are the ones its slice was drawn with, so the slice
    /// stays right for every caster it holds, and a window never waits two
    /// frames running.
    func planShadowRender(casterKeys: Set<CasterKey>,
                          hasModelCasters: Bool,
                          staticModelCasters: Set<StaticModelCasterKey> = [],
                          drawnModelIDs: Set<String> = [],
                          terrain: GroundReliefFrame.ShadowSignature? = nil,
                          texture: MTLTexture,
                          slot: ShadowCascadeSlot = .near,
                          mayDeferCasterChange: Bool = false) -> Bool {
        let window = RenderedWindow(fitGeneration: fitGenerations[slot] ?? 0,
                                    textureIdentity: ObjectIdentifier(texture),
                                    casterKeys: casterKeys,
                                    staticModelCasters: staticModelCasters,
                                    drawnModelIDs: drawnModelIDs,
                                    terrain: terrain)
        let previous = rendered[slot]
        // Scene models animate and move: with model casters in the frame
        // the window is re-rendered every frame, exactly as before.
        // Otherwise any difference from the rendered window: a fresh fit, a
        // recreated (blank) texture, a model of a model tile arriving or
        // leaving, a building left out or brought back for one, a caster
        // rising a step out of the ground (`riseSteps`) or going when the
        // camera leaves its zoom, the mountains (a terrain tile arriving or
        // welded, the rise, the datum the ground is drawn from, which a pan
        // over the relief moves), and any change of the caster set: a
        // caster arriving is not in the rendered map, and a caster leaving
        // may leave its shadows on ground whose buildings are no longer
        // drawn (a cell handing over to a tile without buildings), so both
        // re-render.
        // A far slice drawn without the casters of a hole the receivers now
        // read the far window over is stale, whatever else stayed.
        let isHoleBroken = slot == .far && renderedHole.map { serves($0) == false } ?? false
        let needsRender = hasModelCasters || previous != window || isHoleBroken
        guard needsRender else {
            casterRenderDeferred.remove(slot)
            return false
        }
        // The casters alone changed: the window may wait its turn. A
        // change of the mountains, the fit or the texture renders at once,
        // and so does a hole that no longer serves.
        if mayDeferCasterChange,
           isHoleBroken == false,
           hasModelCasters == false,
           let previous,
           previous.fitGeneration == window.fitGeneration,
           previous.textureIdentity == window.textureIdentity,
           previous.terrain == window.terrain,
           casterRenderDeferred.contains(slot) == false {
            casterRenderDeferred.insert(slot)
            return false
        }
        casterRenderDeferred.remove(slot)
        rendered[slot] = window
        if slot == .far {
            renderedHole = farCasterHole()
        }
        return true
    }

    /// Every building caster the frame rasterizes: the placements whose
    /// buildings stand (`BuildingFrameState.standingPlacements`), each at the
    /// step of its rise in `riseSteps`, index-aligned with them (1, full
    /// height, past their end).
    /// The rendered map is reused only while this set is unchanged.
    static func casterKeys(standingPlacements: [BuildingPlacement], riseSteps: [Float] = []) -> Set<CasterKey> {
        var keys = Set<CasterKey>()
        for (index, placement) in standingPlacements.enumerated() {
            keys.insert(CasterKey(tile: ObjectIdentifier(placement.buildingTile),
                                  placeIn: placement.placeIn.tile,
                                  worldWrap: placement.placeIn.worldWrap,
                                  quarters: placement.quarters,
                                  riseStep: index < riseSteps.count ? riseSteps[index] : 1))
        }
        return keys
    }
}

/// What the shadow map's planning tells the frame (`FrameStateBoard`), set
/// at pass planning by `ShadowMapReuseController.planShadowRenders`.
struct ShadowRenderFrameState: FrameState {
    /// Whether a window put its render off to the next frame: the frames
    /// keep coming until it is drawn.
    var isRenderDeferred = false
}
