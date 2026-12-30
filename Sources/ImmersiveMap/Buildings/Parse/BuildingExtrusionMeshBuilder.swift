// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Earcut
import Foundation
import simd

/// Turns one resolved building candidate into its mesh: a flat lid at the
/// top height and a wall per footprint edge, in render space with every
/// normal facing out of the building material. With an edge radius the
/// edges are rounded (`buildRounded`). An edge another volume's wall covers
/// (`BuildingExtrusionCandidate.coveredEdges`) stands no wall, as an edge
/// the tile cut does not.
enum BuildingExtrusionMeshBuilder {
    static func build(
        clippedExterior: [SIMD2<Float>],
        clippedInteriors: [[SIMD2<Float>]],
        roof: ParsedPolygon,
        baseHeight: Float,
        topHeight: Float,
        edgeRadius: Float = 0,
        edgeDetail: EdgeDetail = .corners,
        tileExtent: Float,
        quarter: Int? = nil,
        coveredEdges: [BuildingWallEdge] = []
    ) -> ParsedExtrudedMesh? {
        guard topHeight > baseHeight else { return nil }
        let cutSquare = cutSquare(tileExtent: tileExtent, quarter: quarter)
        if edgeRadius > 0,
           let rounded = buildRounded(clippedExterior: clippedExterior,
                                      clippedInteriors: clippedInteriors,
                                      baseHeight: baseHeight,
                                      topHeight: topHeight,
                                      edgeRadius: edgeRadius,
                                      detail: edgeDetail,
                                      cutSquare: cutSquare,
                                      coveredEdges: coveredEdges) {
            return rounded
        }

        var vertices: [ParsedExtrudedVertex] = []
        var indices: [UInt32] = []
        var nextLocalSurfaceID: UInt32 = 1

        func isBoundaryEdge(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
            Self.isBoundaryEdge(a, b, cutSquare: cutSquare)
        }
        func sanitizeRing(_ ring: [SIMD2<Float>]) -> [SIMD2<Float>] {
            Self.sanitizeRing(ring)
        }
        func ensureWinding(_ ring: [SIMD2<Float>], clockwise: Bool) -> [SIMD2<Float>] {
            Self.ensureWinding(ring, clockwise: clockwise)
        }

        let sanitizedExterior = sanitizeRing(clippedExterior)
        let roofOffset = UInt32(vertices.count)
        if roof.indices.count >= 3 {
            // The flat lid at the full height.
            let roofSurfaceID = nextLocalSurfaceID
            nextLocalSurfaceID &+= 1
            let roofNormal = SIMD3<Float>(0, 0, 1)
            vertices.append(contentsOf: roof.vertices.map {
                ParsedExtrudedVertex(
                    position: SIMD3<Float>(Float($0.x), Float($0.y), topHeight),
                    normal: roofNormal,
                    surfaceID: roofSurfaceID
                )
            })
            for i in stride(from: 0, to: roof.indices.count, by: 3) {
                if i + 2 >= roof.indices.count { break }
                let i0 = roof.indices[i] + roofOffset
                let i1 = roof.indices[i + 1] + roofOffset
                let i2 = roof.indices[i + 2] + roofOffset
                indices.append(i0)
                indices.append(i2)
                indices.append(i1)
            }
        }

        func appendWalls(for ring: [SIMD2<Float>], clockwise: Bool, isSanitized: Bool = false) {
            var ringPoints = isSanitized ? ring : sanitizeRing(ring)
            guard ringPoints.count >= 2 else { return }
            ringPoints = ensureWinding(ringPoints, clockwise: clockwise)

            for i in 0..<ringPoints.count {
                let next = (i + 1) % ringPoints.count
                let p0 = ringPoints[i]
                let p1 = ringPoints[next]
                if p0 == p1 { continue }
                if isBoundaryEdge(p0, p1) { continue }
                if coveredEdges.contains(where: { $0.joins(p0, p1) }) { continue }

                let v0 = SIMD3<Float>(p0.x, p0.y, baseHeight)
                let v1 = SIMD3<Float>(p1.x, p1.y, baseHeight)
                let v2 = SIMD3<Float>(p1.x, p1.y, topHeight)
                let v3 = SIMD3<Float>(p0.x, p0.y, topHeight)
                // Argument order makes every wall normal face out of the
                // building material: away from an exterior ring's interior,
                // into a hole ring's cavity (exterior rings are wound CW
                // here, holes CCW). The shading contract depends on this:
                // the shadow shader treats an away-facing normal as
                // geometric self-shadow.
                let wallNormal = simd_normalize(simd_cross(v2 - v0, v1 - v0))
                if wallNormal.x.isNaN || wallNormal.y.isNaN || wallNormal.z.isNaN {
                    continue
                }

                let wallSurfaceID = nextLocalSurfaceID
                nextLocalSurfaceID &+= 1
                let startIndex = UInt32(vertices.count)
                vertices.append(ParsedExtrudedVertex(position: v0, normal: wallNormal, surfaceID: wallSurfaceID))
                vertices.append(ParsedExtrudedVertex(position: v1, normal: wallNormal, surfaceID: wallSurfaceID))
                vertices.append(ParsedExtrudedVertex(position: v2, normal: wallNormal, surfaceID: wallSurfaceID))
                vertices.append(ParsedExtrudedVertex(position: v3, normal: wallNormal, surfaceID: wallSurfaceID))

                indices.append(contentsOf: [
                    startIndex, startIndex + 1, startIndex + 2,
                    startIndex, startIndex + 2, startIndex + 3
                ])
            }
        }

        // Exterior: CW so walls are front-facing with back culling in current tile space.
        appendWalls(for: sanitizedExterior, clockwise: true, isSanitized: true)
        for interior in clippedInteriors {
            // Interior (hole): opposite winding
            appendWalls(for: interior, clockwise: false)
        }

        return indices.isEmpty ? nil : ParsedExtrudedMesh(vertices: vertices, indices: indices)
    }

    /// The square the footprint was cut to, in render space (y north): the
    /// tile's own, or the quarter's for a tile kept by quarters
    /// (`TileQuarters`), whose edges cut it as a tile's edges do.
    static func cutSquare(tileExtent: Float, quarter: Int?) -> ParsePolygon.ClipSquare {
        guard let quarter else { return .tile(extent: tileExtent) }
        let square = TileQuarters.square(of: quarter)
        return ParsePolygon.ClipSquare(minimum: SIMD2<Float>(square.minimum.x, tileExtent - square.maximum.y),
                                       maximum: SIMD2<Float>(square.maximum.x, tileExtent - square.minimum.y))
    }

    /// Whether an edge runs along an edge of the square the footprint was
    /// cut to: no wall stands there, the building goes on in the next tile
    /// or quarter. The clip also leaves edges there that double back on
    /// themselves where a concave footprint crosses the square's edge, and
    /// those stand as no wall either.
    static func isBoundaryEdge(_ a: SIMD2<Float>, _ b: SIMD2<Float>, cutSquare: ParsePolygon.ClipSquare) -> Bool {
        let epsilon: Float = 0.001
        // The coordinates are passed as values: a key path here is looked
        // up at run time, for every edge of every building.
        func bothOn(_ value: Float, _ first: Float, _ second: Float) -> Bool {
            abs(first - value) <= epsilon && abs(second - value) <= epsilon
        }
        return bothOn(cutSquare.minimum.x, a.x, b.x) || bothOn(cutSquare.maximum.x, a.x, b.x)
            || bothOn(cutSquare.minimum.y, a.y, b.y) || bothOn(cutSquare.maximum.y, a.y, b.y)
    }

    static func ringArea(_ ring: [SIMD2<Float>]) -> Float {
        guard ring.count >= 3 else { return 0 }
        var sum: Float = 0
        for i in 0..<ring.count {
            let j = (i + 1) % ring.count
            sum += ring[i].x * ring[j].y - ring[j].x * ring[i].y
        }
        return sum * 0.5
    }

    /// The ring without its closing point, repeated points and spikes that
    /// fold straight back.
    static func sanitizeRing(_ ring: [SIMD2<Float>]) -> [SIMD2<Float>] {
        var ringPoints = ring
        if let last = ringPoints.last, let first = ringPoints.first, last == first {
            ringPoints.removeLast()
        }

        var filteredRing: [SIMD2<Float>] = []
        filteredRing.reserveCapacity(ringPoints.count)
        for point in ringPoints {
            if filteredRing.last == point {
                continue
            }
            if filteredRing.count >= 2, filteredRing[filteredRing.count - 2] == point {
                filteredRing.removeLast()
                continue
            }
            filteredRing.append(point)
        }
        if filteredRing.count >= 2, let last = filteredRing.last, let first = filteredRing.first, last == first {
            filteredRing.removeLast()
        }
        return filteredRing
    }

    static func ensureWinding(_ ring: [SIMD2<Float>], clockwise: Bool) -> [SIMD2<Float>] {
        var ringPoints = ring
        let isClockwise = ringArea(ringPoints) < 0
        if isClockwise != clockwise {
            ringPoints.reverse()
        }
        return ringPoints
    }
}
