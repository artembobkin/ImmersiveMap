// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit

struct LabelsByStyleRun {
    let style: LabelTextStyle
    let localGlyphVertices: TileBufferView?

    var localGlyphVertexCount: Int {
        localGlyphVertices?.count ?? 0
    }

    /// The run with the vertices of the tile's first `labelCount` labels alone.
    func head(labelCount: Int) -> LabelsByStyleRun {
        LabelsByStyleRun(style: style, localGlyphVertices: localGlyphVertices?.labelHead(labelCount: labelCount))
    }
}

extension TileBufferView {
    /// The view of label vertices (`LabelVertex`) cut after the tile's first
    /// `labelCount` labels. A run holds its labels in the tile's order
    /// (`TileTextLabelsBuilder.makeTextLabels`), so they are its head,
    /// found by a binary search. The tile's buffer is read on the CPU.
    func labelHead(labelCount: Int) -> TileBufferView {
        let vertices = (buffer.contents() + offset).assumingMemoryBound(to: LabelVertex.self)
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if Int(vertices[middle].labelIndex) < labelCount {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return TileBufferView(buffer: buffer, offset: offset, count: low)
    }
}

struct PoiIconRunBuffer {
    let style: LabelTextStyle
    let localVertices: TileBufferView?

    var localVertexCount: Int {
        localVertices?.count ?? 0
    }

    /// See `LabelsByStyleRun.head`.
    func head(labelCount: Int) -> PoiIconRunBuffer {
        PoiIconRunBuffer(style: style, localVertices: localVertices?.labelHead(labelCount: labelCount))
    }
}

struct RouteShieldRunBuffer {
    let style: RouteShieldRunStyle
    let localVertices: TileBufferView?

    var localVertexCount: Int {
        localVertices?.count ?? 0
    }

    /// See `LabelsByStyleRun.head`.
    func head(labelCount: Int) -> RouteShieldRunBuffer {
        RouteShieldRunBuffer(style: style, localVertices: localVertices?.labelHead(labelCount: labelCount))
    }
}

struct TextLabelPlacementInput {
    let pointInput: TilePointInput
    let placementMeta: LabelPlacementMeta
}

struct TileBuffers {
    // Views are nil for empty layers (a tile without bridges/tunnels has
    // mostly those); every non-empty view points into the one backing
    // allocation below.
    struct GeometryLayer {
        let vertices: TileBufferView?
        let indices: TileBufferView?
        let styles: TileBufferView?
        let styleZoomFade: TileBufferView?
        /// Per-style line parameters (point-locked width, point dash pattern,
        /// edge threshold), lockstep with `styles`; see `TileLineStyle`.
        let lineStyles: TileBufferView?
        /// Element width of `indices`: layers within the 16-bit vertex range
        /// are narrowed at build time, oversized ones stay 32-bit.
        let indexType: MTLIndexType
        /// Ground only: the index buffer's per-style runs in paint order,
        /// what the sphere drawer layers the ground by. Empty elsewhere.
        let styleRuns: [GroundStyleRun]
        /// Ground only: whether the fills are one flattened layer
        /// (`GroundStyleRun.flattenedFlag`), drawn at one depth.
        var isFlattened: Bool {
            styleRuns.contains { $0.isFlattened }
        }
        /// The road buckets only: what the layer's styles say about the
        /// pass it draws in. Empty elsewhere.
        let roadStyles: RoadLayerStyles

        init(vertices: TileBufferView?,
             indices: TileBufferView?,
             styles: TileBufferView?,
             styleZoomFade: TileBufferView?,
             lineStyles: TileBufferView?,
             indexType: MTLIndexType,
             styleRuns: [GroundStyleRun] = [],
             roadStyles: RoadLayerStyles = .empty) {
            self.vertices = vertices
            self.indices = indices
            self.styles = styles
            self.styleZoomFade = styleZoomFade
            self.lineStyles = lineStyles
            self.indexType = indexType
            self.styleRuns = styleRuns
            self.roadStyles = roadStyles
        }

        var indicesCount: Int {
            indices?.count ?? 0
        }

        var verticesCount: Int {
            vertices?.count ?? 0
        }
    }

    struct TextLabelSet {
        let placementInputs: [TextLabelPlacementInput]
        let labelsByStyleRuns: [LabelsByStyleRun]
        let poiIconRuns: [PoiIconRunBuffer]
        let routeShieldRuns: [RouteShieldRunBuffer]
        /// The tile's labels in collision rank order (`BaseLabelRank`), as
        /// indices into `placementInputs`: ranked once here, when the tile
        /// is made, so a working set merges its tiles' orders instead of
        /// sorting every label it holds.
        let rankOrder: [Int32]
        /// The highest roof a label of the tile draws on, 0 for none: how
        /// much nearer than the ground its labels can be (`LabelTileReach`).
        let maximumRoofMetres: Float

        init(placementInputs: [TextLabelPlacementInput],
             labelsByStyleRuns: [LabelsByStyleRun],
             poiIconRuns: [PoiIconRunBuffer],
             routeShieldRuns: [RouteShieldRunBuffer] = []) {
            self.placementInputs = placementInputs
            self.labelsByStyleRuns = labelsByStyleRuns
            self.poiIconRuns = poiIconRuns
            self.routeShieldRuns = routeShieldRuns
            self.rankOrder = BaseLabelRankOrder.sorted(placementInputs.map { BaseLabelRank(placementMeta: $0.placementMeta) })
            self.maximumRoofMetres = placementInputs.reduce(0) { max($0, $1.pointInput.roofMetres) }
        }

        var labelsCount: Int {
            placementInputs.count
        }

        /// How many labels show from `zoom` or before it: the head of the
        /// set, its labels being ordered by that zoom
        /// (`TileTextLabelsBuilder`).
        func count(throughZoom zoom: Float) -> Int {
            placementInputs.withUnsafeBufferPointer { inputs in
                var low = 0
                var high = inputs.count
                while low < high {
                    let middle = (low + high) / 2
                    if inputs[middle].placementMeta.minCameraZoom <= zoom {
                        low = middle + 1
                    } else {
                        high = middle
                    }
                }
                return low
            }
        }
    }

    struct RoadLabels {
        let pathInputs: [TilePointInput]
        let pathRanges: [RoadPathRange]
        let pathLabels: [RoadPathLabel]
        let styleRuns: [RoadLabelStyleRun]
        let localGlyphVertices: TileBufferView?
        let glyphBounds: [SIMD4<Float>]
        let glyphBoundRanges: [LabelGlyphRange]
        let sizes: [SIMD2<Float>]
        let anchorRanges: [RoadLabelAnchorRange]
        let anchors: [RoadLabelAnchor]
        /// The uv box of the paths and the tile (lowest u and v, highest u
        /// and v): a road runs past the tile's edge and its name with it
        /// (`LabelTileReach`).
        let uvBounds: SIMD4<Float>

        init(pathInputs: [TilePointInput],
             pathRanges: [RoadPathRange],
             pathLabels: [RoadPathLabel],
             styleRuns: [RoadLabelStyleRun],
             localGlyphVertices: TileBufferView?,
             glyphBounds: [SIMD4<Float>],
             glyphBoundRanges: [LabelGlyphRange],
             sizes: [SIMD2<Float>],
             anchorRanges: [RoadLabelAnchorRange],
             anchors: [RoadLabelAnchor]) {
            self.pathInputs = pathInputs
            self.pathRanges = pathRanges
            self.pathLabels = pathLabels
            self.styleRuns = styleRuns
            self.localGlyphVertices = localGlyphVertices
            self.glyphBounds = glyphBounds
            self.glyphBoundRanges = glyphBoundRanges
            self.sizes = sizes
            self.anchorRanges = anchorRanges
            self.anchors = anchors
            var lower = SIMD2<Float>(0, 0)
            var upper = SIMD2<Float>(1, 1)
            for input in pathInputs {
                lower = simd_min(lower, input.uv)
                upper = simd_max(upper, input.uv)
            }
            self.uvBounds = SIMD4<Float>(lower.x, lower.y, upper.x, upper.y)
        }

        var localGlyphVertexCount: Int {
            localGlyphVertices?.count ?? 0
        }
    }

    /// The tile's single backing allocation: every view above points into it.
    /// nil only for a tile with no GPU content at all. The working-set store
    /// reads the tile's resident byte size from it.
    let backingBuffer: MTLBuffer?
    let ground: GeometryLayer
    let roads: RoadStructureBuckets<RoadGeometryPhases<GeometryLayer>>
    let bridgeOverlay: GeometryLayer
    let textLabels: TextLabelSet
    let roadLabels: RoadLabels
    var surfaceLabels: SurfaceLabels = .empty
    /// The tile's trees (`TreeInstance`), sorted by priority, nil for
    /// none.
    var trees: TileBufferView? = nil
    /// Where each quarter's trees start in `trees`, and their count last,
    /// five values for a tile that keeps its trees by quarters
    /// (`TileQuarters`), empty for a tile kept whole.
    var treeQuarterStarts: [Int] = []

    var treesCount: Int {
        trees?.count ?? 0
    }
}

/// The labels painted on the map: one record per label and its glyph quads
/// in the tile's render units, a span of the arena.
struct SurfaceLabels {
    let labels: [SurfaceLabelRecord]
    let vertices: TileBufferView?

    static var empty: SurfaceLabels { SurfaceLabels(labels: [], vertices: nil) }
}

struct LabelGlyphRange {
    let start: Int
    let count: Int
}
