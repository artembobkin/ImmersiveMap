// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import ModelTileFormat
import XCTest

/// The vertex of a model tile of version 7 as the decoder makes it and as
/// ModelTile.metal reads it: 20 bytes, the last eight a wall's drawn
/// windows, laid out as ImmersiveMapCore's `CompactTile` lays them.
final class CompactModelTileShaderContractTests: XCTestCase {
    func testTheVertexIsLaidOutAsTheCores() {
        XCTAssertEqual(CompactModelTile.vertexStride, 20)
        XCTAssertEqual([CompactModelTile.normalOffset, CompactModelTile.colorOffset, CompactModelTile.lightOffset,
                        CompactModelTile.wallOffset, CompactModelTile.windowOffset, CompactModelTile.glassOffset],
                       [6, 8, 11, 12, 16, 17])
        XCTAssertEqual(CompactModelTile.wallSteps, 256)
    }

    /// The compiled vertex function takes the six attributes the pipeline
    /// describes, the wall's cell and the window with its glass as whole
    /// numbers.
    func testTheShaderReadsTheWindowsOfAVertex() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle()) else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let function = try XCTUnwrap(library.makeFunction(name: "compactModelTileVertexShader"))
        let attributes = try XCTUnwrap(function.vertexAttributes)
        let types = Dictionary(uniqueKeysWithValues: attributes.filter(\.isActive).map { ($0.attributeIndex, $0.attributeType) })
        XCTAssertEqual(types, [0: .float3, 1: .float2, 2: .float3, 3: .uint, 4: .uint2, 5: .uint4])
    }

    /// The pipelines of both versions are made of the compiled shaders and
    /// the vertices described for them.
    @MainActor
    func testThePipelinesAreMade() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              (try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle())) != nil else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let pipeline = try SharedRenderResources.shared(sampleCount: 1).get(ModelTilePipeline.self)
        XCTAssertFalse(pipeline.state(isCompact: true, clipsBelowGround: false)
            === pipeline.state(isCompact: false, clipsBelowGround: false))
        XCTAssertFalse(pipeline.state(isCompact: true, clipsBelowGround: true)
            === pipeline.state(isCompact: true, clipsBelowGround: false))
    }
}
