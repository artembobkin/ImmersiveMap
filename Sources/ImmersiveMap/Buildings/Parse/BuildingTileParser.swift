// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Mvt
import simd

/// A building tile parsed on the CPU: its mesh and its roofs.
struct ParsedBuildingTile {
    let tile: Tile
    let mesh: DrawingExtrudedBytes
    let roofs: BuildingRoofs
    /// The style lays the buildings flat: they draw on the ground at every
    /// zoom, cast nothing and carry no label.
    let isFlat: Bool
}

/// Turns the bytes of one building tile into a `ParsedBuildingTile`.
///
/// The format is the engine's own (`ImmersiveMapBuildingTileSource`), so its
/// tags are read here and by no schema. How a building draws is the map
/// style's, asked for each feature as for any feature of the map's tiles
/// (`FeatureStyle.extrusion`). A style that answers a fill has its
/// buildings laid flat, every footprint at one height, and any other answer
/// leaves the building out.
///
/// A tile coarser than the deepest (`BuildingTile.deepestZoom`) keeps its
/// buildings cell by cell, each cut at the cells' edges as the finer tiles of
/// those squares cut theirs (`BuildingTileCells`).
///
/// One parser serves every parse of a map, from any thread: it holds
/// nothing per tile (`@unchecked Sendable`: the style is a value that only
/// answers).
struct BuildingTileParser: @unchecked Sendable {
    static let layerName = "buildings"
    /// The height of the buildings a style lays flat, in tile units: one
    /// for all, so a volume inside another is found hidden and left out.
    private static let flatHeight: Float = 64

    private let mapStyle: MapStyleRuntime
    private let reader = BuildingFeatureReader()

    init(mapStyle: MapStyleRuntime) {
        self.mapStyle = mapStyle
    }

    /// What a feature's tags say of it. A tag of another name or of another
    /// type is passed over.
    static func building(of properties: [String: MvtValue]) -> (facts: ImmersiveMapBuildingExtrusion, modelID: String?) {
        let facts = ImmersiveMapBuildingExtrusion(heightMetres: properties["height"]?.metresValue,
                                                  baseHeightMetres: properties["min_height"]?.metresValue,
                                                  isPart: properties["kind"]?.stringValue == "building_part")
        // What stands in for the building: a model of the tile's own
        // (`model`), or an object of the roads' tiles (`bridge`). The
        // building is left out while either is drawn.
        let modelID = properties["model"]?.stringValue ?? properties["bridge"]?.stringValue
        return (facts, modelID?.isEmpty == false ? modelID : nil)
    }

    /// A building's tone, 1 to 8, by its source identity, before the
    /// feature is cut into cells: the same for every copy of it and at
    /// every zoom. A part takes its parent's where the source names it.
    /// A building the data colours keeps the style's colour, 0, and so
    /// does one with no identity.
    static func buildingTone(id: UInt64, properties: [String: MvtValue]) -> UInt8 {
        for key in ["color", "colour", "building:colour", "building:color"] where properties[key] != nil {
            return 0
        }
        let named = [properties["parent_id"]?.uint64Value, properties["building_id"]?.uint64Value]
            .compactMap { $0 }
            .first { $0 > 0 }
        let identity = named ?? id
        return identity == 0 ? 0 : 1 + UInt8((identity &* 0x9E37_79B9_7F4A_7C15) >> 61)
    }

    /// The cells of `depth` the polygon may have a piece in.
    private static func cells(of polygon: Polygon, depth: Int) -> [Int] {
        guard let first = polygon.exteriorRing.first else { return [] }
        var minimum = SIMD2<Float>(Float(first.x), Float(first.y))
        var maximum = minimum
        for point in polygon.exteriorRing {
            minimum = simd_min(minimum, SIMD2<Float>(Float(point.x), Float(point.y)))
            maximum = simd_max(maximum, SIMD2<Float>(Float(point.x), Float(point.y)))
        }
        return BuildingTileCells.cells(depth: depth, minimum: minimum, maximum: maximum)
    }

    /// The tile's buildings, nil for a tile with none to draw.
    func parse(tile: Tile, mvtData: Data) throws -> ParsedBuildingTile? {
        let decoded = try MvtTileDecoder.decode(data: mvtData)
        let tools = TileParseTools()
        let extent = TileCoordinateSpace.tileExtent
        let cellDepth = BuildingTileCells.depth(tileZoom: tile.z)
        var candidates: [BuildingExtrusionCandidate] = []
        var outlineIDs = Set<UInt64>()
        var styles: [UInt8: TilePolygonStyle] = [:]
        var isFlat = false

        for layer in decoded.layers where layer.name == Self.layerName {
            let geometry = TileLayerGeometry(layer: layer, data: decoded.sourceData)
            let properties = decoded.sourceData.withUnsafeBytes { bytes in
                layer.features.map { MvtAttributeDecoder.attributes(of: $0, in: layer, bytes: bytes) }
            }
            let buildings = properties.map(Self.building(of:))
            // Merged features use footprint coverage, never an individual part id.
            let partInfo: BuildingFeatureReader.PartInfo = tile.z <= BuildingTile.deepestMergedZoom
                ? .none : reader.partInfo(geometry: geometry, buildings: buildings.map(\.facts))
            for (index, feature) in layer.features.enumerated() where feature.type == .polygon {
                var (facts, modelID) = buildings[index]
                let extrusion: ExtrusionStyle
                var parts = partInfo
                switch mapStyle.makeStyle(data: DetFeatureStyleData(layerName: layer.name,
                                                                    properties: properties[index],
                                                                    tile: tile,
                                                                    facts: .building(facts),
                                                                    geometryType: feature.type)) {
                case .extrusion(let style):
                    extrusion = style
                case .fill(let fill):
                    // Flat, an outline and its parts are so many footprints
                    // of one height.
                    isFlat = true
                    extrusion = ExtrusionStyle(key: fill.key,
                                               color: fill.color,
                                               anchorZoom: tile.z,
                                               fallbackHeight: Self.flatHeight)
                    facts = ImmersiveMapBuildingExtrusion()
                    parts = .none
                default:
                    continue
                }
                if facts.isPart == false, feature.id != 0 {
                    outlineIDs.insert(feature.id)
                }
                let polygons = geometry.polygons(of: feature)
                guard var volume = reader.extrusion(feature: feature,
                                                    building: facts,
                                                    modelID: modelID,
                                                    style: extrusion,
                                                    polygons: polygons,
                                                    partInfo: parts,
                                                    tile: tile) else {
                    continue
                }
                // One table and one draw a tile. The tone is chosen before
                // the feature is cut, its cells among the cuts.
                if extrusion.variesByBuilding, modelID == nil {
                    volume.tone = Self.buildingTone(id: volume.buildingId, properties: properties[index])
                }
                styles[extrusion.key] = BakedStyle(extrusion: extrusion, palette: mapStyle.palette).tableEntry
                for polygon in polygons {
                    for cell in cellDepth > 0 ? Self.cells(of: polygon, depth: cellDepth).map(Optional.some) : [nil] {
                        let piece = if let cell {
                            tools.parsePolygon.parseGeometry(polygon: polygon,
                                                             tileExtent: extent,
                                                             within: BuildingTileCells.square(of: cell, depth: cellDepth))
                        } else {
                            tools.parsePolygon.parseGeometry(polygon: polygon, tileExtent: extent)
                        }
                        if let piece,
                           let candidate = reader.candidate(polygon: polygon,
                                                            parsedGeometry: piece,
                                                            styleKey: extrusion.key,
                                                            extrusion: volume,
                                                            cell: cell) {
                            candidates.append(candidate)
                        }
                    }
                }
            }
        }

        // Only once every feature is read: an outline can come after its
        // parts.
        let (volumes, meshesByStyle) = reader.extrudedMeshes(
            resolving: candidates, cellDepth: cellDepth, layered: tile.z <= BuildingTile.deepestLayeredZoom && !isFlat)
        let mesh = BuildingMeshPacking.pack(meshesByStyle: meshesByStyle, styles: styles, cellDepth: cellDepth)
        guard mesh.indices.isEmpty == false else {
            return nil
        }
        var tops: [UInt64: Float] = [:]
        for candidate in candidates {
            tops[candidate.buildingId] = max(tops[candidate.buildingId] ?? 0, candidate.topHeight)
        }
        return ParsedBuildingTile(tile: tile,
                                  mesh: mesh,
                                  roofs: BuildingRoofs(tops: tops,
                                                       outlineIDs: outlineIDs,
                                                       lookup: BuildingRoofLookup(candidates: volumes)),
                                  isFlat: isFlat)
    }
}
