// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Packs the volumes of a building tile into the one mesh it draws: the
/// vertices once each (`ExtrudedVertexMerger`), the indices one volume after
/// another, quarter by quarter for a tile that keeps its buildings by
/// quarters (`TileQuarters`), and beside them where each model's buildings
/// lie and where each volume is anchored.
enum BuildingMeshPacking {
    /// `styles` are the table entries of the keys in `meshesByStyle`.
    static func pack(meshesByStyle: [UInt8: [ParsedExtrudedMesh]],
                     styles: [UInt8: TilePolygonStyle],
                     keepsQuarters: Bool) -> DrawingExtrudedBytes {
        var unifiedExtrudedVertices: [ExtrudedVertexIn] = []
        var unifiedExtrudedIndices: [UInt32] = []
        var modelRanges: [String: [Range<Int>]] = [:]
        var buildingAnchors: [SIMD2<Float>] = []
        var volumes: [BuildingDrawBlocks.Volume] = []
        var bounds = BuildingBounds()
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

        // A tile kept by quarters lays its volumes out one quarter after
        // another, so a quarter is one run of the indices, and keeps where
        // each run starts.
        let quarterPasses: [Int?] = keepsQuarters ? Array(0..<TileQuarters.count) : [nil]
        var quarterIndexStarts: [UInt32] = []
        for quarterPass in quarterPasses {
            if quarterPass != nil {
                // A quarter starts at an even index, so its byte offset in
                // a buffer of 16-bit indices is a multiple of four, as
                // Metal wants an index offset: an odd count takes one
                // degenerate triangle, which draws nothing.
                if unifiedExtrudedIndices.count % 2 == 1 {
                    unifiedExtrudedIndices.append(contentsOf: [0, 0, 0])
                }
                quarterIndexStarts.append(UInt32(unifiedExtrudedIndices.count))
            }
            for styleKey in styleKeys {
                let styleBufferIndex = styleIndexByKey[styleKey] ?? 0
                if let extrudedMeshes = meshesByStyle[styleKey] {
                    for extrudedMesh in extrudedMeshes where extrudedMesh.quarter == quarterPass {
                        // The volume's ordinal and anchor: the centre of its
                        // vertices' bounds. Past 65535 volumes the rest share
                        // the last anchor.
                        let ordinal = UInt16(clamping: buildingAnchors.count)
                        guard let first = extrudedMesh.vertices.first else { continue }
                        var minimum = first.position
                        var maximum = first.position
                        for vertex in extrudedMesh.vertices {
                            minimum = simd_min(minimum, vertex.position)
                            maximum = simd_max(maximum, vertex.position)
                        }
                        if buildingAnchors.count <= Int(UInt16.max) {
                            let center = (minimum + maximum) * 0.5
                            buildingAnchors.append(SIMD2(center.x, center.y))
                        }
                        // A mesh is one building's volume and its indices go
                        // in as one run: what a model takes out.
                        // Its vertices go in once each (`ExtrudedVertexMerger`).
                        let indexStart = unifiedExtrudedIndices.count
                        extrudedVertexMerger.append(extrudedMesh,
                                                    styleIndex: styleBufferIndex,
                                                    buildingOrdinal: ordinal,
                                                    vertices: &unifiedExtrudedVertices,
                                                    indices: &unifiedExtrudedIndices)
                        let run = indexStart..<unifiedExtrudedIndices.count
                        if !run.isEmpty {
                            let volume = BuildingDrawBlocks.Volume(indices: run, minimum: minimum, maximum: maximum)
                            volumes.append(volume)
                            bounds.whole.include(volume)
                            if let modelID = extrudedMesh.modelID {
                                modelRanges[modelID, default: []].append(run)
                                bounds.replaced[modelID, default: .init()].include(volume)
                            }
                        }
                    }
                }
            }
        }
        if keepsQuarters {
            quarterIndexStarts.append(UInt32(unifiedExtrudedIndices.count))
        }

        let visibility = modelRanges.isEmpty
            ? BuildingDrawBlocks.pack(volumes, quarterStarts: quarterIndexStarts, indices: &unifiedExtrudedIndices)
            : MeshVisibility()
        return DrawingExtrudedBytes(vertices: unifiedExtrudedVertices,
                                    indices: unifiedExtrudedIndices,
                                    styles: extrudedStyles,
                                    modelRanges: modelRanges,
                                    buildingAnchors: buildingAnchors,
                                    quarterIndexStarts: quarterIndexStarts,
                                    visibility: visibility,
                                    bounds: bounds)
    }
}
