// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

package struct DebugOverlayCoordinateLines: Equatable {
    package let zoom: String
    package let latLon: String
}

/// What the debug panel shows right now, so a frame builds only that: the
/// panel is in step with every rendered frame, one to one, and the frame
/// pays for one tab's data, not the whole panel's.
package struct DebugOverlayHUDContentRequest: OptionSet, Sendable, Equatable {
    package let rawValue: UInt8

    package init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// The camera's lines and the frame's diagnostics.
    package static let stats = DebugOverlayHUDContentRequest(rawValue: 1 << 0)
    /// The loader's status, the tile cards and the coverage map.
    package static let tiles = DebugOverlayHUDContentRequest(rawValue: 1 << 1)
    /// The terrain store's status, the terrain cards and their map.
    package static let relief = DebugOverlayHUDContentRequest(rawValue: 1 << 2)
    /// The building tiles and their geometry (`DebugOverlayBuildingTiles`).
    package static let buildings = DebugOverlayHUDContentRequest(rawValue: 1 << 3)
    package static let all: DebugOverlayHUDContentRequest = [.stats, .tiles, .relief, .buildings]
}

package struct DebugOverlayHUDSnapshot: Equatable {
    package let coordinateLines: DebugOverlayCoordinateLines
    package private(set) var diagnosticsLines: [String]
    package let tileLoadingStatusLines: [String]
    package let tileLoadingStatusTiles: [TileLoadingStatusTileSnapshot]
    package let coordinateScale: Float
    package let diagnosticsScale: Float
    package let leftPadding: Float
    package let topPadding: Float
    package let sectionSpacing: Float
    package let textColor: SIMD3<Float>
    /// The planning zoom as a number (`FrameContext.planningZoom`), for the
    /// controls that read a value off a zoom curve (the ground fog group),
    /// which the frame reads at that zoom.
    package var cameraZoom: Double = 0
    /// The camera's own zoom as a number, for the zoom badge
    /// (`DebugOverlayZoomBadge`), which shows it beside `cameraZoom`.
    package var zoom: Double = 0
    /// The compass direction the camera looks in, in degrees clockwise
    /// from north (`DebugOverlaySunDial.viewAzimuthDegrees`): the sun
    /// picker turns with it.
    package var viewAzimuthDegrees: Double = 0
    /// The frame's tile coverage from above, for the panel's coverage map.
    package var tileCoverage: DebugOverlayTileCoverage? = nil
    /// The terrain store's status (`GroundReliefStatusSnapshot`), nil with
    /// the relief off or its tab not shown.
    package var reliefStatus: GroundReliefStatusSnapshot? = nil
    /// The terrain from above, for the relief tab's map.
    package var reliefCoverage: DebugOverlayReliefCoverage? = nil
    /// The frame's building tiles, nil with their tab not shown or on a map
    /// without a source of buildings.
    package var buildingTiles: DebugOverlayBuildingTiles? = nil
    /// The camera section stays the same across ticks of a cached scene.
    var cameraDebugLines: [String] = []

    func replacingDiagnostics(_ diagnostics: FrameDiagnostics) -> Self {
        var copy = self
        copy.diagnosticsLines = DebugOverlayRenderer.makeOverlayDiagnosticsTextLines(
            cameraDebugLines: cameraDebugLines, diagnostics: diagnostics)
        return copy
    }

    /// The same frame snapshot with the tile list read again from the
    /// reporter: what the panel applies between frames.
    package func replacingTileLoadingStatus(_ tileLoadingStatus: TileLoadingStatusSnapshot?) -> DebugOverlayHUDSnapshot {
        DebugOverlayHUDSnapshot(coordinateLines: coordinateLines,
                                diagnosticsLines: diagnosticsLines,
                                tileLoadingStatusLines: tileLoadingStatus?.lines ?? [],
                                tileLoadingStatusTiles: tileLoadingStatus?.tiles ?? [],
                                coordinateScale: coordinateScale,
                                diagnosticsScale: diagnosticsScale,
                                leftPadding: leftPadding,
                                topPadding: topPadding,
                                sectionSpacing: sectionSpacing,
                                textColor: textColor,
                                cameraZoom: cameraZoom,
                                zoom: self.zoom,
                                viewAzimuthDegrees: viewAzimuthDegrees,
                                tileCoverage: tileCoverage,
                                reliefStatus: reliefStatus,
                                reliefCoverage: reliefCoverage,
                                buildingTiles: buildingTiles,
                                cameraDebugLines: cameraDebugLines)
    }

    static func make(settings: ImmersiveMapSettings.DebugSettings,
                     zoom: Double,
                     planningZoom: Double? = nil,
                     viewAzimuthDegrees: Double = 0,
                     latitude: Double,
                     longitude: Double,
                     cameraDebugLines: [String],
                     diagnostics: FrameDiagnostics?,
                     tileLoadingStatus: TileLoadingStatusSnapshot? = nil,
                     tileCoverage: DebugOverlayTileCoverage? = nil,
                     reliefStatus: GroundReliefStatusSnapshot? = nil,
                     reliefCoverage: DebugOverlayReliefCoverage? = nil,
                     buildingTiles: DebugOverlayBuildingTiles? = nil,
                     content: DebugOverlayHUDContentRequest = .all) -> DebugOverlayHUDSnapshot? {
        guard settings.enableDebugPanel else {
            return nil
        }

        let coordinateLines = DebugOverlayRenderer.makeCoordinateTextLines(zoom: zoom,
                                                                           latitude: latitude,
                                                                           longitude: longitude)
        let tileLoadingStatus = content.contains(.tiles) ? tileLoadingStatus : nil
        return DebugOverlayHUDSnapshot(
            coordinateLines: DebugOverlayCoordinateLines(zoom: coordinateLines.zoom,
                                                        latLon: coordinateLines.latLon),
            diagnosticsLines: content.contains(.stats)
                ? DebugOverlayRenderer.makeOverlayDiagnosticsTextLines(cameraDebugLines: cameraDebugLines,
                                                                       diagnostics: diagnostics)
                : [],
            tileLoadingStatusLines: tileLoadingStatus?.lines ?? [],
            tileLoadingStatusTiles: tileLoadingStatus?.tiles ?? [],
            coordinateScale: settings.coordinateScale,
            diagnosticsScale: settings.diagnosticsScale,
            leftPadding: settings.leftPadding,
            topPadding: settings.topPadding,
            sectionSpacing: settings.sectionSpacing,
            textColor: settings.textColor,
            cameraZoom: planningZoom ?? zoom,
            zoom: zoom,
            viewAzimuthDegrees: viewAzimuthDegrees,
            tileCoverage: content.contains(.tiles) ? tileCoverage : nil,
            reliefStatus: content.contains(.relief) ? reliefStatus : nil,
            reliefCoverage: content.contains(.relief) ? reliefCoverage : nil,
            buildingTiles: content.contains(.buildings) ? buildingTiles : nil,
            cameraDebugLines: content.contains(.stats) ? cameraDebugLines : []
        )
    }

    /// The frame's snapshot for the panel's `content`: the rest is left
    /// empty and never built.
    /// The compass direction the camera looks in, in degrees clockwise
    /// from north, 0 to 360: the camera turned by `bearingRadians` sees
    /// the world rotated by it (`ZoomAnchorMath`), so its view is the
    /// bearing's opposite turn. What the panel's sun picker turns its
    /// disc by (`DebugOverlaySunDial`).
    package static func viewAzimuthDegrees(bearingRadians: Double) -> Double {
        let degrees = (-bearingRadians * 180 / .pi).truncatingRemainder(dividingBy: 360)
        return degrees < 0 ? degrees + 360 : degrees
    }

    static func make(settings: ImmersiveMapSettings.DebugSettings,
                     frameContext: FrameContext,
                     diagnostics: FrameDiagnostics?,
                     tileLoadingStatus: TileLoadingStatusSnapshot? = nil,
                     buildingTileStore: BuildingTileStore? = nil,
                     residentTiles: () -> [Tile: MetalTile] = { [:] },
                     content: DebugOverlayHUDContentRequest = .all) -> DebugOverlayHUDSnapshot? {
        let cameraPosition = frameContext.mapCameraState.cameraPosition()
        var reliefStatus = content.contains(.relief) ? frameContext.services.groundRelief?.statusSnapshot() : nil
        reliefStatus?.surroundings = frameContext.terrainSurroundings
        let buildingTileStore = content.contains(.buildings) ? buildingTileStore : nil
        let viewCoverage = content.contains(.tiles) || reliefStatus != nil || buildingTileStore != nil
            ? DebugOverlayTileCoverage.make(frameContext: frameContext) : nil
        return make(settings: settings,
                    zoom: frameContext.mapCameraState.zoom,
                    planningZoom: frameContext.planningZoom,
                    viewAzimuthDegrees: viewAzimuthDegrees(bearingRadians: Double(frameContext.mapCameraState.bearing)),
                    latitude: cameraPosition.latitudeDegrees,
                    longitude: cameraPosition.longitudeDegrees,
                    cameraDebugLines: content.contains(.stats) ? makeCameraDebugLines(frameContext: frameContext) : [],
                    diagnostics: diagnostics,
                    tileLoadingStatus: tileLoadingStatus,
                    tileCoverage: content.contains(.tiles) ? viewCoverage : nil,
                    reliefStatus: reliefStatus,
                    reliefCoverage: reliefStatus.flatMap { status in
                        viewCoverage.map { DebugOverlayReliefCoverage.make(status: status, view: $0) }
                    },
                    buildingTiles: buildingTileStore.flatMap { store in
                        viewCoverage.map { DebugOverlayBuildingTiles.make(frameContext: frameContext, resident: residentTiles(), store: store, view: $0) }
                    },
                    content: content)
    }

    private static func makeCameraDebugLines(frameContext: FrameContext) -> [String] {
        let cameraState = frameContext.mapCameraState
        let pitchDegrees = Double(cameraState.pitch) * 180.0 / Double.pi
        let bearingDegrees = Double(cameraState.bearing) * 180.0 / Double.pi
        let surface = frameContext.renderSurfaceMode == .spherical ? "globe" : "flat"
        let viewport = frameContext.viewport
        let eye = frameContext.cameraEye
        let placeTiles = frameContext.state[TilePlacementState.self].placeTilesContext.tilePlacements
        let sourceZoomCounts = zoomCountsLine(title: "srcZ", tiles: placeTiles.map { $0.metalTile.tile })
        let targetZoomCounts = zoomCountsLine(title: "targetZ", tiles: placeTiles.map { $0.placeIn.tile })

        // One value a line, so a reader finds the one they watch.
        var lines = [
            "camera z:\(format(cameraState.zoom))",
            "planning z:\(format(frameContext.planningZoom))",
            "animated z:\(format(frameContext.animatedZoom))",
            "pitch:\(format(pitchDegrees))",
            "bearing:\(format(bearingDegrees))",
            "surface:\(surface)",
            "transition:\(format(Double(frameContext.transition)))",
            "viewport:\(Int(viewport.x))x\(Int(viewport.y))",
            "eye x:\(format(Double(eye.x)))",
            "eye y:\(format(Double(eye.y)))",
            "eye z:\(format(Double(eye.z)))"
        ]
        lines += reliefLines(frameContext: frameContext)
        if let report = frameContext.terrainFollowReport, frameContext.renderSurfaceMode == .flat {
            lines += ["follow:\(report.path.rawValue)",
                      "arm:\(format(report.armMetres))m",
                      "clear:\(format(report.clearedZoomDelta))"]
        }
        lines += [
            ringRulesLine(frameContext.visibleContent.flatRingBands),
            targetZoomCounts,
            sourceZoomCounts
        ]
        return lines
    }

    /// The ground relief under the camera: the terrain under the point it
    /// looks at, the datum the relief is drawn from, and the eye's own
    /// altitude over the sea in the terrain's metres as drawn, which a pan
    /// over the relief keeps (`CameraTerrainFollow`). Empty without a
    /// relief or off the flat map.
    private static func reliefLines(frameContext: FrameContext) -> [String] {
        guard let relief = frameContext.services.groundRelief,
              frameContext.renderSurfaceMode == .flat else {
            return []
        }
        let centre = frameContext.mapCameraState.centerWorldMercator
        let latitude = ImmersiveMapProjection.latitude(fromNormalizedWorldY: centre.y)
        let unitsPerMetre = ImmersiveMapProjection.worldUnitsPerMeter(latitudeRadians: latitude,
                                                                      renderMapSize: frameContext.flatRenderState.renderMapSize)
        let eyeHeightMetres = Double(frameContext.cameraEye.z) / unitsPerMetre
        let state = relief.isActive ? "on" : "off"
        let terrainZoom = relief.terrainZoom(forTargetZoom: frameContext.visibleContent.tileZoomLevel)
        let strength = relief.strength(atNormalizedWorld: centre, terrainZoom: terrainZoom).map { Double($0) }
        return ["relief:\(state)",
                "datum:\(format(Double(relief.datumMetres)))m",
                "eye alt:\(format(Double(relief.datumMetres) + eyeHeightMetres))m",
                "eye height:\(format(eyeHeightMetres))m",
                "strength:x\(strength.map(format) ?? "-")"]
    }

    /// The ring rules as the frame resolved them on either surface,
    /// nearest first: each band's zoom, last ring and tile count. "rules:
    /// none" for a frame with no coverage.
    static func ringRulesLine(_ bands: [FlatRingBand]) -> String {
        guard bands.isEmpty == false else { return "rules: none" }
        let entries = bands.map { band in
            "z\(band.zoom) \u{2264}\(band.distance) (\(band.tileCount))"
        }
        return "rules: " + entries.joined(separator: " / ")
    }

    private static func zoomCountsLine(title: String, tiles: [Tile]) -> String {
        let counts = Dictionary(grouping: tiles, by: \.z)
            .mapValues(\.count)
            .sorted { $0.key < $1.key }
            .map { "z\($0.key):\($0.value)" }
            .joined(separator: " ")
        return "\(title): \(counts.isEmpty ? "none" : counts)"
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }
}
