// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Mvt

/// Reads what a polygon feature of a building tile contributes to it:
/// whether it is extruded at all, how tall, and the candidate that records
/// it until the whole tile has been read and `BuildingExtrusionResolver` can
/// tell the outlines from the parts. What the feature is comes as facts
/// (`ImmersiveMapBuildingExtrusion`), and how it draws is the style's
/// (`ExtrusionStyle`): this reader never looks at a tag.
///
/// Stateless across tiles, so one value serves every parse of a map.
struct BuildingFeatureReader {
    /// What a building layer says about its parts before any feature is
    /// read: the ids of the buildings that have parts, and the footprints
    /// of the parts, so an outline that repeats a part is not extruded twice.
    struct PartInfo {
        let partIds: Set<UInt64>
        let footprintSignatures: Set<BuildingFootprintSignature>

        static let none = PartInfo(partIds: [], footprintSignatures: [])
    }

    /// A feature's extrusion, decided once for all of its polygons.
    struct Extrusion {
        let buildingId: UInt64
        let isPart: Bool
        let heights: BuildingExtrusionHeights
        /// The model that stands in for the building, nil for none.
        var modelID: String? = nil
        /// The building's tone (`BuildingExtrusionCandidate.tone`).
        var tone: UInt8 = 0
    }

    private let tileExtent = TileCoordinateSpace.tileExtentDouble

    /// Whether a tile of `zoom` ships its buildings merged into groups, as
    /// the coarser ones do (`BuildingTile.deepestMergedZoom`).
    private func shipsMergedBuildings(tileZoom zoom: Int) -> Bool {
        zoom <= BuildingTile.deepestMergedZoom
    }

    /// One pass over a layer collecting both the part identifiers and the
    /// part footprint signatures of its buildings, so an outline that repeats
    /// a part is not extruded twice. `buildings` are the layer's features as
    /// facts, index-aligned with them.
    func partInfo(geometry: TileLayerGeometry, buildings: [ImmersiveMapBuildingExtrusion]) -> PartInfo {
        guard buildings.contains(where: \.isPart) else { return .none }
        var partIds = Set<UInt64>()
        var signatures = Set<BuildingFootprintSignature>()
        for (featureIndex, feature) in geometry.layer.features.enumerated() {
            let building = buildings[featureIndex]
            guard building.isPart else { continue }
            partIds.insert(building.buildingIdentity ?? feature.id)
            let polygons = geometry.polygons(of: feature)
            for polygon in polygons {
                if let signature = BuildingFootprintSignature(polygon: polygon) {
                    signatures.insert(signature)
                }
            }
        }
        return PartInfo(partIds: partIds, footprintSignatures: signatures)
    }

    /// Whether and how the feature is extruded, nil when nothing of it is
    /// drawn: the facts say it is hidden, nothing says how tall it is, or
    /// the footprint repeats a part of its own building, which on a tile of
    /// merged buildings is read off the footprints instead
    /// (`BuildingExtrusionResolver`).
    func extrusion(feature: MvtDecodedFeature,
                   building: ImmersiveMapBuildingExtrusion,
                   modelID: String? = nil,
                   style: ExtrusionStyle,
                   polygons: MultiPolygon,
                   partInfo: PartInfo,
                   tile: Tile) -> Extrusion? {
        guard building.isHidden == false else {
            return nil
        }
        let buildingId = building.buildingIdentity ?? feature.id
        // A merged group's id is one member's: the rules by id would lay
        // the whole group flat for that member's parts. Each polygon then
        // stands, and the resolver sorts an outline from its parts by
        // their footprints.
        let isMerged = shipsMergedBuildings(tileZoom: tile.z)
        let hasParts = isMerged == false && partInfo.partIds.contains(buildingId)
        // The footprint signature's canonical rotation is O(n^2) in ring
        // vertices; only building-part dedup needs it. Skip it entirely when
        // there are no part signatures to match (always the case for
        // non-building layers), so large landcover/water polygons don't pay
        // the quadratic cost. Result is unchanged: an empty set never matches.
        let matchesPartFootprint = isMerged == false
            && building.isPart == false
            && partInfo.footprintSignatures.isEmpty == false
            && polygons.contains { polygon in
                guard let signature = BuildingFootprintSignature(polygon: polygon) else {
                    return false
                }
                return partInfo.footprintSignatures.contains(signature)
            }
        guard matchesPartFootprint == false,
              (hasParts && building.isPart == false) == false,
              let heights = extrusionHeights(building: building, tileZoom: tile.z, style: style) else {
            return nil
        }
        return Extrusion(buildingId: buildingId, isPart: building.isPart, heights: heights, modelID: modelID)
    }

    /// The candidate for one polygon of an extruded feature, nil for a
    /// polygon with no height or no usable footprint. The extrusion path's
    /// ONE entry into render space: the candidate's rings all flip here.
    /// `quarter` is the quarter of the tile `parsedGeometry` was cut to,
    /// nil for a tile kept whole.
    func candidate(polygon: Polygon,
                   parsedGeometry: ParsePolygon.ParsedGeometry,
                   styleKey: UInt8,
                   extrusion: Extrusion,
                   quarter: Int? = nil) -> BuildingExtrusionCandidate? {
        let heights = extrusion.heights
        guard heights.top > heights.base,
              let footprintSignature = BuildingFootprintSignature(polygon: polygon) else {
            return nil
        }
        return BuildingExtrusionCandidate(styleKey: styleKey,
                                          buildingId: extrusion.buildingId,
                                          isPart: extrusion.isPart,
                                          footprintSignature: footprintSignature,
                                          clippedExterior: TileCoordinateSpace.renderPoints(parsedGeometry.clipped.exterior),
                                          clippedInteriors: parsedGeometry.clipped.interiors.map(TileCoordinateSpace.renderPoints),
                                          roof: parsedGeometry.parsedPolygon,
                                          baseHeight: heights.base,
                                          topHeight: heights.top,
                                          edgeRadius: heights.edgeRadius,
                                          edgeDetail: heights.edgeDetail,
                                          quarter: quarter,
                                          modelID: extrusion.modelID,
                                          tone: extrusion.tone)
    }

    /// After the whole tile is read: resolves the candidates against each
    /// other and builds a mesh for each survivor, marked with the model
    /// that stands in for its building. Returns the survivors, the volumes
    /// the tile draws, and their meshes by style key.
    /// The pieces of a tile kept by quarters are resolved quarter by
    /// quarter: the pieces of one footprint share its id, its signature
    /// and its heights, and would otherwise go as one another's
    /// duplicates.
    func extrudedMeshes(resolving candidates: [BuildingExtrusionCandidate], layered: Bool = false)
        -> (volumes: [BuildingExtrusionCandidate], meshesByStyle: [UInt8: [ParsedExtrudedMesh]]) {
        // The archive already merged each height band and cut out the
        // marked footprints. A block can share one id across thousands
        // of polygons. Only actual buildings need outline/part resolution.
        let individual = layered ? candidates.filter { $0.modelID != nil } : candidates
        var resolved = layered ? candidates.filter { $0.modelID == nil } : []
        if individual.contains(where: { $0.quarter != nil }) {
            for quarter in 0..<TileQuarters.count {
                resolved += BuildingExtrusionResolver.resolveExterior(individual.filter { $0.quarter == quarter })
            }
        } else {
            resolved += BuildingExtrusionResolver.resolveExterior(individual)
        }
        var meshesByStyle: [UInt8: [ParsedExtrudedMesh]] = [:]
        for candidate in resolved {
            if var extrudedMesh = BuildingExtrusionMeshBuilder.build(clippedExterior: candidate.clippedExterior,
                                                                     clippedInteriors: candidate.clippedInteriors,
                                                                     roof: candidate.roof,
                                                                     baseHeight: candidate.baseHeight,
                                                                     topHeight: candidate.topHeight,
                                                                     edgeRadius: candidate.edgeRadius,
                                                                     edgeDetail: candidate.edgeDetail,
                                                                     tileExtent: Float(tileExtent),
                                                                     quarter: candidate.quarter,
                                                                     coveredEdges: candidate.coveredEdges) {
                extrudedMesh.modelID = candidate.modelID
                extrudedMesh.quarter = candidate.quarter
                extrudedMesh.tone = candidate.tone
                meshesByStyle[candidate.styleKey, default: []].append(extrudedMesh)
            }
        }
        return (resolved, meshesByStyle)
    }

    /// The building's heights in tile units at the tile's zoom, from its
    /// facts or the style's fallback height; nil when nothing says
    /// how tall it is.
    func extrusionHeights(building: ImmersiveMapBuildingExtrusion,
                          tileZoom: Int,
                          style: ExtrusionStyle) -> BuildingExtrusionHeights? {
        let fallbackHeight = style.fallbackHeight
        if building.heightMetres == nil && building.baseHeightMetres == nil {
            guard fallbackHeight > 0 else { return nil }
        }

        let resolvedHeight = building.heightMetres ?? fallbackHeight
        guard resolvedHeight > 0 else { return nil }
        let resolvedMinHeight = building.baseHeightMetres ?? 0

        let zoomDelta = tileZoom - style.anchorZoom
        let zoomScale = powf(2.0, Float(zoomDelta))
        let scaledHeight = resolvedHeight * style.heightScale * zoomScale
        let scaledMinHeight = resolvedMinHeight * style.heightScale * zoomScale

        let base = max(0, min(scaledMinHeight, scaledHeight))
        let top = max(scaledHeight, base)
        // The radius in the units the heights take, which are the
        // footprint's: metres scaled as a height is. None where the style
        // rounds nothing at the tile's zoom.
        guard let edgeDetail = BuildingExtrusionMeshBuilder.EdgeDetail(style.edgeDetailByTileZoom[tileZoom] ?? 0) else {
            return BuildingExtrusionHeights(base: base, top: top)
        }
        let edgeRadius = max(0, style.edgeRadius) * style.heightScale * zoomScale
        return BuildingExtrusionHeights(base: base, top: top, edgeRadius: edgeRadius, edgeDetail: edgeDetail)
    }
}
