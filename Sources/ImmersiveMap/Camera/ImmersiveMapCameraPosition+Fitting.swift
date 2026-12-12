// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

public extension ImmersiveMapCameraPosition {
    /// How many metres of ground one point of the map view spans at the
    /// point the camera looks at, for a zoom and a latitude: the scale
    /// across the view through its centre, which a bearing and a pitch do
    /// not change. It depends on the view's height alone, never its width.
    ///
    /// The answer is the flat map's. The globe has the same scale from
    /// zoom 4 on, and below that shows more ground than this away from the
    /// equator. `globeRadiusScale` is the map's own
    /// (`PresentationSettings.globeRadiusScale`, which its style file
    /// holds): the scale of the ground depends on it.
    ///
    ///     let settings = try ImmersiveMapSettings(styleFile: .day)
    ///     let metres = ImmersiveMapCameraPosition.metersPerPoint(
    ///         zoom: 15,
    ///         latitudeDegrees: 55.75,
    ///         viewHeight: geometry.size.height,
    ///         globeRadiusScale: settings.presentation.globeRadiusScale)
    static func metersPerPoint(zoom: Double,
                               latitudeDegrees: Double,
                               viewHeight: Double,
                               globeRadiusScale: Double) -> Double {
        CameraGroundScale.metresPerPoint(zoom: zoom,
                                         latitude: latitudeDegrees * .pi / 180,
                                         viewHeight: viewHeight,
                                         globeRadiusScale: globeRadiusScale)
    }

    /// The zoom at which one point of the map view spans `metersPerPoint`
    /// of ground at a latitude, the inverse of
    /// `metersPerPoint(zoom:latitudeDegrees:viewHeight:globeRadiusScale:)`.
    /// Nil for a scale or a height that is not positive. The zoom is not
    /// held to the map's `zoomRange`.
    static func zoom(metersPerPoint: Double,
                     latitudeDegrees: Double,
                     viewHeight: Double,
                     globeRadiusScale: Double) -> Double? {
        CameraGroundScale.zoom(metresPerPoint: metersPerPoint,
                               latitude: latitudeDegrees * .pi / 180,
                               viewHeight: viewHeight,
                               globeRadiusScale: globeRadiusScale)
    }

    /// The camera over `center` at the zoom that fits a circle of
    /// `radiusMeters` around it into a view of `viewSize` points, inset by
    /// `padding`. Nil for a radius that is not positive or a view the
    /// padding leaves nothing of.
    ///
    /// The fit is that of a camera looking straight down. A pitch is
    /// carried into the position as given, and the circle then fits the
    /// view's width, its far side drawn smaller and its near side larger.
    /// Give the camera the same padding (`cameraPadding(_:)`) for the
    /// circle to sit in the middle of what the padding leaves.
    ///
    ///     GeometryReader { geometry in
    ///         ImmersiveMapView()
    ///             .cameraPosition(.fitting(center: place,
    ///                                      radiusMeters: 60,
    ///                                      viewSize: geometry.size,
    ///                                      globeRadiusScale: settings.presentation.globeRadiusScale))
    ///     }
    ///
    /// To keep the user from zooming out past the circle, give the zoom of
    /// the position to `zoomRange(minimum:)`.
    static func fitting(center: GeoCoordinate,
                        radiusMeters: Double,
                        viewSize: CGSize,
                        padding: ImmersiveMapCameraPadding = .zero,
                        bearing: Float = 0,
                        pitch: Float = 0,
                        globeRadiusScale: Double) -> ImmersiveMapCameraPosition? {
        let available = padding.insetSize(of: viewSize)
        let side = min(Double(available.width), Double(available.height))
        guard radiusMeters > 0, radiusMeters.isFinite, side > 0 else { return nil }
        guard let zoom = zoom(metersPerPoint: 2.0 * radiusMeters / side,
                              latitudeDegrees: center.latitude,
                              viewHeight: Double(viewSize.height),
                              globeRadiusScale: globeRadiusScale) else {
            return nil
        }
        return ImmersiveMapCameraPosition(latitudeDegrees: center.latitude,
                                          longitudeDegrees: center.longitude,
                                          zoom: zoom,
                                          bearing: bearing,
                                          pitch: pitch)
    }

    /// The camera over the middle of the region between `southWest` and
    /// `northEast` at the zoom that fits it into a view of `viewSize`
    /// points, inset by `padding`. A west longitude greater than the east
    /// one spans the antimeridian, as in `cameraBounds`. Nil for a view
    /// the padding leaves nothing of. A region that is a single point
    /// gives the zoom of a region a metre across.
    ///
    /// The region is the Mercator rectangle of the two corners, and the
    /// fit is that of the flat map seen from straight above at `bearing`:
    /// a turned camera fits the turned rectangle. A pitch is carried into
    /// the position as given. Give the camera the same padding
    /// (`cameraPadding(_:)`) for the region to sit in the middle of what
    /// the padding leaves.
    static func fitting(southWest: GeoCoordinate,
                        northEast: GeoCoordinate,
                        viewSize: CGSize,
                        padding: ImmersiveMapCameraPadding = .zero,
                        bearing: Float = 0,
                        pitch: Float = 0,
                        globeRadiusScale: Double) -> ImmersiveMapCameraPosition? {
        let available = padding.insetSize(of: viewSize)
        guard available.width > 0, available.height > 0 else { return nil }

        let radians = Double.pi / 180
        let south = min(southWest.latitude, northEast.latitude) * radians
        let north = max(southWest.latitude, northEast.latitude) * radians
        var east = northEast.longitude
        if east < southWest.longitude {
            east += 360
        }
        // The rectangle in normalized world mercator, whose whole width is
        // one and whose y runs south.
        let worldWidth = (east - southWest.longitude) / 360
        let top = ImmersiveMapProjection.worldMercator(latitude: north, longitude: 0).y
        let bottom = ImmersiveMapProjection.worldMercator(latitude: south, longitude: 0).y
        let worldHeight = bottom - top
        let centerLatitude = ImmersiveMapProjection.latitude(fromNormalizedWorldY: (top + bottom) * 0.5)
        let centerLongitude = ImmersiveMapProjection.longitude(
            fromNormalizedWorldX: ImmersiveMapProjection.wrapNormalizedWorldX((southWest.longitude + east) * 0.5 / 360 + 0.5)
        ) / radians

        // What the rectangle spans across and down a view turned by the
        // bearing.
        let cosBearing = abs(cos(Double(bearing)))
        let sinBearing = abs(sin(Double(bearing)))
        let acrossWorld = worldWidth * cosBearing + worldHeight * sinBearing
        let downWorld = worldWidth * sinBearing + worldHeight * cosBearing

        // A world unit at the centre's latitude, in metres of ground.
        let metresPerWorld = CameraGroundScale.metresPerWorld(latitude: centerLatitude)
        let metresPerPoint = max(acrossWorld * metresPerWorld / Double(available.width),
                                 downWorld * metresPerWorld / Double(available.height),
                                 1.0 / min(Double(available.width), Double(available.height)))
        guard let zoom = zoom(metersPerPoint: metresPerPoint,
                              latitudeDegrees: centerLatitude / radians,
                              viewHeight: Double(viewSize.height),
                              globeRadiusScale: globeRadiusScale) else {
            return nil
        }
        return ImmersiveMapCameraPosition(latitudeDegrees: centerLatitude / radians,
                                          longitudeDegrees: centerLongitude,
                                          zoom: zoom,
                                          bearing: bearing,
                                          pitch: pitch)
    }
}
