// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import XCTest
@testable import ImmersiveMap

/// The ground cut of a scene model (SceneModel.metal): its stencil bit has
/// to stay out of the tile priority and the surface mask, and the ground plane the shader reads has to be laid out as the
/// Swift mirror is. The plane's values are checked with the anchor math
/// (SceneModelAnchorMathTests).
final class SceneModelGroundCutContractTests: XCTestCase {
    func testTheGroundHoleBitSitsOutsideEveryOtherStencilUse() {
        let bit = TileSourceStencilPriority.groundHoleBit
        XCTAssertEqual(bit & TileSourceStencilPriority.priorityMask, 0)
        XCTAssertEqual(bit & TileSourceStencilPriority.surfaceMaskBit, 0)
        XCTAssertEqual(bit.nonzeroBitCount, 1)
        XCTAssertLessThanOrEqual(bit, 0xFF, "the stencil is eight bits")
    }

    /// A building lying flat marks a bit of its own, which the app's layers
    /// draw over and the ground and the roads keep off.
    func testTheFlatSurfaceBitIsItsOwnAndEveryPriorityFitsUnderIt() {
        let flat = TileSourceStencilPriority.flatSurfaceBit
        XCTAssertEqual(flat.nonzeroBitCount, 1)
        XCTAssertEqual(flat & TileSourceStencilPriority.priorityMask, 0)
        XCTAssertEqual(flat & TileSourceStencilPriority.groundHoleBit, 0)
        XCTAssertEqual(flat & TileSourceStencilPriority.surfaceMaskBit, 0)
        XCTAssertEqual(TileSourceStencilPriority.coveredMask, flat | TileSourceStencilPriority.surfaceMaskBit)
        for zoom in 0...20 {
            let reference = TileSourceStencilPriority.reference(sourceZoom: zoom)
            XCTAssertEqual(reference & TileSourceStencilPriority.priorityMask, reference)
        }
    }

    func testSwiftAndMetalGroundPlanesAgree() throws {
        // Two float3 fields, each 16 bytes in a constant buffer.
        XCTAssertEqual(MemoryLayout<SceneModelGroundPlane>.stride, 32)
        XCTAssertEqual(MemoryLayout<SceneModelGroundPlane>.offset(of: \.up), 16)
        let source = try shaderSource("SceneModels/Shaders/SceneModel.metal")
        let structRange = try XCTUnwrap(source.range(of: "struct SceneModelGroundPlane {"))
        let body = source[structRange.upperBound...].prefix(while: { $0 != "}" })
        let fields = body.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
        XCTAssertEqual(fields, ["float3 surfacePosition", "float3 up"])
    }

    private func shaderSource(_ relativePath: String) throws -> String {
        let packageRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = packageRootURL.appendingPathComponent("Sources/ImmersiveMap").appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }
}
