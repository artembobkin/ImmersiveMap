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
/// A change of the casters alone may wait a frame: while the buildings rise
/// or tiles land, the two windows take turns (`deferrableSlot`), so such a
/// frame pays for one caster pass, not two.
final class ShadowMapReuseController {
    /// Grow the width by 10% before √2 quantization. That gives the
    /// camera at least 5% of the width to travel in either direction.
    static let radiusMargin: Float = 1.1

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
        let moving: Bool
        /// The mountains the window holds (`GroundReliefFrame.shadowSignature`).
        let terrain: GroundReliefFrame.ShadowSignature?
    }

    private var footprints: [ShadowCascadeSlot: ShadowFootprints] = [:]
    private var fits: [ShadowCascadeSlot: ShadowAnchoredFit] = [:]
    private var fitGenerations: [ShadowCascadeSlot: UInt64] = [:]
    private var rendered: [ShadowCascadeSlot: RenderedWindow] = [:]
    /// The windows whose render the last frame put off: they render on
    /// this one if they still differ.
    private var casterRenderDeferred: Set<ShadowCascadeSlot> = []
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
                           zoom: Double,
                           scene: ImmersiveMapSettings.SceneSettings) -> ShadowFrameState? {
        guard var inputs = ShadowFrameStateResolver.resolveInputs(renderSurfaceMode: renderSurfaceMode,
                                                                  projectionView: projectionView,
                                                                  cameraEye: cameraEye,
                                                                  centerWorldMercator: centerWorldMercator,
                                                                  flatRenderPan: flatRenderPan,
                                                                  renderMapSize: renderMapSize,
                                                                  groundHeights: groundHeights,
                                                                  zoom: zoom,
                                                                  scene: scene) else {
            return nil
        }
        for slot in ShadowCascadeSlot.allCases {
            // A window the frame has not got keeps no fit: when it is back
            // it is fitted afresh and its pass runs.
            guard inputs.cascade(slot) != nil else {
                fits[slot] = nil
                casterRenderDeferred.remove(slot)
                continue
            }
            // Looking down, both windows can cover the same street.
            // If the sharp one covers all far receivers
            // and caster heights, use that one slice up to the far fade.
            // A wider view gets its own far fit again before it is read.
            if slot == .far, groundHeights == nil, let far = inputs.far, let near = fits[.near],
               ShadowFrameStateResolver.fitCovers(fit: near, inputs: inputs, slot: .far,
                                                   radiusMargin: Self.radiusMargin) {
                inputs.near = far
                inputs.far = nil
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
        let buildings = frameContext.state[BuildingFrameState.self]
        let scene = frameContext.state[SceneModelFrameState.self]
        let casters = Self.casterKeys(standingPlacements: buildings.standingPlacements,
                                      riseSteps: buildings.standingRiseSteps)
        let models = Set(scene.staticShadowCasters.keys)
        let rendering = slots.filter { slot in
            let previous = rendered[slot]
            guard planShadowRender(casterKeys: casters,
                                   hasModelCasters: scene.hasMovingShadowCasters,
                                   staticModelCasters: models,
                                   drawnModelIDs: scene.drawnModelIDs,
                                   terrain: frameContext.services.groundRelief?.shadowSignature,
                                   texture: texture,
                                   slot: slot,
                                   mayDeferCasterChange: slot == deferrable) else { return false }

            // Only a frame that will actually update this slice may advance
            // its snapshot. A deferred slice still holds its old casters.
            let old = footprints[slot]
            let current = ShadowFootprints.resolve(frameContext: frameContext, slot: slot)
            footprints[slot] = current
            guard let old, let current, let previous, let window = rendered[slot],
                  previous.fitGeneration == window.fitGeneration,
                  previous.textureIdentity == window.textureIdentity else { return true }
            switch current.change(from: old, side: texture.width) {
            case .unchanged:
                return false
            case .full:
                return true
            case .region(let region):
                frameContext.state[ShadowRenderFrameState.self].regions[slot] = region
                return true
            }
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
                                    moving: hasModelCasters,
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
        let needsRender = hasModelCasters || previous != window
        guard needsRender else {
            casterRenderDeferred.remove(slot)
            return false
        }
        // The casters alone changed: the window may wait its turn. A
        // change of the mountains, the fit or the texture renders at once.
        if mayDeferCasterChange,
           hasModelCasters == false,
           let previous, !previous.moving,
           previous.fitGeneration == window.fitGeneration,
           previous.textureIdentity == window.textureIdentity,
           previous.terrain == window.terrain,
           casterRenderDeferred.contains(slot) == false {
            casterRenderDeferred.insert(slot)
            return false
        }
        casterRenderDeferred.remove(slot)
        rendered[slot] = window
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
            keys.insert(casterKey(placement, riseStep: index < riseSteps.count ? riseSteps[index] : 1))
        }
        return keys
    }

    static func casterKey(_ placement: BuildingPlacement, riseStep: Float) -> CasterKey {
        CasterKey(tile: ObjectIdentifier(placement.buildingTile),
                  placeIn: placement.placeIn.tile,
                  worldWrap: placement.placeIn.worldWrap,
                  quarters: placement.quarters,
                  riseStep: riseStep)
    }

    /// An encoder failure leaves the old depth in place. Never patch a
    /// slice again until it has had one complete successful render.
    func invalidate(_ slot: ShadowCascadeSlot) {
        rendered[slot] = nil
        footprints[slot] = nil
    }
}

/// What the shadow map's planning tells the frame (`FrameStateBoard`), set
/// at pass planning by `ShadowMapReuseController.planShadowRenders`.
struct ShadowRenderFrameState: FrameState {
    /// Whether a window put its render off to the next frame: the frames
    /// keep coming until it is drawn.
    var isRenderDeferred = false
    /// A missing entry is a regular full-slice clear.
    var regions: [ShadowCascadeSlot: ShadowRegion] = [:]
}
