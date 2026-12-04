// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The scale of the ground at the point the camera looks at: how much of
/// the world one point of the view spans there, and the zoom that gives a
/// wanted scale. The model is the renderer's own: a perspective camera
/// with the render camera's field of view (`RenderCamera.verticalFovRadians`)
/// at distance `1 - 0.5·frac(zoom)` times the globe proximity
/// (`GlobeCameraProximity`) over a world of size
/// `2π·globeRadiusScale·2^floor(zoom)` (`RenderCameraPoseResolver`,
/// `PresentationStateResolver`). The scale is the one across the view
/// through its centre, which a pitch does not change. The zoom anchor
/// (`ZoomAnchorMath`) and the public scale of a camera position read this
/// one model.
enum CameraGroundScale {
    private static let halfFovTangent = tan(Double(RenderCamera.verticalFovRadians) * 0.5)

    /// Normalized-world units per point of the view at its centre:
    /// q(z) = 2·d(z)·proximity·tan(fov/2) / (H·mapSize(z)·surfaceScale).
    /// `surfaceScale` is the local surface scale at the centre (cos(lat) on
    /// the sphere, 1 on the plane, the morph's curve between) and
    /// `proximity` the camera's globe move-in by that same scale, so once
    /// the move-in is fully active the two cancel and the globe has the
    /// plane's scale. `transition` is the globe-to-plane phase, 1 the
    /// plane. `latitude` is in radians.
    static func normalizedWorldUnitsPerPoint(zoom: Double,
                                             transition: Float,
                                             latitude: Double,
                                             viewHeight: Double,
                                             globeRadiusScale: Double) -> Double {
        let cameraDistance = 1.0 - 0.5 * zoom.truncatingRemainder(dividingBy: 1.0)
        let proximity = GlobeCameraProximity.distanceFactor(latitude: latitude, transition: transition, zoom: zoom)
        let renderMapSize = 2.0 * Double.pi * globeRadiusScale * pow(2.0, floor(zoom))
        let surfaceScale = SurfaceScaleMath.surfaceScale(latitude: latitude, transition: transition)
        return (2.0 * cameraDistance * proximity * halfFovTangent) / (viewHeight * renderMapSize * surfaceScale)
    }

    /// Metres of ground per point of the view at its centre. On the plane
    /// (`transition` 1, the default) and on the globe from zoom 4, where
    /// its camera has moved in by the latitude in full, the two are one
    /// scale. Below that the globe shows more ground away from the
    /// equator.
    static func metresPerPoint(zoom: Double,
                               latitude: Double,
                               viewHeight: Double,
                               globeRadiusScale: Double,
                               transition: Float = 1) -> Double {
        guard viewHeight > 0, globeRadiusScale > 0 else { return 0 }
        return normalizedWorldUnitsPerPoint(zoom: zoom,
                                            transition: transition,
                                            latitude: latitude,
                                            viewHeight: viewHeight,
                                            globeRadiusScale: globeRadiusScale) * metresPerWorld(latitude: latitude)
    }

    /// The zoom at which a point of the view spans `metresPerPoint` of
    /// ground on the plane: the inverse of `metresPerPoint(zoom:...)`,
    /// exact, since the eye's distance falls with the zoom in straight
    /// pieces, one a whole zoom. Nil for a scale or a view that is not
    /// positive.
    static func zoom(metresPerPoint: Double,
                     latitude: Double,
                     viewHeight: Double,
                     globeRadiusScale: Double) -> Double? {
        guard metresPerPoint > 0, viewHeight > 0, globeRadiusScale > 0 else { return nil }
        // The scale at a zoom is the scale at zoom 0 times
        // `(1 - fraction / 2) / 2^floor(zoom)`.
        let atZoomZero = Self.metresPerPoint(zoom: 0,
                                             latitude: latitude,
                                             viewHeight: viewHeight,
                                             globeRadiusScale: globeRadiusScale)
        let relative = metresPerPoint / atZoomZero
        guard relative.isFinite, relative > 0 else { return nil }
        var whole = floor(-log2(relative))
        var fraction = 2.0 * (1.0 - relative * pow(2.0, whole))
        // The float may leave the fraction a hair outside its zoom.
        if fraction < 0 {
            whole -= 1
            fraction = 2.0 * (1.0 - relative * pow(2.0, whole))
        } else if fraction >= 1 {
            whole += 1
            fraction = 2.0 * (1.0 - relative * pow(2.0, whole))
        }
        return whole + min(max(fraction, 0), 1)
    }

    /// A normalized world unit at a latitude, in metres of ground.
    static func metresPerWorld(latitude: Double) -> Double {
        let clamped = min(max(-ImmersiveMapProjection.maxMercatorLatitude, latitude), ImmersiveMapProjection.maxMercatorLatitude)
        return ImmersiveMapProjection.earthCircumferenceMeters * cos(clamped)
    }
}
