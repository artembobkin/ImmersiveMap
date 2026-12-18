// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
@testable import ImmersiveMap

// The settings a test starts from. The engine holds no setting in code, so
// a test takes them where a map does, from the day's style file the engine
// ships, and changes what it checks.

extension ImmersiveMapSettings {
    /// The settings of the day's style file (`ImmersiveMapStyleFile.day`),
    /// read once. A test that cannot read the engine's own file has
    /// nothing to test with, so the read is not allowed to fail.
    static let day: ImmersiveMapSettings = {
        do {
            return try ImmersiveMapSettings(styleFile: .day)
        } catch {
            fatalError("The day's style file does not load: \(error)")
        }
    }()

    /// The settings of the night's style file (`ImmersiveMapStyleFile.night`).
    static let night: ImmersiveMapSettings = {
        do {
            return try ImmersiveMapSettings(styleFile: .night)
        } catch {
            fatalError("The night's style file does not load: \(error)")
        }
    }()

    /// The day's map laid flat: the ground relief off, whatever the file
    /// has it as. What a test of the map on the plane starts from (the
    /// parse of a tile, its fills, roads and labels), so the flattening
    /// and the roads' rows at the grid that the relief brings stay out of
    /// what it checks.
    static var dayWithoutRelief: ImmersiveMapSettings {
        ImmersiveMapSettings.day.groundRelief(isEnabled: false)
    }
}

extension ProtomapsBasemapTheme {
    /// The theme of the day's style file.
    static let day: ProtomapsBasemapTheme = {
        guard let theme = ImmersiveMapSettings.day.mapStyle.basemapTheme else {
            fatalError("The day's style file draws another style than the built-in one")
        }
        return theme
    }()
}

extension ProtomapsBasemapMapStyle {
    /// The built-in style in the day's theme.
    static let day = ProtomapsBasemapMapStyle(theme: .day)
}

/// A value with a few of its fields changed: how a test states the one
/// group of settings it checks, the rest as the day's file has them.
func changed<Value>(_ value: Value, _ change: (inout Value) -> Void) -> Value {
    var value = value
    change(&value)
    return value
}

/// What a frame reads of a style besides its palette, for the styles the
/// tests write: a style states all of it, and a test's style that is about
/// something else (a label, a road) takes the day's.
extension ImmersiveMapVectorTileStyle {
    var baseColors: ImmersiveMapBaseColors { ProtomapsBasemapTheme.day.baseColors }
    var hillshade: ImmersiveMapHillshade { ProtomapsBasemapTheme.day.hillshade }
    var terrainOcclusion: ImmersiveMapTerrainOcclusion { ProtomapsBasemapTheme.day.terrainOcclusion }
    var treePalette: ImmersiveMapTreePalette { ProtomapsBasemapTheme.day.treePalette(of: .broadleaf) }
    var labelOpacity: ImmersiveMapLabelOpacity { ProtomapsBasemapTheme.day.labelOpacity }
}

extension ImmersiveMapSettings.CameraSettings.Bounds {
    /// The elastic edge the tests of the camera's bounds were written
    /// against.
    static let testElasticEdge = EdgeBehavior.elastic(maximumStretch: 200, pullHalfLife: 0.35, pullProgression: 2)

    /// Bounds with a pull for a test that states none of its own: the
    /// day's file has no bounds to take one from.
    static func pulled(southWest: GeoCoordinate,
                       northEast: GeoCoordinate,
                       pullZoomRange: ClosedRange<Double> = 1...2,
                       pullCurve: PullCurve = .easeInOut,
                       edgeBehavior: EdgeBehavior = testElasticEdge) -> Self {
        Self(southWest: southWest,
             northEast: northEast,
             pullZoomRange: pullZoomRange,
             pullCurve: pullCurve,
             edgeBehavior: edgeBehavior)
    }
}

// The scale helpers of the camera position take the map's globe scale. A
// test of the scale reads the day's, as a map of the day's file does.
extension ImmersiveMapCameraPosition {
    private static var dayGlobeRadiusScale: Double {
        ImmersiveMapSettings.day.presentation.globeRadiusScale
    }

    static func metersPerPoint(zoom: Double, latitudeDegrees: Double, viewHeight: Double) -> Double {
        metersPerPoint(zoom: zoom,
                       latitudeDegrees: latitudeDegrees,
                       viewHeight: viewHeight,
                       globeRadiusScale: dayGlobeRadiusScale)
    }

    static func zoom(metersPerPoint: Double, latitudeDegrees: Double, viewHeight: Double) -> Double? {
        zoom(metersPerPoint: metersPerPoint,
             latitudeDegrees: latitudeDegrees,
             viewHeight: viewHeight,
             globeRadiusScale: dayGlobeRadiusScale)
    }

    static func fitting(center: GeoCoordinate,
                        radiusMeters: Double,
                        viewSize: CGSize,
                        padding: ImmersiveMapCameraPadding = .zero,
                        bearing: Float = 0,
                        pitch: Float = 0) -> ImmersiveMapCameraPosition? {
        fitting(center: center,
                radiusMeters: radiusMeters,
                viewSize: viewSize,
                padding: padding,
                bearing: bearing,
                pitch: pitch,
                globeRadiusScale: dayGlobeRadiusScale)
    }

    static func fitting(southWest: GeoCoordinate,
                        northEast: GeoCoordinate,
                        viewSize: CGSize,
                        padding: ImmersiveMapCameraPadding = .zero,
                        bearing: Float = 0,
                        pitch: Float = 0) -> ImmersiveMapCameraPosition? {
        fitting(southWest: southWest,
                northEast: northEast,
                viewSize: viewSize,
                padding: padding,
                bearing: bearing,
                pitch: pitch,
                globeRadiusScale: dayGlobeRadiusScale)
    }
}

extension PresentationStateResolver {
    /// The presentation of a camera on a map of the day's file, for a test
    /// that states no presentation settings of its own.
    static func resolve(cameraState: ImmersiveMapCameraState,
                        renderSurfaceMode: ViewMode) -> ResolvedPresentationState {
        resolve(cameraState: cameraState,
                settings: ImmersiveMapSettings.day.presentation,
                renderSurfaceMode: renderSurfaceMode)
    }
}

extension ImmersiveMapCurve {
    /// The value over a street, past every stop of the engine's colours.
    var streets: Value { value(atZoom: 14) }
    /// The value over a country, before the first of them.
    var country: Value { value(atZoom: 3) }
}
