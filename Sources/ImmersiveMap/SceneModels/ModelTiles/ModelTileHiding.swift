// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The one seam between the model tiles and whoever holds the app's
/// controller (`ImmersiveMapModelTilesController`): the map view's runtime.
/// The frame reads it once, on the main thread.
protocol HiddenModelTileModelsSource: AnyObject {
    /// The ids of the models the app has hidden.
    var hiddenModelIDs: Set<String> { get }
}

/// No hidden models: the source of a renderer that was given none, a
/// picture or a video export.
final class EmptyHiddenModelTileModelsSource: HiddenModelTileModelsSource {
    var hiddenModelIDs: Set<String> { [] }
}

/// A model of a tile as the frame leaves it out by: its id, the one the
/// map's buildings name it by, and its range of the tile's index buffer. A
/// tile may hold several of one id.
struct ModelTileModelRange: Equatable {
    let id: String
    let indices: Range<Int>
    /// The model's box in tile space, of a model that casts its own shadow
    /// (`ModelTileShadowMesh.models`): what the shadow map's far window
    /// leaves it out by. Nil where nothing reads it.
    var bounds: Bounds?

    struct Bounds: Equatable {
        let minimum: SIMD3<Float>
        let maximum: SIMD3<Float>
        /// The same piece in the colour pass, for its quarter of the tile.
        var firstIndex: Int = 0
    }
}

/// A run of a tile's indices, one draw.
struct ModelTileRun: Equatable {
    var indices: Range<Int>
}

/// A cell of the grid over a tile of version 7 (`CompactModelTile.cells`):
/// its run of the tile's indices and the box of its models, in tile space.
struct ModelTileCell: Equatable {
    let indices: Range<Int>
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>
}

/// The grid over a tile of version 7, by which a tile at the view's edge
/// draws only the cells a camera may see.
enum ModelTileCells {
    /// The runs of `cells` that `isVisible` keeps, the cells one after
    /// another on the curve joined into one run, or nil when every cell
    /// with a model is kept: the tile then draws whole.
    static func visibleRuns(of cells: [ModelTileCell], isVisible: (ModelTileCell) -> Bool) -> [ModelTileRun]? {
        var runs: [ModelTileRun] = []
        var isWhole = true
        for cell in cells where cell.indices.isEmpty == false {
            guard isVisible(cell) else {
                isWhole = false
                continue
            }
            if let last = runs.last, last.indices.upperBound == cell.indices.lowerBound {
                runs[runs.count - 1].indices = last.indices.lowerBound..<cell.indices.upperBound
            } else {
                runs.append(ModelTileRun(indices: cell.indices))
            }
        }
        return isWhole ? nil : runs
    }

    /// The runs of the cells over the quarters of the tile in `mask`
    /// (`TileQuarters`), or nil for every quarter: the tile then draws
    /// whole. A quarter is a run of the cells of its own, since the cells
    /// lie along a Z-order curve, and it holds the models of the finer tile
    /// over its ground and no others, since a model lies in the cell of its
    /// origin: a tile standing in for finer ones leaves out the quarters of
    /// those that are in, models and buildings alike.
    static func runs(of cells: [ModelTileCell], quarters mask: UInt8) -> [ModelTileRun]? {
        let perQuarter = cells.count / TileQuarters.count
        guard mask & TileQuarters.all != TileQuarters.all, perQuarter > 0 else {
            return nil
        }
        var runs: [ModelTileRun] = []
        // In the curve's order: the southern quarters first, the western
        // of each first. A quarter's bit counts its row from the north.
        for onCurve in 0..<TileQuarters.count {
            let quarter = (onCurve & 1) | ((1 - (onCurve >> 1)) << 1)
            guard mask & (1 << quarter) != 0 else { continue }
            let first = cells[onCurve * perQuarter].indices.lowerBound
            let end = cells[(onCurve + 1) * perQuarter - 1].indices.upperBound
            guard end > first else { continue }
            if let last = runs.last, last.indices.upperBound == first {
                runs[runs.count - 1].indices = last.indices.lowerBound..<end
            } else {
                runs.append(ModelTileRun(indices: first..<end))
            }
        }
        return runs
    }

    /// What `runs` and `others` both hold, each in the index buffer's order
    /// with no run over another: what is left of a tile some of whose
    /// models are hidden, in the cells in view.
    static func intersection(of runs: [ModelTileRun], and others: [ModelTileRun]) -> [ModelTileRun] {
        var result: [ModelTileRun] = []
        var (i, j) = (0, 0)
        while i < runs.count, j < others.count {
            let (a, b) = (runs[i].indices, others[j].indices)
            let lower = max(a.lowerBound, b.lowerBound)
            let upper = min(a.upperBound, b.upperBound)
            if lower < upper {
                result.append(ModelTileRun(indices: lower..<upper))
            }
            if a.upperBound < b.upperBound { i += 1 } else { j += 1 }
        }
        return result
    }
}

/// What is left of a tile some of whose models are hidden.
struct ModelTileCut: Equatable {
    /// Every index left, in runs: a model after another is one run.
    let runs: [ModelTileRun]
    /// Another number for another cut of the tile, never 0, which is the
    /// whole tile's: part of the tile's identity as a caster
    /// (`StaticModelCasterKey.cut`), so the shadow map is rendered again
    /// when what is left changes and only then.
    let revision: Int

    /// The runs of the models of `models` that are not in `hidden`, in the
    /// order of `models`, which is the index buffer's.
    static func runs(of models: [ModelTileModelRange], without hidden: Set<String>) -> [ModelTileRun] {
        var runs: [ModelTileRun] = []
        for model in models where hidden.contains(model.id) == false && model.indices.isEmpty == false {
            if let last = runs.last, last.indices.upperBound == model.indices.lowerBound {
                runs[runs.count - 1].indices = last.indices.lowerBound..<model.indices.upperBound
            } else {
                runs.append(ModelTileRun(indices: model.indices))
            }
        }
        return runs
    }
}

/// The cuts of the tiles drawn, kept while the hidden ids stay.
struct ModelTileCuts {
    private struct Entry {
        /// The tile's own ids among the hidden ones.
        let hidden: Set<String>
        let cut: ModelTileCut?
    }

    private var hidden: Set<String> = []
    private var deferred: Set<ObjectIdentifier> = []
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var lastRevision = 0

    /// The frame's hidden ids and the tiles it draws: the cuts of the
    /// others are let go of.
    mutating func update(hidden: Set<String>, drawn: [ModelTileMesh], deferred: Set<ObjectIdentifier> = []) {
        self.hidden = hidden
        self.deferred = deferred
        guard entries.isEmpty == false else { return }
        let identities = Set(drawn.map(ObjectIdentifier.init))
        entries = hidden.isEmpty && deferred.isEmpty ? [:] : entries.filter { identities.contains($0.key) }
    }

    /// Budget exclusions apply only to this mesh. The same id may also
    /// occur in a different zoom covering a neighbouring quarter.
    func excludedIDs(in mesh: ModelTileMesh) -> Set<String> {
        guard deferred.contains(ObjectIdentifier(mesh)), let parts = mesh.partLoad else { return hidden }
        return hidden.isEmpty ? parts.owners : hidden.union(parts.owners)
    }

    /// What the frame draws of a tile, nil for the whole of it. A tile
    /// whose table does not cut it into models (`ModelTileMesh.models`)
    /// draws whole.
    mutating func cut(of mesh: ModelTileMesh) -> ModelTileCut? {
        let hidden = excludedIDs(in: mesh)
        guard hidden.isEmpty == false, mesh.models.isEmpty == false else { return nil }
        let own = mesh.modelIDs.intersection(hidden)
        let identity = ObjectIdentifier(mesh)
        if let entry = entries[identity], entry.hidden == own {
            return entry.cut
        }
        var cut: ModelTileCut?
        if own.isEmpty == false {
            lastRevision += 1
            cut = ModelTileCut(runs: ModelTileCut.runs(of: mesh.models, without: own), revision: lastRevision)
        }
        entries[identity] = Entry(hidden: own, cut: cut)
        return cut
    }
}
