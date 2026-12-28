// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Pins the byte layout of the Swift mirrors of `ShadowCascade`/`Shadow` in
/// RenderUniforms.h: a drifted stride or offset would silently corrupt every
/// shadow lookup.
final class ShadowUniformLayoutTests: XCTestCase {
    func testCascadeUniformMatchesMetalLayout() {
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.stride, 112)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.worldToShadowTexture), 0)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.tentSpread), 64)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.fadeStartDistance), 68)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.depthBias), 72)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.fadeEndDistance), 76)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.uvMinimum), 80)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.uvMaximum), 88)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.normalOffsetWorld), 96)
        XCTAssertEqual(MemoryLayout<ShadowCascadeUniform>.offset(of: \.texelSizeUV), 104)
    }

    func testShadowUniformMatchesMetalLayout() {
        XCTAssertEqual(MemoryLayout<ShadowUniform>.stride, 304)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.near), 0)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.far), 112)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.eye), 224)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.strength), 240)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.lightDirection), 256)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.tint), 272)
        XCTAssertEqual(MemoryLayout<ShadowUniform>.offset(of: \.fadeCenter), 288)
    }

    func testGroundShadowMaskUniformMatchesMetalLayout() {
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.stride, 128)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.inverseProjectionView), 0)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.viewportSize), 64)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.unitsPerMeter), 72)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.softness), 76)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.shadeWindow), 80)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.shadeFilter), 96)
        XCTAssertEqual(MemoryLayout<GroundShadowMaskUniform>.offset(of: \.shadeWeights), 112)
    }

    func testGroundShadowMaskUniformInvertsTheProjectionView() {
        let projectionView = Matrix.perspectiveMatrix(fovRadians: 1.0, aspect: 1.5, near: 0.1, far: 100)
            * Matrix.translationMatrix(x: 3, y: -2, z: -10)
        let uniform = GroundShadowMaskUniform(projectionView: projectionView,
                                              viewportSize: SIMD2<Float>(1290, 2796),
                                              unitsPerMeter: 1,
                                              softness: 1)
        let roundTrip = uniform.inverseProjectionView * projectionView
        for column in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(roundTrip[column][row], column == row ? 1 : 0, accuracy: 1e-4)
            }
        }
        XCTAssertEqual(uniform.viewportSize, SIMD2<Float>(1290, 2796))
    }

    func testGroundShadowMaskSizeCoversTheDrawable() {
        XCTAssertEqual(GroundShadowMaskPipeline.maskSize(for: CGSize(width: 1290, height: 2796)),
                       CGSize(width: 516, height: 1119))
        XCTAssertEqual(GroundShadowMaskPipeline.maskSize(for: CGSize(width: 1291, height: 2797)),
                       CGSize(width: 517, height: 1119),
                       "A fractional product rounds the mask up so no drawable pixel maps past its edge")
    }

    func testCasterUniformMatchesMetalLayout() {
        XCTAssertEqual(MemoryLayout<ShadowCasterUniform>.stride, 64)
        XCTAssertEqual(MemoryLayout<ShadowCasterUniform>.offset(of: \.lightProjectionView), 0)
    }

    func testDisabledUniformHasZeroStrengthAndEmptyRects() {
        XCTAssertEqual(ShadowUniform.disabled.strength, 0)
        // Empty rectangle: minimum > maximum, so containment always fails.
        XCTAssertGreaterThan(ShadowUniform.disabled.near.uvMinimum.x,
                             ShadowUniform.disabled.near.uvMaximum.x)
        XCTAssertFalse(ShadowUniform.disabled.far.isEnabled, "The shader's test of a window the frame has not got")
    }

    /// The slices the shaders read are the slots' raw values.
    func testTheSlotsAreTheSlices() {
        XCTAssertEqual(ShadowCascadeSlot.near.rawValue, 0)
        XCTAssertEqual(ShadowCascadeSlot.far.rawValue, 1)
        XCTAssertEqual(ShadowCascadeAtlas.sliceCount, 2)
        XCTAssertEqual(ShadowCascadeSlot(casterLayer: .shadowCasters), .near)
        XCTAssertEqual(ShadowCascadeSlot(casterLayer: .farShadowCasters), .far)
        XCTAssertNil(ShadowCascadeSlot(casterLayer: .buildingExtrusion))
        XCTAssertEqual(ShadowCascadeSlot.near.passName, .shadowMap)
        XCTAssertEqual(ShadowCascadeSlot.far.passName, .farShadowMap)
    }
}
