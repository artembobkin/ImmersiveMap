// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Packs the volumes of a building tile into the one mesh it draws: the
/// vertices once each (`ExtrudedVertexMerger`), the indices one volume after
/// another, cell by cell for a tile that keeps its buildings by cells
/// (`BuildingTileCells`), and beside them where each model's buildings
/// lie and where each volume is anchored.
enum BuildingMeshPacking {
    /// `styles` are the table entries of the keys in `meshesByStyle`,
    /// `cellDepth` the depth of the cells, 0 for a tile kept whole.
    static func pack(meshesByStyle: [UInt8: [ParsedExtrudedMesh]],
                     styles: [UInt8: TilePolygonStyle],
                     cellDepth: Int) -> DrawingExtrudedBytes {
        var unifiedExtrudedVertices: [ExtrudedVertexIn] = []
        var unifiedExtrudedIndices: [UInt32] = []
        var modelRanges: [String: [Range<Int>]] = [:]
        var buildingAnchors: [SIMD2<Float>] = []
        var extrudedVertexMerger = ExtrudedVertexMerger()
        let totalExtrudedIndexCount = meshesByStyle.values.reduce(0) { partial, meshes in
            partial + meshes.reduce(0) { meshPartial, mesh in
                meshPartial + mesh.indices.count
            }
        }

        // No room is kept for the vertices ahead: the merge leaves about a
        // third of what the meshes hold, and room for all of them would
        // stay with the tile.
        unifiedExtrudedIndices.reserveCapacity(totalExtrudedIndexCount)

        let styleKeys = meshesByStyle.keys
            .filter { meshesByStyle[$0]?.isEmpty == false }
            .sorted()
        var styleIndexByKey: [UInt8: UInt8] = [:]
        var extrudedStyles: [TilePolygonStyle] = []
        styleIndexByKey.reserveCapacity(styleKeys.count)
        extrudedStyles.reserveCapacity(styleKeys.count)
        for (index, styleKey) in styleKeys.enumerated() {
            if index > Int(UInt8.max) {
                assertionFailure("Too many styles for tile pipeline.")
                continue
            }
            styleIndexByKey[styleKey] = UInt8(index)
            if let style = styles[styleKey] {
                extrudedStyles.append(style)
            }
        }

        // The tones after every style's own entry, eight a style that has
        // a building of a tone. The volumes stay in the resolver's order,
        // the faces in one plane and the runs of a model's indices among
        // them. A tile with no room in its byte of style indices keeps
        // the style's own colour.
        let toneCount = Int(TilePolygonStyle.buildingToneCount)
        var toneBaseByKey: [UInt8: UInt8] = [:]
        for styleKey in styleKeys {
            guard extrudedStyles.count + toneCount <= 256,
                  meshesByStyle[styleKey]?.contains(where: { $0.tone > 0 }) == true,
                  let base = styles[styleKey] else { continue }
            toneBaseByKey[styleKey] = UInt8(extrudedStyles.count)
            for tone in 1...UInt32(toneCount) {
                extrudedStyles.append(TilePolygonStyle(paletteIndex: base.paletteIndex,
                                                       flags: base.flags | (tone << TilePolygonStyle.buildingToneShift)))
            }
        }

        // A tile kept by cells lays its volumes out one cell after
        // another, so a cell is one run of the indices, and keeps where
        // each run starts.
        let cellPasses: [Int?] = cellDepth > 0 ? Array(0..<BuildingTileCells.count(depth: cellDepth)) : [nil]
        var cellIndexStarts: [UInt32] = []
        for cellPass in cellPasses {
            if cellPass != nil {
                // A cell starts at an even index, so its byte offset in
                // a buffer of 16-bit indices is a multiple of four, as
                // Metal wants an index offset: an odd count takes one
                // degenerate triangle, which draws nothing.
                if unifiedExtrudedIndices.count % 2 == 1 {
                    unifiedExtrudedIndices.append(contentsOf: [0, 0, 0])
                }
                cellIndexStarts.append(UInt32(unifiedExtrudedIndices.count))
            }
            for styleKey in styleKeys {
                let baseStyleIndex = styleIndexByKey[styleKey] ?? 0
                let toneBase = toneBaseByKey[styleKey]
                if let extrudedMeshes = meshesByStyle[styleKey] {
                    for extrudedMesh in extrudedMeshes where extrudedMesh.cell == cellPass {
                        // The volume's ordinal and anchor: the centre of its
                        // vertices' bounds. Past 65535 volumes the rest share
                        // the last anchor.
                        let ordinal = UInt16(clamping: buildingAnchors.count)
                        if buildingAnchors.count <= Int(UInt16.max), extrudedMesh.vertices.isEmpty == false {
                            var minimum = SIMD2<Float>(extrudedMesh.vertices[0].position.x, extrudedMesh.vertices[0].position.y)
                            var maximum = minimum
                            for vertex in extrudedMesh.vertices {
                                let position = SIMD2<Float>(vertex.position.x, vertex.position.y)
                                minimum = simd_min(minimum, position)
                                maximum = simd_max(maximum, position)
                            }
                            buildingAnchors.append((minimum + maximum) * 0.5)
                        }
                        // A mesh is one building's volume and its indices go
                        // in as one run: what a model takes out.
                        // Its vertices go in once each (`ExtrudedVertexMerger`).
                        let styleBufferIndex = toneBase.flatMap { base in
                            (1...TilePolygonStyle.buildingToneCount).contains(extrudedMesh.tone) ? base + extrudedMesh.tone - 1 : nil
                        } ?? baseStyleIndex
                        let indexStart = UInt32(unifiedExtrudedIndices.count)
                        extrudedVertexMerger.append(extrudedMesh,
                                                    styleIndex: styleBufferIndex,
                                                    buildingOrdinal: ordinal,
                                                    vertices: &unifiedExtrudedVertices,
                                                    indices: &unifiedExtrudedIndices)
                        if let modelID = extrudedMesh.modelID, extrudedMesh.indices.isEmpty == false {
                            modelRanges[modelID, default: []].append(Int(indexStart)..<Int(indexStart) + extrudedMesh.indices.count)
                        }
                    }
                }
            }
        }
        if cellDepth > 0 {
            cellIndexStarts.append(UInt32(unifiedExtrudedIndices.count))
        }

        return DrawingExtrudedBytes(vertices: unifiedExtrudedVertices,
                                    indices: unifiedExtrudedIndices,
                                    styles: extrudedStyles,
                                    modelRanges: modelRanges,
                                    buildingAnchors: buildingAnchors,
                                    cellIndexStarts: cellIndexStarts)
    }
}
