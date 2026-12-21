// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import simd
import XCTest

/// The shadow-map reuse contract: the sun is static and the buildings do not
/// move, so the rendered cascade atlas is re-rendered only when something it
/// depends on actually changed. The controller decides that from the fitted
/// windows (camera travel inside the margin reuses), the light, the map
/// resolution and texture identity, the caster tile set (a new tile
/// invalidates, a departed one does not), and the presence of animating
/// model casters.
final class ShadowMapReuseControllerTests: XCTestCase {
    private static let equatorCenter = SIMD2<Double>(0.5, 0.5)
    private static let renderMapSize = 2.0 * Double.pi * 0.14 * pow(2.0, 16)
    private static let basePan = SIMD2<Double>(0.312, -0.144)
    private static let baseEye = SIMD3<Float>(0.2, -0.35, 0.7)
    /// The zoom the curves are read at: past the strength's rise.
    private static let zoom = 16.0
    /// The default scene with the coverages pinned in metres to three and
    /// twelve camera distances of the base eye at the equator, the same at
    /// every zoom: the window's travel budgets here are stated in camera
    /// distances.
    private static var scene: ImmersiveMapSettings.SceneSettings {
        var scene = ImmersiveMapSettings.day.scene
        scene.shadows.nearCoverageMeters = coverage(cameraDistances: 3)
        scene.shadows.farCoverageMeters = coverage(cameraDistances: 12)
        return scene
    }

    /// A coverage of so many base-eye camera distances, in metres.
    private static func coverage(cameraDistances: Float) -> ImmersiveMapZoomCurve {
        let unitsPerMeter = ImmersiveMapProjection.worldUnitsPerMeter(latitudeRadians: 0, renderMapSize: renderMapSize)
        return ImmersiveMapZoomCurve(Float(Double(cameraDistances * simd_length(baseEye)) / unitsPerMeter))
    }

    private final class DummyCaster {}

    private func resolve(_ controller: ShadowMapReuseController,
                         eye: SIMD3<Float> = baseEye,
                         pan: SIMD2<Double> = basePan,
                         scene: ImmersiveMapSettings.SceneSettings = ShadowMapReuseControllerTests.scene) -> ShadowFrameState? {
        controller.resolveFrameState(renderSurfaceMode: .flat,
                                     projectionView: ShadowFrameStateResolverTests.makeProjectionView(eye: eye),
                                     cameraEye: eye,
                                     centerWorldMercator: Self.equatorCenter,
                                     flatRenderPan: pan,
                                     renderMapSize: Self.renderMapSize,
                                     zoom: Self.zoom,
                                     scene: scene)
    }

    private func makeTexture() throws -> MTLTexture {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth16Unorm,
                                                                  width: 4,
                                                                  height: 4,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func makeKeys(_ objects: [AnyObject]) -> Set<ShadowMapReuseController.CasterKey> {
        Set(objects.map { ShadowMapReuseController.CasterKey(tile: ObjectIdentifier($0), placeIn: Tile(x: 0, y: 0, z: 14), worldWrap: 0) })
    }

    func testHoldRendersOnceAndThenReuses() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let caster = DummyCaster()
        let keys = makeKeys([caster])

        let first = try XCTUnwrap(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))

        let second = try XCTUnwrap(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                       "Nothing changed: the rendered map must be reused")
        XCTAssertEqual(first.lightProjectionView, second.lightProjectionView,
                       "A static camera materializes an identical light matrix")
    }

    /// The mountains' map is drawn again when the terrain under it changes
    /// (a tile arriving or welded, the rise, the datum), and reused while it
    /// holds.
    func testTheTerrainChangingDrawsTheMapAgain() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let terrain = GroundReliefFrame.ShadowSignature(version: 1, strength: 1, worldUnitsPerMetre: 0.5, datumMetres: 1200)
        _ = try XCTUnwrap(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: [], hasModelCasters: false, terrain: terrain, texture: texture))
        _ = try XCTUnwrap(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: [], hasModelCasters: false, terrain: terrain, texture: texture),
                       "The same terrain reuses the map")
        let welded = GroundReliefFrame.ShadowSignature(version: 2, strength: 1, worldUnitsPerMetre: 0.5, datumMetres: 1200)
        XCTAssertTrue(controller.planShadowRender(casterKeys: [], hasModelCasters: false, terrain: welded, texture: texture))
        let panned = GroundReliefFrame.ShadowSignature(version: 2, strength: 1, worldUnitsPerMetre: 0.5, datumMetres: 1250)
        XCTAssertTrue(controller.planShadowRender(casterKeys: [], hasModelCasters: false, terrain: panned, texture: texture),
                      "A pan to another datum")
        XCTAssertTrue(controller.planShadowRender(casterKeys: [], hasModelCasters: false, terrain: nil, texture: texture),
                      "The mountains gone")
    }

    func testSmallPanReusesAndKeepsContentGlued() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])
        let pan2 = Self.basePan + SIMD2<Double>(3.7e-7, -2.2e-7)

        let state1 = try XCTUnwrap(resolve(controller, pan: Self.basePan))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        let state2 = try XCTUnwrap(resolve(controller, pan: pan2))
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                       "A pan inside the fitted margin must reuse the rendered map")

        // The same piece of map content must read back from the same texels
        // of the reused atlas: shift a probe by exactly the content shift
        // the pan produced and require identical UVs (not merely
        // whole-texel-aligned, as a refit would give).
        let halfMapSize = Self.renderMapSize * 0.5
        let contentShift = SIMD2<Double>((pan2.x - Self.basePan.x) * halfMapSize,
                                         -(pan2.y - Self.basePan.y) * halfMapSize)
        let probe = SIMD3<Float>(0.05, -0.1, 0)
        let shifted = SIMD3<Float>(probe.x + Float(contentShift.x),
                                   probe.y + Float(contentShift.y),
                                   probe.z)
        do {
            let uv1 = projectUV(state1.shadowUniform.near.worldToShadowTexture, probe)
            let uv2 = projectUV(state2.shadowUniform.near.worldToShadowTexture, shifted)
            XCTAssertEqual(uv1.x, uv2.x, accuracy: 1e-5)
            XCTAssertEqual(uv1.y, uv2.y, accuracy: 1e-5)
        }
    }

    /// With a steep view a fit about the eye could miss even its own
    /// footprint, or put the near plane exactly on its leading edge.
    func testSteepFitCoversItsOwnViewAndASmallPanInEveryDirection() throws {
        let (eye, scene) = twoWindowCamera()
        let radiusMargin = ShadowMapReuseController.radiusMargin
        for bearing in stride(from: Float(0), to: 2 * .pi, by: .pi / 4) {
            let camera = SIMD3(sin(bearing) * eye.y, cos(bearing) * eye.y, eye.z)
            func inputs(_ shift: SIMD2<Double>) throws -> ShadowFrameStateResolver.FitInputs {
                try XCTUnwrap(ShadowFrameStateResolver.resolveInputs(
                    renderSurfaceMode: .flat,
                    projectionView: ShadowFrameStateResolverTests.makeProjectionView(eye: camera),
                    cameraEye: camera,
                    centerWorldMercator: Self.equatorCenter,
                    flatRenderPan: Self.basePan + shift * (2 / Self.renderMapSize),
                    renderMapSize: Self.renderMapSize, zoom: Self.zoom, scene: scene))
            }
            let initial = try inputs(.zero)
            for slot in ShadowCascadeSlot.allCases {
                let fit = try XCTUnwrap(ShadowFrameStateResolver.resolveAnchoredFit(inputs: initial,
                                                                                    slot: slot,
                                                                                    radiusMargin: radiusMargin))
                let step = Double(fit.window.extent) * 0.02
                for offset in [SIMD2.zero, .init(step, 0), .init(-step, 0), .init(0, step), .init(0, -step)] {
                    XCTAssertTrue(ShadowFrameStateResolver.fitCovers(fit: fit, inputs: try inputs(offset),
                                                                      slot: slot, radiusMargin: radiusMargin),
                                  "Window \(slot) missed its view at \(bearing), shift \(offset)")
                }
            }
        }
    }

    func testPanBeyondTheMarginRefits() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller, pan: Self.basePan))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        // ~0.6 world units of travel against a ~0.08-unit margin budget.
        let farPan = Self.basePan + SIMD2<Double>(2e-5, 0)
        XCTAssertNotNil(resolve(controller, pan: farPan))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                      "Travel beyond the fitted margin must refit and re-render")
    }

    func testStrongZoomInRefitsForSharpness() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller, eye: Self.baseEye))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        // Halving the camera distance halves the needed windows: the cached
        // fit still contains them, but its texels are now twice too coarse.
        XCTAssertNotNil(resolve(controller, eye: Self.baseEye * 0.5))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                      "A large zoom-in must refit: the cached texels are visibly too coarse")
    }

    func testSlightZoomOutReuses() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller, eye: Self.baseEye))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        XCTAssertNotNil(resolve(controller, eye: Self.baseEye * 1.03))
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                       "A slight zoom-out stays inside the fitted margin")
    }

    func testLightChangeRefits() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        var scene = Self.scene
        scene.light.direction = simd_normalize(SIMD3<Float>(0.5, 0.2, 0.8))
        XCTAssertNotNil(resolve(controller, scene: scene))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                      "A different sun renders a different map")
    }

    func testCasterSetRules() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let stayingCaster = DummyCaster()
        let departingCaster = DummyCaster()
        let arrivingCaster = DummyCaster()

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([stayingCaster, departingCaster]),
                                                  hasModelCasters: false,
                                                  texture: texture))
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([stayingCaster]),
                                                  hasModelCasters: false,
                                                  texture: texture),
                      "A departed caster re-renders: its shadows may lie on ground whose buildings are gone")
        XCTAssertNotNil(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: makeKeys([stayingCaster]),
                                                   hasModelCasters: false,
                                                   texture: texture),
                       "The same set reuses")
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([stayingCaster, arrivingCaster]),
                                                  hasModelCasters: false,
                                                  texture: texture),
                      "A caster tile the map has never seen must be rendered in")
    }

    func testModelCastersAlwaysRender() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: true, texture: texture))
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: true, texture: texture),
                      "Scene models animate: their casters re-render every frame")
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture,
                                                  mayDeferCasterChange: true),
                      "Removing the last moving caster must clear its old depth immediately")
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
    }

    /// A building left out for a model, or brought back when the model
    /// goes, changes what the rendered map holds.
    func testAChangeOfTheHiddenBuildingsForcesRender() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        XCTAssertNotNil(resolve(controller))
        let drawn: Set<String> = ["42"]
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys,
                                                  hasModelCasters: false,
                                                  drawnModelIDs: drawn,
                                                  texture: texture),
                      "The hidden building's shadow is still in the map")
        XCTAssertNotNil(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys,
                                                   hasModelCasters: false,
                                                   drawnModelIDs: drawn,
                                                   texture: texture))
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture),
                      "The building is back and its shadow is not in the map")
    }

    /// The model tiles never move: the map is rendered again when one
    /// arrives or leaves, and reused in between.
    func testStaticModelCastersRenderOnlyWhenTheirSetChanges() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])
        let modelTile = DummyCaster()
        let otherModelTile = DummyCaster()
        let one: Set<StaticModelCasterKey> = [StaticModelCasterKey(tile: ObjectIdentifier(modelTile), worldWrap: 0)]
        let two = one.union([StaticModelCasterKey(tile: ObjectIdentifier(otherModelTile), worldWrap: 0)])

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false,
                                                  staticModelCasters: one, texture: texture))
        XCTAssertNotNil(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false,
                                                   staticModelCasters: one, texture: texture),
                       "A tile of models that do not move is in the map already")
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false,
                                                  staticModelCasters: two, texture: texture))
    }

    func testOneWindowKeepsTheFarFadeWhenTheNearFitAlreadyCoversEverything() throws {
        let controller = ShadowMapReuseController()
        let eye = SIMD3<Float>(0, 0, 0.7)
        let down = try XCTUnwrap(resolve(controller, eye: eye))
        XCTAssertEqual(down.slots, [.near])
        XCTAssertEqual(down.shadowUniform.near.fadeEndDistance, 12 * simd_length(Self.baseEye), accuracy: 0.001)
        let (tilted, scene) = twoWindowCamera()
        let wide = try XCTUnwrap(resolve(controller, eye: tilted, scene: scene))
        XCTAssertEqual(wide.slots, [.near, .far])
        XCTAssertEqual(wide.shadowUniform.far.fadeEndDistance, 4 * simd_length(Self.baseEye), accuracy: 0.001)
    }

    /// The windows are rendered on their own: a refit of the near window
    /// does not redraw the far one, and the far window is not rendered at
    /// all while the frame has not got it.
    func testTheWindowsRenderOnTheirOwn() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let keys = makeKeys([DummyCaster()])
        // A camera pitched well down the ground, so the visible ground runs
        // far: the near window a disc well inside it, the far one the
        // whole of it to four camera distances, many times as wide, so its
        // margin takes a travel the near one's cannot.
        let eye = SIMD3<Float>(0, -0.7, 0.4)
        var scene = Self.scene
        scene.shadows.nearCoverageMeters = Self.coverage(cameraDistances: 0.5)
        scene.shadows.farCoverageMeters = Self.coverage(cameraDistances: 4)

        let both = try XCTUnwrap(resolve(controller, eye: eye, scene: scene))
        XCTAssertEqual(both.slots, [.near, .far])
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture, slot: .near))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture, slot: .far))
        // The near coverage wound down to half (the panel's slider): the
        // near window's texels would be twice too coarse, so it refits for
        // sharpness, and the far window, asked for the same ground, is the
        // same fit and renders nothing.
        var tighter = scene
        tighter.shadows.nearCoverageMeters = Self.coverage(cameraDistances: 0.25)
        XCTAssertNotNil(resolve(controller, eye: eye, scene: tighter))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture, slot: .near),
                      "A window twice too coarse refits")
        XCTAssertFalse(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture, slot: .far),
                       "The far window is unchanged and still covers the frame")

        // Without a far window its slice is never planned, and when the far
        // coverage is back the window is fitted afresh and rendered.
        var nearOnly = scene
        nearOnly.shadows.farCoverageMeters = Self.coverage(cameraDistances: 0.5)
        XCTAssertEqual(try XCTUnwrap(resolve(controller, eye: eye, scene: nearOnly)).slots, [.near])
        XCTAssertEqual(try XCTUnwrap(resolve(controller, eye: eye, scene: scene)).slots, [.near, .far])
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture, slot: .far))
    }

    func testTextureIdentityChangeForcesRender() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let replacement = try makeTexture()
        let keys = makeKeys([DummyCaster()])

        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: texture))
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: keys, hasModelCasters: false, texture: replacement),
                      "A recreated (blank) atlas texture must be rendered before use")
    }

    /// A rise is cast in sixths: floored, 0 below the first and 1 only at
    /// full height.
    func testTheRiseIsCastInSteps() {
        XCTAssertEqual(ShadowMapReuseController.riseStep(0), 0)
        XCTAssertEqual(ShadowMapReuseController.riseStep(0.16), 0)
        XCTAssertEqual(ShadowMapReuseController.riseStep(0.5), 0.5)
        XCTAssertEqual(ShadowMapReuseController.riseStep(0.999), 5.0 / 6.0, accuracy: 1e-6)
        XCTAssertEqual(ShadowMapReuseController.riseStep(1), 1)
    }

    /// A tile rising out of the ground draws the map again only when its
    /// rise reaches the next step, not on every frame of it.
    func testARisingTileRendersOnlyWhenItsRiseCrossesAStep() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let tile = DummyCaster()
        let modelTile = DummyCaster()
        func keys(_ rise: Float) -> Set<ShadowMapReuseController.CasterKey> {
            [ShadowMapReuseController.CasterKey(tile: ObjectIdentifier(tile),
                                                placeIn: Tile(x: 0, y: 0, z: 14),
                                                worldWrap: 0,
                                                riseStep: ShadowMapReuseController.riseStep(rise))]
        }
        func models(_ rise: Float) -> Set<StaticModelCasterKey> {
            [StaticModelCasterKey(tile: ObjectIdentifier(modelTile),
                                  worldWrap: 0,
                                  riseStep: ShadowMapReuseController.riseStep(rise))]
        }
        let frames: [(rise: Float, renders: Bool)] = [
            (0.05, true), (0.12, false), (0.17, true), (0.25, false), (0.32, false),
            (0.34, true), (0.9, true), (0.97, false), (1, true), (1, false),
        ]
        for (index, frame) in frames.enumerated() {
            XCTAssertNotNil(resolve(controller))
            XCTAssertEqual(controller.planShadowRender(casterKeys: keys(frame.rise),
                                                       hasModelCasters: false,
                                                       staticModelCasters: models(frame.rise),
                                                       texture: texture),
                           frame.renders,
                           "Frame \(index) at rise \(frame.rise)")
        }
    }

    /// While the casters alone change every frame (a city rising), the two
    /// windows take turns: one renders and the other waits a frame, the
    /// waiting one alternates, and neither waits two frames running.
    func testACasterOnlyChangeIsDrawnByTheWindowsInTurn() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let (eye, scene) = twoWindowCamera()
        var casters: [AnyObject] = [DummyCaster()]

        let state = try XCTUnwrap(resolve(controller, eye: eye, scene: scene))
        XCTAssertEqual(state.slots, [.near, .far])
        var deferrable = controller.deferrableSlot(slots: state.slots)
        for slot in state.slots {
            XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys(casters), hasModelCasters: false,
                                                      texture: texture, slot: slot,
                                                      mayDeferCasterChange: slot == deferrable),
                          "A window never drawn cannot wait")
        }

        var lastWaiting: ShadowCascadeSlot?
        for frame in 1...6 {
            casters.append(DummyCaster())
            XCTAssertNotNil(resolve(controller, eye: eye, scene: scene))
            deferrable = controller.deferrableSlot(slots: state.slots)
            let rendering = state.slots.filter { slot in
                controller.planShadowRender(casterKeys: makeKeys(casters), hasModelCasters: false,
                                            texture: texture, slot: slot,
                                            mayDeferCasterChange: slot == deferrable)
            }
            XCTAssertEqual(rendering.count, 1, "Frame \(frame): one caster pass, not two")
            let waiting = try XCTUnwrap(state.slots.first { rendering.contains($0) == false })
            XCTAssertEqual(waiting, deferrable)
            XCTAssertNotEqual(waiting, lastWaiting, "Frame \(frame): the same window waited twice running")
            lastWaiting = waiting
        }
    }

    /// A window that waited renders on the next frame even when asked to
    /// wait again, and a window whose casters came back as they were
    /// renders nothing.
    func testAWindowNeverWaitsTwiceRunning() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let staying = DummyCaster()
        let landed = DummyCaster()
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying]), hasModelCasters: false, texture: texture))

        XCTAssertNotNil(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: makeKeys([staying, landed]), hasModelCasters: false,
                                                   texture: texture, mayDeferCasterChange: true),
                       "A change of the casters alone may wait a frame")
        XCTAssertNotNil(resolve(controller))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying, landed]), hasModelCasters: false,
                                                  texture: texture, mayDeferCasterChange: true),
                      "A window that waited renders on the next frame")

        XCTAssertNotNil(resolve(controller))
        let arriving = DummyCaster()
        XCTAssertFalse(controller.planShadowRender(casterKeys: makeKeys([staying, landed, arriving]), hasModelCasters: false,
                                                   texture: texture, mayDeferCasterChange: true))
        XCTAssertNotNil(resolve(controller))
        XCTAssertFalse(controller.planShadowRender(casterKeys: makeKeys([staying, landed]), hasModelCasters: false,
                                                   texture: texture, mayDeferCasterChange: true),
                       "The casters are back as the slice holds them")
    }

    /// Only a change of the casters waits: a refit, a recreated texture, a
    /// change of the mountains and the moving models render on their frame.
    func testOnlyACasterChangeWaits() throws {
        let controller = ShadowMapReuseController()
        let texture = try makeTexture()
        let (eye, scene) = twoWindowCamera()
        let staying = DummyCaster()
        XCTAssertNotNil(resolve(controller, eye: eye, scene: scene))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying]), hasModelCasters: false,
                                                  texture: texture, slot: .near))

        // The near window refits for sharpness while a caster arrives.
        var tighter = scene
        tighter.shadows.nearCoverageMeters = Self.coverage(cameraDistances: 0.25)
        XCTAssertNotNil(resolve(controller, eye: eye, scene: tighter))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying, DummyCaster()]), hasModelCasters: false,
                                                  texture: texture, slot: .near, mayDeferCasterChange: true),
                      "A change of fit never waits")

        XCTAssertNotNil(resolve(controller, eye: eye, scene: tighter))
        let replacement = try makeTexture()
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying]), hasModelCasters: false,
                                                  texture: replacement, slot: .near, mayDeferCasterChange: true),
                      "A recreated (blank) texture never waits")

        XCTAssertNotNil(resolve(controller, eye: eye, scene: tighter))
        let terrain = GroundReliefFrame.ShadowSignature(version: 1, strength: 1, worldUnitsPerMetre: 0.5, datumMetres: 1200)
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying]), hasModelCasters: false, terrain: terrain,
                                                  texture: replacement, slot: .near, mayDeferCasterChange: true),
                      "A change of the mountains never waits")

        XCTAssertNotNil(resolve(controller, eye: eye, scene: tighter))
        XCTAssertTrue(controller.planShadowRender(casterKeys: makeKeys([staying]), hasModelCasters: true, terrain: terrain,
                                                  texture: replacement, slot: .near, mayDeferCasterChange: true),
                      "Moving models render every frame")
    }

    /// The near window alone never waits: there is no other window to
    /// take the turn.
    func testTheNearWindowAloneNeverWaits() {
        let controller = ShadowMapReuseController()
        for _ in 0..<4 {
            XCTAssertNil(controller.deferrableSlot(slots: [.near]))
        }
        let turns = (0..<4).map { _ in controller.deferrableSlot(slots: [.near, .far]) }
        XCTAssertEqual(Set(turns.compactMap { $0 }), [.near, .far])
        XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0 != $1 }, "The turns alternate")
    }

    /// A camera pitched well down the ground with the near window half a
    /// camera distance and the far one four: the frame has both windows.
    private func twoWindowCamera() -> (eye: SIMD3<Float>, scene: ImmersiveMapSettings.SceneSettings) {
        var scene = Self.scene
        scene.shadows.nearCoverageMeters = Self.coverage(cameraDistances: 0.5)
        scene.shadows.farCoverageMeters = Self.coverage(cameraDistances: 4)
        return (SIMD3<Float>(0, -0.7, 0.4), scene)
    }

    private func projectUV(_ matrix: matrix_float4x4, _ point: SIMD3<Float>) -> SIMD2<Float> {
        let projected = matrix * SIMD4<Float>(point.x, point.y, point.z, 1)
        return SIMD2<Float>(projected.x / projected.w, projected.y / projected.w)
    }
}
