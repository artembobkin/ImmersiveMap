// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// How the models of the model tiles are lit by the darkness: the walls'
/// factor and the lights that burn, which the shader takes as they are.
final class ModelTileLightingTests: XCTestCase {
    private typealias Light = ImmersiveMapSettings.ModelLight
    private let day = ImmersiveMapSettings.day.scene.modelLighting

    private func uniform(_ darkness: Double) -> ModelTileLightingUniform {
        ModelTileLightingUniform(settings: day, darkness: darkness, zoom: 16)
    }

    /// The codes that burn at a darkness.
    private func burning(_ darkness: Double) -> [Int] {
        uniform(darkness).vectors.dropFirst().enumerated().filter { $0.element.w > 0 }.map(\.offset)
    }

    func testTheUniformMatchesMetalLayout() {
        // A float4 of the walls and one a code.
        XCTAssertEqual(uniform(0.5).vectors.count, 25)
        XCTAssertEqual(MemoryLayout<SIMD4<Float>>.stride, 16)
    }

    func testTheDayLeavesTheModelsAsTheyAre() {
        XCTAssertEqual(uniform(0).vectors, [SIMD4(1, 1, 1, 0)] + [SIMD4<Float>](repeating: .zero, count: 24))
    }

    func testTheWallsDarkenEvenlyToTheNightsTint() {
        for (darkness, expected) in [(0.5, SIMD3<Float>(0.6, 0.605, 0.635)), (1, SIMD3<Float>(0.2, 0.21, 0.27))] {
            let wall = uniform(darkness).vectors[0]
            XCTAssertEqual(simd_distance(SIMD3(wall.x, wall.y, wall.z), expected), 0, accuracy: 1e-6)
        }
    }

    func testTheLightsSwitchAtTheirThresholds() {
        XCTAssertEqual(burning(0.1), [])
        XCTAssertEqual(burning(0.11), [0, 4, 6, 10, 12, 15, 17], "A threshold is the first darkness the light burns at")
        XCTAssertEqual(burning(0.4), Array(0...17))
        XCTAssertEqual(burning(0.55), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 14, 15, 16, 17], "And the first it is out at")
        XCTAssertEqual(burning(0.73), [0, 1, 2, 3, 4, 5, 7, 8, 10, 14, 15, 17])
        XCTAssertEqual(burning(1), [0, 1, 2, 3, 4, 5, 15, 17])
    }

    func testALightHasItsOwnColourOrTheTextures() {
        let lights = uniform(0.4).vectors.dropFirst().map { $0 }
        XCTAssertEqual(simd_distance(lights[0], SIMD4(0.54, 0.4212, 0.2592, 1)), 0, accuracy: 1e-6)
        XCTAssertEqual(lights[17], SIMD4(1, 1, 1, 2), "A sign keeps the colour of its texel")
    }

    func testARowPastTheCodesIsNotRead() {
        var settings = day
        settings.lights = [Light](repeating: Light(on: 0, off: nil, color: nil, brightness: 1), count: 30)
        XCTAssertEqual(ModelTileLightingUniform(settings: settings, darkness: 1, zoom: 16).vectors.count, 25)
    }

    func testTheEnginesFilesPartInTheDarknessAlone() {
        XCTAssertEqual(day.darkness, 0)
        XCTAssertEqual(ImmersiveMapSettings.night.scene.modelLighting.darkness, 1)
        XCTAssertEqual(ImmersiveMapSettings.night.scene.modelLighting, ImmersiveMapSettings.day.modelLighting(darkness: 1).scene.modelLighting)
    }

    func testTheSettingsDarknessIsHeldToItsRange() {
        XCTAssertEqual(ImmersiveMapSettings.day.modelLighting(darkness: 3).scene.modelLighting.darkness, 1)
        XCTAssertEqual(ImmersiveMapSettings.day.modelLighting(darkness: -3).scene.modelLighting.darkness, 0)
        XCTAssertEqual(ImmersiveMapSettings.night.modelLighting(darkness: .nan).scene.modelLighting.darkness, 1)
        XCTAssertEqual(ImmersiveMapSettings.night.modelLighting().scene.modelLighting.darkness, 1, "Omitted is the file's")
    }
}

/// The app's handle on the darkness: its value over the style's, what it
/// refuses, and the frames it asks for.
@MainActor
final class ImmersiveMapDarknessControllerTests: XCTestCase {
    /// What the controller's callback writes to.
    private final class Counter {
        var count = 0
    }

    func testAValueIsHeldToTheRangeAndOneThatIsNoNumberIsRefused() {
        let controller = ImmersiveMapDarknessController()
        XCTAssertNil(controller.darkness)
        controller.setDarkness(1.5)
        XCTAssertEqual(controller.darkness, 1)
        controller.setDarkness(-1)
        XCTAssertEqual(controller.darkness, 0)
        controller.setDarkness(0.4)
        controller.setDarkness(.nan)
        controller.setDarkness(.infinity)
        XCTAssertEqual(controller.darkness, 0.4)
    }

    func testOnlyAChangeAsksForAFrame() {
        let controller = ImmersiveMapDarknessController()
        let frames = Counter()
        let owner = NSObject()
        controller.setChangeHandler({ frames.count += 1 }, owner: owner)
        controller.setDarkness(0.4)
        controller.setDarkness(0.4)
        controller.setDarkness(.nan)
        XCTAssertEqual(frames.count, 1)
        controller.useStyleDarkness()
        XCTAssertEqual(frames.count, 2)

        controller.clearChangeHandler(ownedBy: NSObject())
        controller.setDarkness(0.5)
        XCTAssertEqual(frames.count, 3, "Another view's teardown does not detach this one")
        controller.clearChangeHandler(ownedBy: owner)
        controller.setDarkness(0.6)
        XCTAssertEqual(frames.count, 3)
    }

    /// The app's value holds over the style's and through a change of it,
    /// until it is given back.
    func testTheAppsDarknessHoldsThroughAChangeOfTheStyle() {
        let runtime = ImmersiveMapDarknessRuntime()
        let renderRuntime = ImmersiveMapRenderRuntime(configuration: ImmersiveMapSettings.day.renderLoop)
        let controller = ImmersiveMapDarknessController()
        runtime.attachController(controller, settings: .day, renderRuntime: renderRuntime)
        XCTAssertNil(runtime.appDarkness)
        XCTAssertEqual(controller.darkness, 0, "The style's")
        XCTAssertFalse(controller.isSetByApp)

        controller.setDarkness(0.4)
        runtime.apply(settings: .night)
        XCTAssertEqual(runtime.appDarkness, 0.4)
        XCTAssertEqual(controller.darkness, 0.4)
        XCTAssertTrue(controller.isSetByApp)
        XCTAssertEqual(runtime.applyingDarkness(to: .night).scene.modelLighting.darkness, 0.4)

        controller.useStyleDarkness()
        XCTAssertNil(runtime.appDarkness)
        XCTAssertEqual(controller.darkness, 1, "The style's as it is now")
        XCTAssertEqual(runtime.applyingDarkness(to: .night), .night)

        runtime.detachController()
        XCTAssertNil(controller.darkness)
    }
}
