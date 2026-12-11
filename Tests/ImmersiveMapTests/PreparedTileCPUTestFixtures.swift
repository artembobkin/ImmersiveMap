// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap

/// Shared builders for synthetic `PreparedTileCPU` values: tests that need a
/// real `MetalTile` build one through the production `MetalTileFactory`
/// instead of hand-assembling arenas.
enum PreparedTileCPUTestFixtures {
    static func emptyGeometryLayer() -> PreparedTileCPU.GeometryLayer {
        PreparedTileCPU.GeometryLayer(vertices: [], indices: [], styles: [], styleZoomFades: [])
    }

    static func empty(tile: Tile) -> PreparedTileCPU {
        withGround(tile: tile, ground: emptyGeometryLayer())
    }

    /// One red ground triangle covering the tile corner; everything else empty.
    static func withGroundTriangle(tile: Tile) -> PreparedTileCPU {
        withGround(tile: tile, ground: PreparedTileCPU.GeometryLayer(
            vertices: [
                TileVertexIn(position: SIMD2<Float>(0, 0), styleIndex: 0),
                TileVertexIn(position: SIMD2<Float>(4096, 0), styleIndex: 0),
                TileVertexIn(position: SIMD2<Float>(0, 4096), styleIndex: 0)
            ],
            indices: [0, 1, 2],
            styles: [TilePolygonStyle(paletteIndex: 2, flags: TilePolygonStyle.opaqueFlag)],
            styleZoomFades: [ImmersiveMapZoomFade.none.shaderPair]
        ))
    }

    /// A degenerate ground layer with `vertexCount` vertices: sizes the tile's
    /// backing allocation for tests that need page-scale buffers.
    static func withGroundVertexCount(_ vertexCount: Int, tile: Tile) -> PreparedTileCPU {
        withGround(tile: tile, ground: PreparedTileCPU.GeometryLayer(
            vertices: Array(repeating: TileVertexIn(position: SIMD2<Float>(0, 0), styleIndex: 0),
                            count: vertexCount),
            indices: [],
            styles: [],
            styleZoomFades: []
        ))
    }

    static func withGround(tile: Tile, ground: PreparedTileCPU.GeometryLayer) -> PreparedTileCPU {
        let emptyLayer = emptyGeometryLayer()
        let emptyPhases = RoadGeometryPhases(shadow: emptyLayer,
                                             casing: emptyLayer,
                                             fill: emptyLayer,
                                             detail: emptyLayer,
                                             overlay: emptyLayer)
        let emptyTextSet = PreparedTileCPU.TextLabelSet(placementInputs: [], glyphRuns: [], poiIconRuns: [])
        return PreparedTileCPU(tile: tile,
                               ground: ground,
                               roads: RoadStructureBuckets(tunnel: emptyPhases,
                                                           ground: emptyPhases,
                                                           automobileGround: emptyPhases,
                                                           bridge: emptyPhases),
                               bridgeOverlay: emptyLayer,
                               extruded: PreparedTileCPU.Extruded(vertices: [], indices: [], styles: []),
                               textLabels: emptyTextSet,
                               roadLabels: PreparedTileCPU.RoadLabels(pathInputs: [],
                                                                      pathRanges: [],
                                                                      pathLabels: [],
                                                                      labelStyle: nil,
                                                                      localGlyphVertices: [],
                                                                      glyphBounds: [],
                                                                      glyphBoundRanges: [],
                                                                      sizes: [],
                                                                      anchorRanges: [],
                                                                      anchors: []))
    }
}
