// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Mvt
import simd

/// Reads a line feature into the ribbons its style's passes draw, the
/// decoration stamped along it (the oneway arrows), its road name label,
/// and the places its route signs could stand.
///
/// On the road layer at street zooms the feature takes the separate-road
/// path: its lines come stitched from the layer's
/// `RoadLayerPrecomputation`, its ribbons join the road phases sorted by
/// structure and class, and ends that continue into a neighbouring tile
/// or another road stay hard. Every other line (a
/// boundary, a waterway, a road at an overview zoom) draws as ground or
/// bridge geometry clipped to the tile with no junction knowledge.
///
/// Stateless across tiles: the per-tile clipper and tessellator come in as
/// arguments.
struct LineFeatureReader {
    /// A road label on a fragment cut by the tile edge needs this much line
    /// inside the tile, or the name is left to the neighbour.
    private static let minClippedRoadLabelFragmentLength: Float = 256.0

    private let labelDecisions: TileLabelDecisions
    private let labelsEnabled: Bool
    private let options: TileParseOptions
    /// The style's palette, what a stroke's colour is baked by
    /// (`BakedStyle`).
    private let palette: ImmersiveMapPalette
    private let roadDirectionArrowBuilder = RoadDirectionArrowGeometryBuilder()
    private let tileExtent = Float(TileCoordinateSpace.tileExtentDouble)

    init(labelDecisions: TileLabelDecisions, options: TileParseOptions, palette: ImmersiveMapPalette) {
        self.labelDecisions = labelDecisions
        self.labelsEnabled = options.labelsEnabled
        self.options = options
        self.palette = palette
    }

    func read(feature: MvtDecodedFeature,
              featureIndex: Int,
              attributes: [String: MvtValue],
              facts: ImmersiveMapFeatureFacts,
              style: FeatureStyle,
              geometry: TileLayerGeometry,
              layerName: String,
              tile: Tile,
              roads: RoadLayerContext,
              tools: TileParseTools,
              into result: inout ReadingStageResult) {
        // A line or a road; every other style draws no line geometry. A
        // plain line is a road of one fill stroke with no class.
        guard let style = style.roadStyle else {
            return
        }
        let lineRenderPasses = style.orderedPasses.filter { $0.pass.lineGeometry.lineWidth > 0 }
        if lineRenderPasses.isEmpty {
            return
        }
        let usesSeparateRoadRendering = roads.usesSeparateRoadRendering
        let precomputation = roads.precomputation
        let lineClipper = tools.lineClipper

        // Labels off: no road name is resolved or baked. The
        // switch is prepared-cache identity, so a tile prepared
        // without labels never answers a map that wants them.
        let roadLabelStyle = style.label
        let labelText = labelsEnabled
            ? labelDecisions.roadLabelText(label: facts.label, style: roadLabelStyle)
            : nil
        let routeShields = labelsEnabled
            ? style.shields.map { labelDecisions.renderableRouteShields($0.shields) } ?? []
            : []
        let road = facts.road ?? .ground
        let roadClassPriority = style.classPriority
        let roadStructure = RoadStructureKind(level: style.level, tier: style.tier)
        let roadLayer = road.layer
        let sharedRoadPadding = Float(
            lineRenderPasses.reduce(0.0) { partial, pass in
                max(partial, pass.pass.lineGeometry.lineWidth * 0.5)
            }
        )
        let preparedLines: [PreparedRoadLine]
        if usesSeparateRoadRendering {
            preparedLines = precomputation.linesByFeatureIndex[featureIndex]
        } else {
            let lines = geometry.lines(of: feature)
            var converted: [PreparedRoadLine] = []
            converted.reserveCapacity(lines.count)
            for line in lines {
                let points = RoadLayerPrecomputation.floatPoints(line)
                converted.append(PreparedRoadLine(points: points,
                                                  exactFragments: lineClipper.clip(points: points,
                                                                                   tileExtent: tileExtent)))
            }
            preparedLines = converted
        }
        do {
            for preparedLine in preparedLines {
                let linePoints = preparedLine.points
                let exactClippedFragments = preparedLine.exactFragments
                guard exactClippedFragments.isEmpty == false else {
                    continue
                }
                let sharedPaddedFragments = usesSeparateRoadRendering
                    ? lineClipper.clip(points: linePoints,
                                       tileExtent: tileExtent,
                                       padding: sharedRoadPadding)
                    : []

                for roadPass in lineRenderPasses {
                    let lineRenderPass = roadPass.pass
                    if usesSeparateRoadRendering {
                        result.registerRoadStyle(BakedStyle(pass: lineRenderPass, palette: palette), key: lineRenderPass.key)
                    } else {
                        result.registerStyle(BakedStyle(pass: lineRenderPass, palette: palette), key: lineRenderPass.key, placement: style.placement)
                    }

                    if usesSeparateRoadRendering,
                       appendDecoration(style: style,
                                        pass: roadPass,
                                        fragments: exactClippedFragments,
                                        structure: roadStructure,
                                        layer: roadLayer,
                                        tile: tile,
                                        into: &result) {
                        continue
                    }

                    let padding = Float(lineRenderPass.lineGeometry.lineWidth * 0.5)
                    let paddedFragments = usesSeparateRoadRendering
                        ? sharedPaddedFragments
                        : lineClipper.clip(points: linePoints,
                                           tileExtent: tileExtent,
                                           padding: padding)

                    for fragment in paddedFragments {
                        let renderFragments = RoadDashPattern.fragments(for: fragment,
                                                                        styleData: lineRenderPass.lineGeometry)

                        for renderFragment in renderFragments {
                            let startConnected = usesSeparateRoadRendering
                                && renderFragment.points.first.map {
                                    (precomputation.sharedPointCounts[RoadConnectionPointKey(point: $0)] ?? 0) > 1
                                } == true
                            let endConnected = usesSeparateRoadRendering
                                && renderFragment.points.last.map {
                                    (precomputation.sharedPointCounts[RoadConnectionPointKey(point: $0)] ?? 0) > 1
                                } == true
                            let startBoundaryContinuation = usesSeparateRoadRendering
                                && isRoadBoundaryContinuationEndpoint(renderFragment.points.first)
                            let endBoundaryContinuation = usesSeparateRoadRendering
                                && isRoadBoundaryContinuationEndpoint(renderFragment.points.last)
                            let startContinuation = usesSeparateRoadRendering
                                && (renderFragment.startClipped || startBoundaryContinuation)
                            let endContinuation = usesSeparateRoadRendering
                                && (renderFragment.endClipped || endBoundaryContinuation)
                            let shouldExtendStart = usesSeparateRoadRendering
                                && ((renderFragment.startClipped && shouldExtendClippedRoadEndpoint(renderFragment.points.first))
                                    || (startBoundaryContinuation && shouldExtendRoadBoundaryEndpoint(renderFragment.points.first)))
                            let shouldExtendEnd = usesSeparateRoadRendering
                                && ((renderFragment.endClipped && shouldExtendClippedRoadEndpoint(renderFragment.points.last))
                                    || (endBoundaryContinuation && shouldExtendRoadBoundaryEndpoint(renderFragment.points.last)))

                            // A free end is a genuine end of the line: not a cut that
                            // continues into a neighboring tile, not a shared road
                            // junction, and not sitting on the tile boundary. Free ends
                            // are the ones that may be capped or feathered; every other
                            // cut must stay hard so it meets adjacent geometry flush.
                            let startFree = startContinuation == false
                                && startConnected == false
                                && renderFragment.points.first.map { isPointStrictlyInsideTile($0) } == true
                            let endFree = endContinuation == false
                                && endConnected == false
                                && renderFragment.points.last.map { isPointStrictlyInsideTile($0) } == true
                            // A connected end where the road goes on as another piece
                            // of the same style is rounded off, whatever the style's
                            // cap: the disc fills the wedge two square cuts leave on
                            // the outside of a bend, and its overlap with the next piece
                            // is invisible (`RoadLayerPrecomputation.continuationKeysByPoint`).
                            let startContinuesSameStyle = startConnected
                                && startContinuation == false
                                && isRoadContinuationEndpoint(renderFragment.points.first,
                                                              key: style.key,
                                                              precomputation: precomputation)
                            let endContinuesSameStyle = endConnected
                                && endContinuation == false
                                && isRoadContinuationEndpoint(renderFragment.points.last,
                                                              key: style.key,
                                                              precomputation: precomputation)
                            let startCapRound = (lineRenderPass.lineGeometry.lineCapRound && startFree)
                                || startContinuesSameStyle
                            let endCapRound = (lineRenderPass.lineGeometry.lineCapRound && endFree)
                                || endContinuesSameStyle
                            let styleData = lineRenderPass.lineGeometry

                            if let linePolygon = tools.parseLine.parse(points: renderFragment.points,
                                                                       width: lineRenderPass.lineGeometry.lineWidth,
                                                                       tileExtent: tileExtent,
                                                                       startCapRound: startCapRound,
                                                                       endCapRound: endCapRound,
                                                                       lineJoinRound: styleData.lineJoinRound,
                                                                       featherStart: startFree,
                                                                       featherEnd: endFree,
                                                                       emitsArcLength: lineRenderPass.dashLengthPoints > 0,
                                                                       extendClippedStart: shouldExtendStart,
                                                                       extendClippedEnd: shouldExtendEnd,
                                                                       clipPadding: usesSeparateRoadRendering ? sharedRoadPadding : 0,
                                                                       clipGeometryToTileBounds: usesSeparateRoadRendering == false,
                                                                       // A road bucket ribbon of a flat-era tile is
                                                                       // extruded on the GPU to its width on screen; a
                                                                       // sphere-era tile keeps the baked ribbon, which
                                                                       // the grid split and the sphere projection need.
                                                                       deferredExtrusion: usesSeparateRoadRendering
                                                                           && GroundGeometrySubdivider.step(forTileZoom: tile.z) == nil,
                                                                       // On a relief the ribbon takes a row at every
                                                                       // grid crossing, as the ground takes a vertex.
                                                                       subdivisionStep: options.reliefSubdivisionStep(tileZoom: tile.z)) {
                                if usesSeparateRoadRendering {
                                    result.appendRoad(linePolygon,
                                                      key: lineRenderPass.key,
                                                      structureKind: roadStructure,
                                                      layer: roadLayer,
                                                      classPriority: roadClassPriority,
                                                      passRole: roadPass.role)
                                } else {
                                    result.appendGround(linePolygon, key: lineRenderPass.key, placement: style.placement)
                                }
                            }
                        }
                    }
                }

                if let shieldStyle = style.shields, routeShields.isEmpty == false {
                    let group = routeShields.map(\.text).joined(separator: " ")
                    for fragment in exactClippedFragments {
                        for point in RouteShieldPlacement.candidatePoints(along: fragment.points,
                                                                          tileExtent: tileExtent) {
                            result.routeShieldCandidates.append(RouteShieldCandidate(shields: routeShields,
                                                                                     style: shieldStyle,
                                                                                     styleKey: Int(style.key),
                                                                                     position: point,
                                                                                     group: group))
                        }
                    }
                }

                if let labelText,
                   let roadLabelStyle {
                    for fragment in exactClippedFragments {
                        guard shouldIncludeRoadLabelFragment(fragment) else {
                            continue
                        }
                        let path = linePath(points: fragment.points)
                        if path.count >= 2 {
                            result.roadTextLabels.append(ParsedRoadTextLabel(text: labelText,
                                                                             path: path,
                                                                             tile: tile,
                                                                             featureId: feature.id,
                                                                             hasFeatureId: feature.hasID,
                                                                             layerName: layerName,
                                                                             textStyle: roadLabelStyle))
                        }
                    }
                }
            }
        }
    }

    /// The route signs of the tile's roads as point labels, once every
    /// road is read: the candidates `RouteShieldPlacement` keeps, each a
    /// label that draws its signs, keyed by the tile and the place.
    func appendRouteShieldLabels(tile: Tile, into result: inout ReadingStageResult) {
        for candidate in RouteShieldPlacement.select(result.routeShieldCandidates, tileExtent: tileExtent) {
            let anchor = SIMD2(Int16(clamping: Int(candidate.position.x.rounded())),
                               Int16(clamping: Int(candidate.position.y.rounded())))
            var style = candidate.style
            style.shields = candidate.shields
            let textStyle = LabelTextStyle(key: candidate.styleKey,
                                           fillColor: candidate.shields[0].appearance.textColor,
                                           strokeColor: candidate.shields[0].appearance.textColor,
                                           haloEm: 0,
                                           sizePoints: style.sizePoints,
                                           weight: style.weight)
            result.textLabels.append(ParsedTextLabel(text: candidate.group,
                                                     position: anchor,
                                                     key: labelDecisions.routeShieldKey(tile: tile,
                                                                                        text: candidate.group,
                                                                                        anchor: anchor),
                                                     sortKey: style.rank,
                                                     collisionPriority: style.collisionRank,
                                                     textStyle: textStyle,
                                                     minCameraZoom: style.minCameraZoom,
                                                     routeShields: style))
        }
        result.routeShieldCandidates.removeAll()
    }

    /// The decoration a pass stamps along the feature's exact fragments on
    /// the separate-road path, appended in place: under the detail pass
    /// the oneway arrows. Returns false when the pass draws the plain
    /// ribbon instead.
    private func appendDecoration(style: RoadStyle,
                                  pass roadPass: RoadStyle.Pass,
                                  fragments: [ClippedLineFragment],
                                  structure: RoadStructureKind,
                                  layer: Int,
                                  tile: Tile,
                                  into result: inout ReadingStageResult) -> Bool {
        let pass = roadPass.pass
        // On a relief a decoration is cut at the grid like the ground, so
        // it lies on the relief as the ground does.
        let reliefStep = options.reliefSubdivisionStep(tileZoom: tile.z).map { Int($0.rounded()) }
        func append(_ polygons: [ParsedPolygon]) {
            for var polygon in polygons {
                if let reliefStep {
                    polygon = GroundGeometrySubdivider.subdivide(polygon, step: reliefStep)
                }
                result.appendRoad(polygon,
                                  key: pass.key,
                                  structureKind: structure,
                                  layer: layer,
                                  classPriority: style.classPriority,
                                  passRole: roadPass.role)
            }
        }
        switch style.decoration {
        case .onewayArrow(let arrow) where roadPass.role == .detail:
            for fragment in fragments {
                append(roadDirectionArrowBuilder.buildPolygons(
                    points: fragment.points,
                    lineWidth: Float(pass.lineGeometry.lineWidth),
                    arrow: arrow
                ))
            }
            return true
        case .none, .onewayArrow:
            return false
        }
    }

    private func linePath(points: [SIMD2<Float>]) -> [SIMD2<Int16>] {
        points.map { point in
            let clampedX = min(max(point.x, 0.0), tileExtent)
            let clampedY = min(max(point.y, 0.0), tileExtent)
            return SIMD2(Int16(clamping: Int(clampedX.rounded())),
                         Int16(clamping: Int(clampedY.rounded())))
        }
    }

    private func isPointStrictlyInsideTile(_ point: SIMD2<Float>) -> Bool {
        point.x > 0.0 &&
        point.x < tileExtent &&
        point.y > 0.0 &&
        point.y < tileExtent
    }

    private func isRoadContinuationEndpoint(_ point: SIMD2<Float>?,
                                            key: UInt8,
                                            precomputation: RoadLayerPrecomputation) -> Bool {
        guard let point else {
            return false
        }
        return precomputation.continuationKeysByPoint[RoadConnectionPointKey(point: point)]?.contains(key) == true
    }

    private func isRoadBoundaryContinuationEndpoint(_ point: SIMD2<Float>?) -> Bool {
        guard let point else {
            return false
        }
        return LineClipper.isOnTileBoundary(point, tileExtent: tileExtent)
    }

    private func shouldExtendRoadBoundaryEndpoint(_ point: SIMD2<Float>?) -> Bool {
        guard let point else {
            return false
        }

        let epsilon: Float = 0.0001
        return abs(point.x - tileExtent) <= epsilon || abs(point.y - tileExtent) <= epsilon
    }

    private func shouldExtendClippedRoadEndpoint(_ point: SIMD2<Float>?) -> Bool {
        guard let point else {
            return false
        }

        return point.x > tileExtent || point.y > tileExtent
    }

    private func shouldIncludeRoadLabelFragment(_ fragment: ClippedLineFragment) -> Bool {
        guard fragment.points.count >= 2 else {
            return false
        }

        let isEdgeClipped = fragment.startClipped || fragment.endClipped
        guard isEdgeClipped else {
            return true
        }

        return Self.polylineLength(fragment.points) >= Self.minClippedRoadLabelFragmentLength
    }

    /// The length of a polyline in tile units.
    private static func polylineLength(_ points: [SIMD2<Float>]) -> Float {
        guard points.count >= 2 else {
            return 0
        }
        var totalLength: Float = 0
        for index in 1..<points.count {
            totalLength += simd_length(points[index] - points[index - 1])
        }
        return totalLength
    }
}
