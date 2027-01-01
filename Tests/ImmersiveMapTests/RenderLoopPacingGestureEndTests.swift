// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A gesture that ends over fading labels: its last camera position is
/// drawn at the interaction rate, and the fades go on at their own.
final class RenderLoopPacingGestureEndTests: XCTestCase {
    private let configuration = ImmersiveMapSettings.day.renderLoop

    private func makePacingAfterAGesture() -> RenderLoopPacing {
        let pacing = RenderLoopPacing(configuration: configuration)
        pacing.setRenderingActivity(.interaction, isActive: true)
        pacing.setRenderingActivity(.labelFade, isActive: true)
        pacing.requestOneFrame(reason: .externalStateChanged)
        pacing.setRenderingActivity(.interaction, isActive: false)
        return pacing
    }

    func testTheLastStepIsDrawnAtTheInteractionRate() {
        let pacing = makePacingAfterAGesture()
        XCTAssertEqual(pacing.targetFramesPerSecond, configuration.interactionFramesPerSecond)
        XCTAssertTrue(pacing.allowsFrameRateHeadroom)

        pacing.consumeOneFrameRequest()
        XCTAssertEqual(pacing.targetFramesPerSecond, configuration.labelFadeFramesPerSecond)
        XCTAssertFalse(pacing.allowsFrameRateHeadroom)
    }

    func testATileArrivingBeforeTheLastStepKeepsTheRate() {
        let pacing = makePacingAfterAGesture()
        pacing.requestOneFrame(reason: .tileAvailable)
        XCTAssertEqual(pacing.targetFramesPerSecond, configuration.interactionFramesPerSecond)
    }

    func testATileAloneDoesNotSpeedUpAFade() {
        let pacing = RenderLoopPacing(configuration: configuration)
        pacing.setRenderingActivity(.labelFade, isActive: true)
        pacing.requestOneFrame(reason: .tileAvailable)
        XCTAssertEqual(pacing.targetFramesPerSecond, configuration.labelFadeFramesPerSecond)
    }
}
