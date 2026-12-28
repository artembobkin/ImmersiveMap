// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation
import simd

/// Computes the map-center compensation for anchored zoom: the world point under
/// the cursor (the gesture point) stays put on screen, i.e. the camera pulls
/// toward the cursor when zooming in and away from it when zooming out.
///
/// On the plane the cursor's ray meets the ground exactly, under any pitch.
/// On the globe and through its morph the place under the cursor, and the
/// center that brings it back there, are searched for by the projection a
/// frame draws with (`GeoScreenPlaceMath`). A cursor off the map, above the
/// horizon or outside the globe's disc, leaves the zoom centered.
enum ZoomAnchorMath {
    struct Input {
        /// Gesture point in view coordinates (top-left origin, points).
        let anchorPoint: CGPoint
        /// View size in points.
        let viewportSize: CGSize
        /// The camera before the zoom, and after it with its center still
        /// the old one. A zoom can also constrain the pitch and the bearing.
        let before: ImmersiveMapCameraState
        let after: ImmersiveMapCameraState
        /// The presentation a camera state draws with.
        let resolve: (ImmersiveMapCameraState) -> ResolvedPresentationState
        /// Compensation fraction: 0 zooms into the screen center, 1 keeps the point under the cursor fixed.
        let anchorFactor: Double
        /// Where the point the camera looks at is drawn from the middle of
        /// the view, in points, x right and y down: the camera padding's
        /// offset (`ImmersiveMapCameraPadding`), zero without one.
        var centerOffset: SIMD2<Double> = .zero
    }

    /// How near the cursor the globe's searches end, in points: a pinch adds
    /// up a hundred of these shifts, so a quarter of a point would drift.
    private static let globeTolerance = 0.01

    static func compensatedCenterWorldMercator(_ input: Input) -> SIMD2<Double> {
        let width = Double(input.viewportSize.width)
        let height = Double(input.viewportSize.height)
        let center = input.before.centerWorldMercator
        guard width > 0,
              height > 0,
              input.anchorFactor > 0,
              input.before.zoom != input.after.zoom else {
            return center
        }

        // Anchor offset from the point the camera looks at, the screen
        // center moved by the padding; the screen Y axis (down) is converted
        // to the render axis (up).
        let anchor = SIMD2<Double>(Double(input.anchorPoint.x) - width * 0.5 - input.centerOffset.x,
                                   height * 0.5 + input.centerOffset.y - Double(input.anchorPoint.y))
        guard anchor.x.isFinite, anchor.y.isFinite, anchor != .zero else {
            return center
        }

        let start = input.resolve(input.before)
        let end = input.resolve(input.after)
        let shift: SIMD2<Double>
        if start.screenSpaceProjectionMode == .flat, end.screenSpaceProjectionMode == .flat {
            // Both views' rays meet the ground: the center moves by the
            // difference of where they do.
            guard let from = groundOffset(of: anchor,
                                          cameraState: input.before,
                                          mapSize: start.flatRenderState.renderMapSize,
                                          viewHeight: height),
                  let to = groundOffset(of: anchor,
                                        cameraState: input.after,
                                        mapSize: end.flatRenderState.renderMapSize,
                                        viewHeight: height) else {
                return center
            }
            shift = from - to
        } else {
            guard let target = globeCenter(input, start: start) else {
                return center
            }
            // The short way across the antimeridian.
            let deltaX = target.x - center.x
            shift = SIMD2<Double>(deltaX - deltaX.rounded(), target.y - center.y)
        }
        let compensated = center + shift * input.anchorFactor
        return SIMD2<Double>(ImmersiveMapProjection.wrapNormalizedWorldX(compensated.x),
                             ImmersiveMapProjection.clampNormalizedWorldY(compensated.y))
    }

    /// Where the ray through `anchor` meets the plane, from the point the
    /// camera looks at, in normalized Mercator (x east, y south). Nil at the
    /// horizon and above it.
    private static func groundOffset(of anchor: SIMD2<Double>,
                                     cameraState: ImmersiveMapCameraState,
                                     mapSize: Double,
                                     viewHeight: Double) -> SIMD2<Double>? {
        // In the camera's own axes the eye is at (0, -d sin(pitch), d cos(pitch)).
        let pitch = Double(cameraState.pitch)
        let cosPitch = cos(pitch)
        let rayScale = 2 * tan(Double(RenderCamera.verticalFovRadians) / 2) / viewHeight
        let denominator = cosPitch - anchor.y * rayScale * sin(pitch)
        guard denominator > 1e-6 else { return nil }
        let scale = CameraGroundScale.eyeDistanceInRenderUnits(zoom: cameraState.zoom) * rayScale / (mapSize * denominator)
        guard scale.isFinite else { return nil }
        let right = anchor.x * cosPitch * scale
        let forward = anchor.y * scale
        // Turned by the bearing, and north flipped to Mercator's south.
        let cosBearing = cos(Double(cameraState.bearing))
        let sinBearing = sin(Double(cameraState.bearing))
        return SIMD2<Double>(right * cosBearing - forward * sinBearing,
                             -right * sinBearing - forward * cosBearing)
    }

    /// The center that draws, after the zoom, the place under the cursor
    /// before it under the cursor again. Nil for a cursor off the globe.
    private static func globeCenter(_ input: Input, start: ResolvedPresentationState) -> SIMD2<Double>? {
        let size = input.viewportSize
        let pixel = SIMD2<Double>(Double(input.anchorPoint.x), Double(size.height) - Double(input.anchorPoint.y))
        let camera = RenderCamera()
        camera.recalculateProjection(aspect: Float(size.width / size.height),
                                     centerOffsetNDC: SIMD2<Float>(Float(2 * input.centerOffset.x / Double(size.width)),
                                                                   Float(-2 * input.centerOffset.y / Double(size.height))))
        let pose = RenderCameraPoseResolver()

        func projection(_ cameraState: ImmersiveMapCameraState,
                        _ presentation: ResolvedPresentationState) -> GeoScreenProjectionMath.FrameConstants? {
            pose.requestUpdate()
            pose.updateIfNeeded(camera: camera,
                                cameraState: cameraState,
                                transition: presentation.presentationState.transition)
            guard let matrix = camera.cameraMatrix else { return nil }
            return GeoScreenProjectionMath.FrameConstants(drawSize: size,
                                                          cameraUniform: CameraUniform(matrix: matrix, eye: camera.eye, padding: 0),
                                                          resolvedPresentation: presentation)
        }

        guard let original = projection(input.before, start),
              let place = GeoScreenPlaceMath.place(under: pixel,
                                                   start: input.before.centerWorldMercator,
                                                   tolerance: globeTolerance,
                                                   project: { GeoScreenPlaceMath.project($0, original) }) else {
            return nil
        }
        let coordinate = GeoScreenPlaceMath.coordinate(ofWorld: place.world)
        return GeoScreenPlaceMath.place(under: pixel, start: place.world, tolerance: globeTolerance) { center in
            var cameraState = input.after
            cameraState.centerWorldMercator = SIMD2<Double>(ImmersiveMapProjection.wrapNormalizedWorldX(center.x), center.y)
            guard let moved = projection(cameraState, input.resolve(cameraState)) else { return nil }
            return GeoScreenPlaceMath.project(coordinate, moved)
        }?.world
    }
}
