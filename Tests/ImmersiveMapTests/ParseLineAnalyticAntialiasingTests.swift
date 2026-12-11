// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// The analytic line-antialiasing contract between `ParseLine` and the tile
/// shader: line geometry is extruded past the styled half-width by the
/// feather, every vertex carries a normalized signed centerline distance plus
/// a longitudinal parameter (end-feather distance for solid styles, arc
/// length for point-dashed ones). Where the styled edge sits, and whether a
/// style is a line at all, lives per style in `TileLineStyle`.
final class ParseLineAnalyticAntialiasingTests: XCTestCase {
    private let tileExtent: Float = 4096

    private func parseLine(points: [SIMD2<Float>],
                           width: Double,
                           startCapRound: Bool = false,
                           endCapRound: Bool = false,
                           lineJoinRound: Bool = false,
                           featherStart: Bool = false,
                           featherEnd: Bool = false,
                           emitsArcLength: Bool = false,
                           clipGeometryToTileBounds: Bool = true) -> ParsedPolygon? {
        ParseLine().parse(points: points,
                          width: width,
                          tileExtent: tileExtent,
                          startCapRound: startCapRound,
                          endCapRound: endCapRound,
                          lineJoinRound: lineJoinRound,
                          featherStart: featherStart,
                          featherEnd: featherEnd,
                          emitsArcLength: emitsArcLength,
                          clipGeometryToTileBounds: clipGeometryToTileBounds)
    }

    func testVertexLayoutMatchesThePipelineContract() throws {
        // TilePipeline's vertex descriptor and the arena image format both
        // hard-code these offsets; a layout drift is a rendering bug.
        XCTAssertEqual(MemoryLayout<TileVertexIn>.stride, 16)
        XCTAssertEqual(MemoryLayout<TileVertexIn>.offset(of: \.position), 0)
        XCTAssertEqual(MemoryLayout<TileVertexIn>.offset(of: \.styleIndex), 8)
        XCTAssertEqual(MemoryLayout<TileVertexIn>.offset(of: \.lineDistance), 9)
        XCTAssertEqual(MemoryLayout<TileVertexIn>.offset(of: \.lineParameter), 10)
        XCTAssertEqual(MemoryLayout<TileVertexIn>.offset(of: \.normal), 12)
        // The per-style line parameters are an arena span and a shader struct.
        XCTAssertEqual(MemoryLayout<TileLineStyle>.stride, 48)
        // The per-style entry is the colour's place in the frame's palette
        // and its flags, two uints, in the arena span and in the one Style
        // struct every tile shader reads (TilePalette.h).
        XCTAssertEqual(MemoryLayout<TilePolygonStyle>.stride, 8)
        XCTAssertEqual(MemoryLayout<TilePolygonStyle>.offset(of: \.paletteIndex), 0)
        XCTAssertEqual(MemoryLayout<TilePolygonStyle>.offset(of: \.flags), 4)
        let shaders = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ImmersiveMap/Tile/Shaders")
        let source = try String(contentsOf: shaders.appendingPathComponent("TilePalette.h"), encoding: .utf8)
        let structRange = try XCTUnwrap(source.range(of: "struct Style {"))
        let closing = try XCTUnwrap(source.range(of: "};", range: structRange.upperBound ..< source.endIndex))
        let body = source[structRange.upperBound ..< closing.lowerBound]
        XCTAssertTrue(body.contains("uint paletteIndex;"))
        XCTAssertTrue(body.contains("uint flags;"))
        XCTAssertLessThan(try XCTUnwrap(body.range(of: "paletteIndex")).lowerBound,
                          try XCTUnwrap(body.range(of: "flags")).lowerBound)
        for file in ["TileShading.h", "TileExtruded.metal"] {
            let other = try String(contentsOf: shaders.appendingPathComponent(file), encoding: .utf8)
            XCTAssertNil(other.range(of: "struct Style {"), "\(file): the one Style is TilePalette.h's")
        }
    }

    func testStraightSegmentIsExtrudedByTheFeatherAndCarriesTheRimDistances() throws {
        let width = 10.0
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: width))

        XCTAssertEqual(polygon.vertices.count, 4)
        XCTAssertEqual(polygon.lineDistances.count, polygon.vertices.count)
        XCTAssertEqual(polygon.lineParameters.count, polygon.vertices.count)

        // A horizontal line extrudes vertically: the quad spans the extruded
        // width (styled half-width plus feather on each side, never less
        // than the minimum), not the styled width.
        let extrudedHalfWidth = ParseLine.extrudedHalfWidth(halfWidth: Float(width) * 0.5)
        let ys = Set(polygon.vertices.map(\.y))
        XCTAssertEqual(ys.count, 2)
        let flippedCenterY = tileExtent - 100
        XCTAssertEqual(Float(ys.max()!), flippedCenterY + extrudedHalfWidth, accuracy: 0.501)
        XCTAssertEqual(Float(ys.min()!), flippedCenterY - extrudedHalfWidth, accuracy: 0.501)

        // Every quad vertex sits on the extruded rim, one side positive, the
        // other negative; without the feather flags the ends stay hard, so
        // the longitudinal parameter is saturated everywhere.
        XCTAssertTrue(polygon.lineDistances.allSatisfy { abs(Int($0)) == Int(Int8.max) })
        XCTAssertEqual(Set(polygon.lineDistances).count, 2)
        XCTAssertTrue(polygon.lineParameters.allSatisfy { $0 == Int16.max })
    }

    /// A hairline's ribbon is never narrower than the minimum: a pixel a
    /// side at the tile's own scale, so the shader's pixel-wide antialiasing
    /// band has geometry under it. The styled edge stays where the style put
    /// it, through the edge threshold derived from the same extrusion.
    func testAHairlineIsExtrudedToTheMinimumAndKeepsItsStyledEdge() throws {
        let width = 1.0
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: width))
        let ys = polygon.vertices.map { Float($0.y) }
        let flippedCenterY = tileExtent - 100
        XCTAssertEqual(ys.max()!, flippedCenterY + ParseLine.minimumExtrudedHalfWidth, accuracy: 0.501)
        XCTAssertEqual(ys.min()!, flippedCenterY - ParseLine.minimumExtrudedHalfWidth, accuracy: 0.501)
        XCTAssertEqual(ParseLine.extrudedHalfWidth(halfWidth: 0.5), ParseLine.minimumExtrudedHalfWidth)
        XCTAssertEqual(ParseLine.extrudedHalfWidth(halfWidth: 20), 20 + ParseLine.featherTileUnits,
                       "a wide line keeps the plain feather")
        let style = TileUnificationStage.makeTileLineStyle(from: LinePass(key: 1,
                                                                      color: .testColor,
                                                                      lineGeometry: LineGeometryStyle(lineWidth: width)))
        XCTAssertEqual(style.edgeThreshold, 0.5 / ParseLine.minimumExtrudedHalfWidth, accuracy: 1e-6,
                       "the styled edge sits at the styled half-width inside the wider ribbon")
    }

    /// A deferred ribbon carries the centreline and unit directions instead
    /// of extruded positions: the rows sit on the centreline with opposite
    /// normals, a round join's hub and a cap's hub carry no direction, and
    /// nothing is clipped to the tile.
    func testADeferredRibbonCarriesTheCentrelineAndTheDirections() throws {
        let polygon = try XCTUnwrap(ParseLine().parse(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 300)],
                                                      width: 10,
                                                      tileExtent: tileExtent,
                                                      startCapRound: true,
                                                      endCapRound: false,
                                                      lineJoinRound: true,
                                                      clipGeometryToTileBounds: false,
                                                      deferredExtrusion: true))
        XCTAssertEqual(polygon.lineNormals.count, polygon.vertices.count)
        XCTAssertTrue(polygon.isLineRibbon)
        // The first segment's rows: both vertices on the centreline (render
        // space flips y), the directions straight up and down.
        XCTAssertEqual(polygon.vertices[0], SIMD2<Float>(100, Float(tileExtent) - 100))
        XCTAssertEqual(polygon.vertices[1], SIMD2<Float>(100, Float(tileExtent) - 100))
        XCTAssertEqual(polygon.lineNormals[0], SIMD2<Int8>(0, Int8.max))
        XCTAssertEqual(polygon.lineNormals[1], SIMD2<Int8>(0, -Int8.max))
        XCTAssertEqual(polygon.lineDistances[0], Int8.max)
        XCTAssertEqual(polygon.lineDistances[1], -Int8.max)
        // Every direction is a unit vector or the zero of a hub, and a hub
        // is a centreline vertex.
        for (normal, distance) in zip(polygon.lineNormals, polygon.lineDistances) {
            let length = hypot(Float(normal.x), Float(normal.y)) / Float(Int8.max)
            if distance == 0 {
                XCTAssertEqual(normal, .zero, "a hub carries no direction")
            } else {
                XCTAssertEqual(length, 1, accuracy: 0.02)
            }
        }
        XCTAssertTrue(polygon.lineDistances.contains(0), "the round join and the cap have hubs")
        // Deferred ribbons are the centreline's extent, nothing wider.
        XCTAssertTrue(polygon.vertices.allSatisfy { $0.x >= 100 && $0.x <= 200 })

        let baked = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: 10))
        XCTAssertTrue(baked.lineNormals.isEmpty, "a pre-extruded ribbon carries no directions")
    }

    func testFreeButtEndsGetALongitudinalRamp() throws {
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)],
                                              width: 6,
                                              featherStart: true,
                                              featherEnd: true))

        // Two ramp rows per feathered end: tip, ring, ring, tip.
        XCTAssertEqual(polygon.vertices.count, 8)
        XCTAssertEqual(polygon.lineParameters.count, polygon.vertices.count)

        // The tips extend one feather past the styled cuts, so the ramp's
        // zero isoline (the visible end) lands exactly on the endpoints.
        let feather = ParseLine.featherTileUnits
        let xs = polygon.vertices.map { Float($0.x) }
        XCTAssertEqual(xs.min()!, 100 - feather, accuracy: 0.501)
        XCTAssertEqual(xs.max()!, 200 + feather, accuracy: 0.501)

        // Tips carry the negative extreme, rings the positive one, and the
        // ramp crosses zero at the styled cut.
        XCTAssertEqual(polygon.lineParameters.filter { $0 == -Int16.max }.count, 4)
        XCTAssertEqual(polygon.lineParameters.filter { $0 == Int16.max }.count, 4)
        // The transverse field is untouched by the end rows.
        XCTAssertTrue(polygon.lineDistances.allSatisfy { abs(Int($0)) == Int(Int8.max) })
    }

    func testArcLengthModeAccumulatesAlongThePolylineInHalfUnits() throws {
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 250)],
                                              width: 6,
                                              featherStart: true,
                                              featherEnd: true,
                                              emitsArcLength: true))

        // Arc mode ignores the feather flags: two plain rows per segment.
        XCTAssertEqual(polygon.vertices.count, 8)
        // Arc values in half tile units: 0 and 100 on the first segment, 100
        // and 250 on the second, each shared by the row's two rim vertices.
        XCTAssertEqual(polygon.lineParameters, [0, 0, 200, 200, 200, 200, 500, 500])
        XCTAssertTrue(polygon.lineDistances.allSatisfy { abs(Int($0)) == Int(Int8.max) })
    }

    func testRoundJoinFanFollowsTheRimArcAtTheJoinArcLength() throws {
        // A dashed marking that bends: the two segment rectangles leave a
        // wedge on the outside of the corner, and the round-join fan fills it.
        // The fan must carry the corner's own arc length so a dash spanning
        // the bend paints the wedge, and it must follow the rim ARC: a single
        // chord between the outer corners leaves a circular segment of
        // sagitta R(1 - cos(turn/2)) uncovered, a five-metre bite out of a
        // wide carriageway at a right angle.
        let width = 6.0
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 250)],
                                              width: width,
                                              lineJoinRound: true,
                                              emitsArcLength: true))

        // 8 segment vertices, then the fan: one center plus the rim vertices.
        XCTAssertGreaterThan(polygon.vertices.count, 8)
        let fanVertices = Array(polygon.vertices.dropFirst(8))
        let fanParameters = Array(polygon.lineParameters.dropFirst(8))
        let fanDistances = Array(polygon.lineDistances.dropFirst(8))
        // The corner sits 100 units in: arc 100, half-unit fixed point 200.
        XCTAssertTrue(fanParameters.allSatisfy { $0 == 200 }, "the whole fan sits at the join's arc length")
        // Center at distance 0, every rim vertex at full distance.
        XCTAssertEqual(Int(fanDistances[0]), 0)
        XCTAssertTrue(fanDistances.dropFirst().allSatisfy { abs(Int($0)) == Int(Int8.max) })

        // Render space flips y (tileExtent - y): the corner (200, 100) lands
        // at (200, 3996). The path turns right there, so the wedge is on the
        // left of travel: render +y for the eastbound segment, +x for the
        // northbound one. The rim vertices trace that quarter arc at the
        // extruded half-width (3 + 2), from the first segment's outer corner
        // to the second's, with a step small enough that no chord sags more
        // than half a unit inside the rim.
        let center = SIMD2<Float>(200, 3996)
        let radius = ParseLine.extrudedHalfWidth(halfWidth: Float(width) * 0.5)
        XCTAssertEqual(fanVertices[0], SIMD2<Float>(200, 3996))
        let rim = fanVertices.dropFirst().map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        XCTAssertEqual(rim.first, SIMD2<Float>(200, 3996 + radius), "starts at the first segment's outer corner")
        XCTAssertEqual(rim.last, SIMD2<Float>(200 + radius, 3996), "ends at the second segment's outer corner")
        for point in rim {
            XCTAssertEqual(simd_length(point - center), radius, accuracy: 0.75, "every rim vertex is on the arc")
        }
        // A 90 degree turn at the 20 degree step is five triangles, not one.
        XCTAssertGreaterThanOrEqual(rim.count, 6)
    }

    func testArcSurvivesClippingByInterpolation() throws {
        // The line starts outside the tile; the clipped geometry must carry
        // interpolated arc values so the dash phase is continuous across the
        // cut instead of restarting.
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(-50, 100), SIMD2(150, 100)],
                                              width: 10,
                                              emitsArcLength: true))

        XCTAssertFalse(polygon.vertices.isEmpty)
        XCTAssertEqual(polygon.lineParameters.count, polygon.vertices.count)
        XCTAssertTrue(polygon.vertices.allSatisfy { $0.x >= 0 && Float($0.x) <= tileExtent })
        // At the tile edge (x = 0) the arc is 50 units into the line; at the
        // far end it is 200. Half-unit fixed point doubles both.
        XCTAssertLessThanOrEqual(abs(Int(polygon.lineParameters.min()!) - 100), 3)
        XCTAssertLessThanOrEqual(abs(Int(polygon.lineParameters.max()!) - 400), 3)
    }

    func testRoundCapWinsOverTheEndFeather() throws {
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(500, 500), SIMD2(600, 500)],
                                              width: 8,
                                              startCapRound: true,
                                              endCapRound: true,
                                              featherStart: true,
                                              featherEnd: true))

        // Capped ends must not also ramp longitudinally: the caps' radial
        // field owns the end, so the longitudinal parameter stays saturated.
        XCTAssertTrue(polygon.lineParameters.allSatisfy { $0 == Int16.max })
        // Two cap centers on the centerline, everything else on the rim.
        let centerCount = polygon.lineDistances.filter { $0 == 0 }.count
        XCTAssertEqual(centerCount, 2)
        XCTAssertTrue(polygon.lineDistances.allSatisfy { $0 == 0 || abs(Int($0)) == Int(Int8.max) })
    }

    func testDiagonalClipInterpolatesIntermediateDistances() throws {
        // A diagonal line leaving the corner: the clip planes cut the quad at
        // an angle, so some intersection vertices must carry distances strictly
        // between the centerline and the rim.
        let polygon = try XCTUnwrap(parseLine(points: [SIMD2(-30, 60), SIMD2(120, -40)], width: 12))

        XCTAssertEqual(polygon.lineDistances.count, polygon.vertices.count)
        XCTAssertTrue(polygon.lineDistances.contains { abs(Int($0)) > 0 && abs(Int($0)) < Int(Int8.max) })
    }

    func testPlainPolygonGeometryHasNoLineAttributes() {
        let polygon = ParsedPolygon(vertices: [SIMD2<Float>(0, 0)], indices: [0])
        XCTAssertTrue(polygon.lineDistances.isEmpty)
        XCTAssertTrue(polygon.lineParameters.isEmpty)
        // The vertex an attribute-less polygon produces saturates the
        // parameter, so decoration polygons sharing a line style read as line
        // interior.
        let vertex = TileVertexIn(position: SIMD2<Float>(0, 0), styleIndex: 0)
        XCTAssertEqual(vertex.lineDistance, 0)
        XCTAssertEqual(vertex.lineParameter, Int16.max)
    }

    /// The winding contract: every ribbon triangle is counter-clockwise in
    /// render space, on the unclipped fast path as much as through the clip,
    /// on either turn of a round join, and under every cap and feather.
    func testEveryTriangleIsCounterClockwiseInRenderSpace() throws {
        func assertCounterClockwise(_ polygon: ParsedPolygon?,
                                    _ name: String,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) throws {
            let polygon = try XCTUnwrap(polygon, name, file: file, line: line)
            XCTAssertNil(ParsedPolygon.firstClockwiseTriangle(vertices: polygon.vertices,
                                                                             indices: polygon.indices),
                         "\(name): a clockwise triangle", file: file, line: line)
            var doubled: Int64 = 0
            for triangle in stride(from: 0, to: polygon.indices.count, by: 3) {
                let a = polygon.vertices[Int(polygon.indices[triangle])]
                let b = polygon.vertices[Int(polygon.indices[triangle + 1])]
                let c = polygon.vertices[Int(polygon.indices[triangle + 2])]
                doubled += (Int64(b.x) - Int64(a.x)) * (Int64(c.y) - Int64(a.y))
                    - (Int64(b.y) - Int64(a.y)) * (Int64(c.x) - Int64(a.x))
            }
            XCTAssertGreaterThan(doubled, 0, "\(name): the ribbon has area", file: file, line: line)
        }
        let width = 10.0
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: width),
                                   "a straight segment inside the tile")
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: width,
                                             featherStart: true, featherEnd: true),
                                   "feathered ends")
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 250)],
                                             width: width, emitsArcLength: true),
                                   "arc length mode")
        // Tile space is y down: east then south is a right turn in render
        // space, east then north a left one.
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 250)],
                                             width: width, lineJoinRound: true),
                                   "a round join on a right turn")
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 300), SIMD2(200, 300), SIMD2(200, 200)],
                                             width: width, lineJoinRound: true),
                                   "a round join on a left turn")
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100)], width: width,
                                             startCapRound: true, endCapRound: true),
                                   "round caps")
        try assertCounterClockwise(parseLine(points: [SIMD2(-50, 100), SIMD2(150, 100)], width: width),
                                   "a segment crossing the tile edge")
        try assertCounterClockwise(parseLine(points: [SIMD2(100, 100), SIMD2(200, 100), SIMD2(200, 250)],
                                             width: width, lineJoinRound: true, clipGeometryToTileBounds: false),
                                   "an unclipped bend, the separate roads path")
    }
}
