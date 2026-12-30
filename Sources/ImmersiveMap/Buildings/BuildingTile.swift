// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// One tile of the map's buildings on the GPU (`ImmersiveMapBuildingTileSource`):
/// the extruded mesh of all its buildings, and beside it what the frame asks
/// of them on the CPU, where the buildings a model stands in for lie and how
/// high the roofs are. The models of the place come in the same tile
/// (`BuildingTileModels`) and are its `models`, one mesh beside the
/// buildings', so the two are asked for, kept, placed and let go of as one.
///
/// The `Buildings` folder: everything of the buildings the map stands from
/// zoom 11 on. They come from tiles of their own (`BuildingTileStore`),
/// apart from the map's tiles, and neither waits for the other. `Parse/` turns a tile's bytes into this mesh,
/// `Coverage/` says which tiles draw over which ground and what roof is over
/// a point, `Render/` draws them and their shadows. The buildings the map's
/// own tiles carry are not its business: the map's parser lays them flat
/// under zoom 11 and drops them from there on (`TileMvtParser`).
///
/// Immutable after creation, so it is shared between the load that makes it
/// and the frames that draw it (`@unchecked Sendable`: Metal objects are
/// safe to use from any thread, and nothing here changes).
final class BuildingTile: @unchecked Sendable {
    /// The coarsest zoom of the building tiles, the one the map's own
    /// buildings end at.
    static let coarsestZoom = 11
    /// At 11 and 12 the unmarked polygons are already resolved into
    /// stacked volumes of whole blocks.
    static let deepestLayeredZoom = 12
    /// The last zoom whose tiles merge buildings. In the finer ones each
    /// building is a shape of its own.
    static let deepestMergedZoom = 14
    /// The deepest zoom the engine asks for. A closer camera draws the tiles
    /// of this one. The hosted source has zoom 17 too, the same buildings and
    /// models in smaller squares.
    static let deepestZoom = 16
    static let zooms = coarsestZoom...deepestZoom

    let tile: Tile
    let vertices: TileBufferView
    let indices: TileBufferView
    let styles: TileBufferView
    /// 16 bits where the tile's vertices allow (`IndexStorageMath`).
    let indexType: MTLIndexType
    /// Where the volumes a model stands in for lie in `indices`
    /// (`DrawingExtrudedBytes.modelRanges`).
    let modelRanges: [String: [Range<Int>]]
    /// Each volume's anchor by its ordinal
    /// (`DrawingExtrudedBytes.buildingAnchors`), where the relief lifts it
    /// from.
    let buildingAnchors: [SIMD2<Float>]
    /// Where each cell's volumes start in `indices`, and their count
    /// last, for a tile coarser than the deepest (`BuildingTileCells`), empty
    /// for one of the deepest zoom, kept whole.
    let cellIndexStarts: [Int]
    let roofs: BuildingRoofs
    /// `ParsedBuildingTile.isFlat`.
    let isFlat: Bool
    /// The models the tile carries, nil for a tile with none.
    let models: ModelTileMesh?
    /// Locally generated models alongside the source models.
    let generated: ModelTileMesh?
    /// The ETag the tile came with, nil when its source gave none: what a
    /// refresh asks the source by.
    let sourceETag: String?
    /// What the tile holds, the cost the store budgets by.
    let costInBytes: Int

    /// Whether the tile has a building to draw. One with models alone has
    /// none, and no draw of the buildings is made for it.
    var hasBuildings: Bool { indices.count > 0 }

    /// The GPU side of a parsed tile, nil when it could not be allocated.
    convenience init?(parsed: ParsedBuildingTile, device: MTLDevice) {
        self.init(tile: parsed.tile, parsed: parsed, models: nil, sourceETag: nil, device: device)
    }

    /// The GPU side of a tile: its buildings as parsed, nil for a tile with
    /// none, and its models. Nil when it could not be allocated.
    init?(tile: Tile, parsed: ParsedBuildingTile?, models: ModelTileMesh?, generated: ModelTileMesh? = nil, sourceETag: String?, device: MTLDevice) {
        self.tile = tile
        self.models = models
        self.generated = generated
        let modelBytes = (models?.costInBytes ?? 0) + (generated?.costInBytes ?? 0)
        self.sourceETag = sourceETag
        guard let parsed else {
            // No buildings: the views are of nothing, and nothing draws by
            // them (`hasBuildings`).
            guard let nothing = device.makeBuffer(length: MemoryLayout<UInt32>.stride, options: .storageModeShared) else {
                return nil
            }
            let view = TileBufferView(buffer: nothing, offset: 0, count: 0)
            (vertices, indices, styles, indexType) = (view, view, view, .uint16)
            (modelRanges, buildingAnchors, cellIndexStarts) = ([:], [], [])
            (roofs, isFlat) = (.none, false)
            costInBytes = modelBytes
            return
        }
        let mesh = parsed.mesh
        let narrowed = IndexStorageMath.narrowedIndices(mesh.indices, vertexCount: mesh.vertices.count)
        guard let vertices = Self.makeView(mesh.vertices, device: device),
              let indices = narrowed.map({ Self.makeView($0, device: device) }) ?? Self.makeView(mesh.indices, device: device),
              let styles = Self.makeView(mesh.styles, device: device) else {
            return nil
        }
        self.vertices = vertices
        self.indices = indices
        self.styles = styles
        indexType = narrowed == nil ? .uint32 : .uint16
        modelRanges = mesh.modelRanges
        buildingAnchors = mesh.buildingAnchors
        cellIndexStarts = mesh.cellIndexStarts.map(Int.init)
        roofs = parsed.roofs
        isFlat = parsed.isFlat
        costInBytes = vertices.buffer.length + indices.buffer.length + styles.buffer.length + modelBytes
        vertices.buffer.label = "Buildings \(tile.z)/\(tile.x)/\(tile.y)"
    }

    private static func makeView<Element>(_ elements: [Element], device: MTLDevice) -> TileBufferView? {
        guard elements.isEmpty == false else { return nil }
        return elements.withUnsafeBytes { bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }.map { TileBufferView(buffer: $0, offset: 0, count: elements.count) }
    }

    /// The runs of the tile's indices to draw when the buildings of
    /// `models` are left out, in ascending order. Nil when the tile has none
    /// of them and draws whole.
    func indexRuns(hidingModels models: Set<String>) -> [Range<Int>]? {
        Self.indexRuns(of: modelRanges, indexCount: indices.count, hidingModels: models)
    }

    static func indexRuns(of modelRanges: [String: [Range<Int>]],
                          indexCount: Int,
                          hidingModels models: Set<String>) -> [Range<Int>]? {
        // A tile names a few models and the frame may draw many.
        let hidden = modelRanges.filter { models.contains($0.key) }.flatMap(\.value).sorted { $0.lowerBound < $1.lowerBound }
        guard hidden.isEmpty == false else {
            return nil
        }
        var runs: [Range<Int>] = []
        var cursor = 0
        for range in hidden {
            if range.lowerBound > cursor {
                runs.append(cursor..<range.lowerBound)
            }
            cursor = max(cursor, range.upperBound)
        }
        if cursor < indexCount {
            runs.append(cursor..<indexCount)
        }
        return runs
    }
}
