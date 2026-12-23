// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A pinch follows the fingers, and goes on for a moment as they lift.
final class PinchZoomInertiaTests: XCTestCase {
    private func configuration(isEnabled: Bool = true,
                               maximumInitialVelocity: Double = 7000) -> GlobeCameraPanInertia.Configuration {
        GlobeCameraPanInertia.Configuration(isEnabled: isEnabled,
                                            halfLife: 0.28,
                                            activationVelocity: 450,
                                            stopVelocity: 60,
                                            maximumInitialVelocity: maximumInitialVelocity)
    }

    /// The zoom a glide adds in all, at 120 frames a second.
    private func glide(_ inertia: PinchZoomInertia) -> Double {
        var total = 0.0
        var time = 0.0
        for _ in 0..<2000 {
            time += 1.0 / 120
            let step = inertia.advance(currentTime: time)
            total += step.zoomDelta
            if step.isActive == false {
                break
            }
        }
        return total
    }

    // MARK: - The pinch itself

    func testFingersTwiceAsFarApartAreOneZoomLevel() {
        let delta = PinchZoomMath.zoomDelta(scale: 2, velocity: 0, pinchZoomFactor: 1,
                                            pinchZoomVelocityFactor: 0, pinchZoomVelocityLimit: 8)
        XCTAssertEqual(delta, 1, accuracy: 1e-12)
    }

    func testAPinchInSmallStepsAddsUpToTheWholeSpread() {
        var total = 0.0
        for _ in 0..<100 {
            total += PinchZoomMath.zoomDelta(scale: pow(2, 0.01), velocity: 3, pinchZoomFactor: 1,
                                             pinchZoomVelocityFactor: 0, pinchZoomVelocityLimit: 8)
        }
        XCTAssertEqual(total, 1, accuracy: 1e-9)
    }

    func testClosingTheFingersUndoesSpreadingThem() {
        let out = PinchZoomMath.zoomDelta(scale: 0.5, velocity: 0, pinchZoomFactor: 1,
                                          pinchZoomVelocityFactor: 0, pinchZoomVelocityLimit: 8)
        XCTAssertEqual(out, -1, accuracy: 1e-12)
    }

    func testAScaleThatIsNoScaleZoomsNothing() {
        for scale in [0, -1, Double.nan, Double.infinity] {
            XCTAssertEqual(PinchZoomMath.zoomDelta(scale: scale, velocity: 0, pinchZoomFactor: 1,
                                                   pinchZoomVelocityFactor: 0, pinchZoomVelocityLimit: 8), 0)
        }
    }

    // MARK: - After the fingers lift

    func testASlowLiftLeavesTheZoomWhereItIs() {
        let inertia = PinchZoomInertia(configuration: configuration())
        XCTAssertFalse(inertia.start(spreadVelocity: 300, fingerDistance: 200, currentTime: 0))
        XCTAssertEqual(inertia.advance(currentTime: 0.01).zoomDelta, 0)
    }

    func testAFastLiftZoomsOnByTheGlideOfTheFingers() {
        let inertia = PinchZoomInertia(configuration: configuration())
        XCTAssertTrue(inertia.start(spreadVelocity: 1000, fingerDistance: 200, currentTime: 0))
        // The fingers glide from 1000 points a second down to 60, which is
        // (1000 - 60) * halfLife / ln 2 points.
        let glided = (1000.0 - 60) * 0.28 / log(2)
        XCTAssertEqual(glide(inertia), log2((200 + glided) / 200), accuracy: 0.02)
    }

    func testAPinchThatClosedZoomsOutByAsMuch() {
        let opened = PinchZoomInertia(configuration: configuration())
        let closed = PinchZoomInertia(configuration: configuration())
        opened.start(spreadVelocity: 900, fingerDistance: 150, currentTime: 0)
        closed.start(spreadVelocity: -900, fingerDistance: 150, currentTime: 0)
        XCTAssertEqual(glide(closed), -glide(opened), accuracy: 1e-12)
    }

    func testTheGlideEndsAndStaysEnded() {
        let inertia = PinchZoomInertia(configuration: configuration())
        inertia.start(spreadVelocity: 1000, fingerDistance: 200, currentTime: 0)
        _ = glide(inertia)
        let after = inertia.advance(currentTime: 100)
        XCTAssertFalse(after.isActive)
        XCTAssertEqual(after.zoomDelta, 0)
    }

    func testTheFastestLiftIsHeldToTheLimit() {
        let limited = PinchZoomInertia(configuration: configuration(maximumInitialVelocity: 1000))
        let atLimit = PinchZoomInertia(configuration: configuration(maximumInitialVelocity: 1000))
        limited.start(spreadVelocity: 5000, fingerDistance: 200, currentTime: 0)
        atLimit.start(spreadVelocity: 1000, fingerDistance: 200, currentTime: 0)
        XCTAssertEqual(glide(limited), glide(atLimit), accuracy: 1e-12)
    }

    func testInertiaTurnedOffNeverStarts() {
        let inertia = PinchZoomInertia(configuration: configuration(isEnabled: false))
        XCTAssertFalse(inertia.start(spreadVelocity: 2000, fingerDistance: 200, currentTime: 0))
    }

    func testFingersNoDistanceApartStartNothing() {
        let inertia = PinchZoomInertia(configuration: configuration())
        XCTAssertFalse(inertia.start(spreadVelocity: 2000, fingerDistance: 0, currentTime: 0))
    }
}
