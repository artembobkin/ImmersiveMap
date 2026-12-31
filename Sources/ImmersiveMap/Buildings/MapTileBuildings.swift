// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat

/// The buildings of a map tile and the models they name, put on the GPU
/// with its ground and let go of with it.
///
/// A map tile keeps its buildings as the source sent them
/// (`PreparedTileCPU.buildingTile`), in the format of a building tile, and
/// they are parsed each time the tile is put on the GPU: a tile's are tens
/// of kilobytes, and what they are parsed into depends on the limits of the
/// frame's parts and on the tiles the app gives the map itself, which the
/// prepared tile on disk knows nothing of.
///
/// The settings' side of it is one value, made anew with them
/// (`TileRenderStore.Preparation`), and read by loads on any thread
/// (`@unchecked Sendable`: nothing in it changes).
struct MapTileBuildings: @unchecked Sendable {
    /// What a map tile stands: its buildings, nil for a tile with none,
    /// and the tag of the app's own tile they came from or with
    /// (`LocalTile.tag`), nil with none of the app's at the address.
    struct Made {
        static let none = Made(buildings: nil, localTag: nil)

        let buildings: BuildingTile?
        let localTag: String?
    }

    let parser: BuildingTileParser
    let partLimits: ImmersiveMapSettings.ModelPartLimits
    let localTiles: any LocalTilesSource
    let device: MTLDevice

    /// Nil for a map without buildings.
    init?(settings: ImmersiveMapSettings, styleRuntime: MapStyleRuntime, localTiles: any LocalTilesSource, device: MTLDevice) {
        guard settings.buildingTiles.source != nil else { return nil }
        parser = BuildingTileParser(mapStyle: styleRuntime)
        partLimits = settings.buildingTiles.partLimits
        self.localTiles = localTiles
        self.device = device
    }

    /// The buildings of `tile` out of its own bytes of them, `source`. A
    /// tile the app gave takes the place of the source's, or, made of a
    /// generated street, adds its models to them. Bytes that cannot be read
    /// leave the ground without their buildings. Throws when the GPU has no
    /// memory for them (`BuildingTileError.allocationFailed`).
    func make(tile: Tile, source: Data) throws -> Made {
        guard tile.z >= BuildingTile.coarsestZoom else { return .none }
        let local = localTiles.tile(tile)
        let generated = try local.flatMap { local in
            local.addsBuildingModels
                ? try read(tile) { try BuildingTile.modelMesh(in: local.data, tile: tile, sourceETag: local.tag, partLimits: partLimits, device: device) }
                : nil
        }
        let data = if let local, local.addsBuildingModels == false { local.data } else { source }
        let buildings = try read(tile) {
            try BuildingTile.make(tile: tile, data: data, generated: generated, sourceETag: local?.tag,
                                  parser: parser, partLimits: partLimits, device: device)
        }
        return Made(buildings: buildings, localTag: local?.tag)
    }

    private func read<Contents>(_ tile: Tile, _ body: () throws -> Contents?) throws -> Contents? {
        do {
            return try body()
        } catch BuildingTileError.allocationFailed {
            throw BuildingTileError.allocationFailed
        } catch {
            BuildingTileNotices.logger.warning("ImmersiveMap: the buildings of tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)) and are not drawn.")
            return nil
        }
    }
}

extension BuildingTile {
    /// A building tile's bytes parsed and put on the GPU, its buildings and
    /// the models it carries, with the `generated` ones beside them. Nil
    /// for a tile with nothing to draw. Throws
    /// `BuildingTileError.allocationFailed` when the GPU has no memory for
    /// it, and any other error for bytes that cannot be read.
    static func make(tile: Tile,
                     data: Data,
                     generated: ModelTileMesh? = nil,
                     sourceETag: String?,
                     parser: BuildingTileParser,
                     partLimits: ImmersiveMapSettings.ModelPartLimits,
                     device: MTLDevice) throws -> BuildingTile? {
        let parsed = data.isEmpty ? nil : try parser.parse(tile: tile, mvtData: data)
        let models = try modelMesh(in: data, tile: tile, sourceETag: sourceETag, partLimits: partLimits, device: device)
        guard parsed != nil || models != nil || generated != nil else { return nil }
        guard let contents = BuildingTile(tile: tile, parsed: parsed, models: models, generated: generated, sourceETag: sourceETag, device: device) else {
            throw BuildingTileError.allocationFailed
        }
        return contents
    }

    /// The models a building tile's bytes carry, nil for none.
    static func modelMesh(in data: Data, tile: Tile, sourceETag: String?,
                                  partLimits: ImmersiveMapSettings.ModelPartLimits, device: MTLDevice) throws -> ModelTileMesh? {
        let fields = try BuildingTileModels.fields(of: data)
        if let bytes = fields.models {
            let decoded = try CompactModelTile(decoding: bytes)
            guard decoded.tile == tile else {
                throw ModelTileFormatError.malformed("the models say they are of \(decoded.tile.z)/\(decoded.tile.x)/\(decoded.tile.y)")
            }
            // An unknown or incomplete optional stream must never hide
            // an otherwise usable painted building.
            var instances: ModelTileInstanceMesh?
            var partLoad: ModelTilePartLoad?
            if let parts = fields.instances {
                do {
                    let data = try ModelTileInstances(decoding: parts, owners: decoded)
                    let load = ModelTilePartLoad(data, in: decoded)
                    partLoad = load
                    if load.canUpload(within: partLimits) && tile.z > BuildingTile.deepestLayeredZoom {
                        instances = try ModelTileInstanceMesh(data, indexCount: decoded.indices.count,
                                                              shadowIndexCount: decoded.shadowIndices.count, device: device)
                    }
                } catch {
                    BuildingTileNotices.logger.warning("ImmersiveMap: using compact buildings for \(tile.z)/\(tile.x)/\(tile.y) (\(String(describing: error), privacy: .public)).")
                }
            }
            if instances == nil { partLoad = partLoad?.painted(in: decoded) }
            do {
                return try ModelTileMesh.make(compact: decoded, instances: instances, partLoad: partLoad,
                                              sourceETag: sourceETag, device: device)
            } catch ModelTileMeshError.allocationFailed {
                throw BuildingTileError.allocationFailed
            }
        }
        return nil
    }
}
