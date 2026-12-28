// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import ModelTileFormat
import ModelTileFormatTestSupport
import simd
import XCTest

/// The vertex of a model tile of version 7 as the decoder makes it and as
/// ModelTile.metal reads it: 24 bytes, eight of them a wall's drawn
/// windows and the last four the model's height, laid out as
/// ImmersiveMapCore's `CompactTile` lays them.
final class CompactModelTileShaderContractTests: XCTestCase {
    func testTheVertexIsLaidOutAsTheCores() {
        XCTAssertEqual(CompactModelTile.vertexStride, 24)
        XCTAssertEqual([CompactModelTile.normalOffset, CompactModelTile.colorOffset, CompactModelTile.lightOffset,
                        CompactModelTile.wallOffset, CompactModelTile.windowOffset, CompactModelTile.glassOffset,
                        CompactModelTile.heightOffset],
                       [6, 8, 11, 12, 16, 17, 20])
        XCTAssertEqual(CompactModelTile.wallSteps, 256)
    }

    /// The compiled vertex function takes the seven attributes the pipeline
    /// describes, the wall's cell, the window with its glass and the
    /// model's height as whole numbers.
    func testTheShaderReadsTheWindowsOfAVertex() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle()) else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let function = try XCTUnwrap(library.makeFunction(name: "compactModelTileVertexShader"))
        let attributes = try XCTUnwrap(function.vertexAttributes)
        let types = Dictionary(uniqueKeysWithValues: attributes.filter(\.isActive).map { ($0.attributeIndex, $0.attributeType) })
        XCTAssertEqual(types, [0: .float3, 1: .float2, 2: .float3, 3: .uint, 4: .uint2, 5: .uint4, 6: .uint])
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

    /// A shadow vertex is a position alone, as the core's decoder makes it.
    func testTheShadowVertexIsAPosition() throws {
        XCTAssertEqual(CompactModelTile.shadowVertexStride, 8)
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle()) else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let function = try XCTUnwrap(library.makeFunction(name: "modelTileShadowVertexShader"))
        let attributes = try XCTUnwrap(function.vertexAttributes)
        XCTAssertEqual(attributes.filter(\.isActive).map(\.attributeType), [.float3])
    }

    /// A tile of a house and two models that stand in for no building, drawn
    /// into a window of the shadow map from a light that looks at their
    /// fronts: the house casts nothing itself, and each of the two by its
    /// shadow mesh, unless the app has hidden it.
    @MainActor
    func testAModelThatStandsInForNoBuildingCastsBesideOneThatDoes() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              (try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle())) != nil else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let pipeline = try SharedRenderResources.shared(sampleCount: 1).get(ModelTilePipeline.self)
        let mesh = try ModelTileMesh.make(compact: CompactModelTile(decoding: CompactModelTileFixture.shadowTile),
                                          device: device)
        let shadow = try XCTUnwrap(mesh.shadow)
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        let depthState = try XCTUnwrap(device.makeDepthStencilState(descriptor: depthDescriptor))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let side = 64
        // The tile's box, 410 by 5 by 40, seen along its depth: x across
        // the window and z up it.
        let light = matrix_float4x4(columns: (SIMD4(1.0 / 205, 0, 0, 0),
                                              SIMD4(0, 0, 0.1, 0),
                                              SIMD4(0, 1.0 / 20, 0, 0),
                                              SIMD4(-1, -1, 0.25, 1)))

        /// The depths of the window's lowest row but one after `runs` drew.
        func depths(drawing runs: [ModelTileRun]) throws -> [UInt16] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: ShadowCascadeAtlas.depthPixelFormat,
                                                                      width: side,
                                                                      height: side,
                                                                      mipmapped: false)
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = .private
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let readback = try XCTUnwrap(device.makeBuffer(length: side * side * 2, options: .storageModeShared))
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = texture
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .store
            let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(commandBuffer.makeRenderCommandEncoder(descriptor: pass))
            ModelTileDrawer.drawShadowCasters(renderEncoder: encoder,
                                              lightProjectionView: light,
                                              items: [ModelTileCasterItem(shadow: shadow,
                                                                          modelMatrix: mesh.positionMatrix,
                                                                          runs: runs)],
                                              pipeline: pipeline,
                                              extrudedDepthState: depthState)
            encoder.endEncoding()
            let blit = try XCTUnwrap(commandBuffer.makeBlitCommandEncoder())
            blit.copy(from: texture,
                      sourceSlice: 0,
                      sourceLevel: 0,
                      sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: side, height: side, depth: 1),
                      to: readback,
                      destinationOffset: 0,
                      destinationBytesPerRow: side * 2,
                      destinationBytesPerImage: side * side * 2)
            blit.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            XCTAssertEqual(commandBuffer.status, .completed)
            let row = (side - 2) * side
            return Array(UnsafeBufferPointer(start: readback.contents().assumingMemoryBound(to: UInt16.self),
                                             count: side * side)[row..<(row + side)])
        }

        // The house at the window's left edge, the bridge's shadow mesh in
        // its middle, the statue at its right edge.
        let (house, bridge, statue) = (0, 34, 63)
        let whole = try depths(drawing: shadow.runs)
        XCTAssertEqual(whole[house], .max, "the house casts nothing itself: its building does")
        XCTAssertLessThan(whole[bridge], .max, "the bridge casts by the shadow mesh it carries")
        XCTAssertLessThan(whole[statue], .max, "the statue casts by the mesh it is drawn by")
        XCTAssertEqual(whole.filter { $0 < .max }.count, 7, "five of the bridge and two of the statue, and nothing else is cast: \(whole)")

        let cut = try depths(drawing: ModelTileCut.runs(of: shadow.models, without: ["bridge"]))
        XCTAssertEqual(cut[bridge], .max, "a hidden model casts nothing")
        XCTAssertLessThan(cut[statue], .max)
    }
}
