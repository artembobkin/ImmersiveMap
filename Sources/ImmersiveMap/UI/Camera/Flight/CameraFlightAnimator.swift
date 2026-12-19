// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// Pure interpolation mechanism for camera flights.
/// Holds one active flight and produces camera state steps for a given display-link time.
final class CameraFlightAnimator {
    enum ResolvedRouteStyle {
        case mercatorShortestPath
        case greatCircle
    }

    struct Step {
        let cameraState: ImmersiveMapCameraState
        /// The camera's padding at the step, on its way from the flight's
        /// first to its last by the flight's own easing.
        let padding: ImmersiveMapCameraPadding
        let didFinish: Bool
    }

    private struct Flight {
        let startState: ImmersiveMapCameraState
        let targetState: ImmersiveMapCameraState
        let startPadding: ImmersiveMapCameraPadding
        let targetPadding: ImmersiveMapCameraPadding
        let duration: TimeInterval
        let routeStyle: ResolvedRouteStyle
        /// nil means direct zoom interpolation (`.direct` or a degenerate route).
        let overviewProfile: CameraFlightMath.OverviewFlightProfile?
        let spline: CameraFlightSpline?
        let startTime: CFTimeInterval
    }

    private var flight: Flight?

    var isActive: Bool {
        flight != nil
    }

    @discardableResult
    func start(from startState: ImmersiveMapCameraState,
               to targetState: ImmersiveMapCameraState,
               startPadding: ImmersiveMapCameraPadding = .zero,
               targetPadding: ImmersiveMapCameraPadding = .zero,
               duration: TimeInterval,
               routeStyle: ResolvedRouteStyle,
               altitudeStyle: CameraFlightAltitudeStyle,
               spline: CameraFlightSpline? = nil,
               currentTime: CFTimeInterval) -> Bool {
        let sanitizedDuration = max(CameraFlightMath.minimumDuration, duration.isFinite ? duration : 0)
        // A flight that changes the padding alone is a flight too: the
        // camera stays and the picture moves under it.
        guard CameraFlightMath.hasMeaningfulDelta(from: startState, to: targetState)
                || spline != nil || startPadding != targetPadding else {
            cancel()
            return false
        }

        flight = Flight(startState: startState,
                        targetState: targetState,
                        startPadding: startPadding,
                        targetPadding: targetPadding,
                        duration: sanitizedDuration,
                        routeStyle: routeStyle,
                        overviewProfile: Self.makeOverviewProfile(from: startState,
                                                                  to: targetState,
                                                                  routeStyle: routeStyle,
                                                                  altitudeStyle: altitudeStyle),
                        spline: spline,
                        startTime: currentTime)
        return true
    }

    private static func makeOverviewProfile(from startState: ImmersiveMapCameraState,
                                            to targetState: ImmersiveMapCameraState,
                                            routeStyle: ResolvedRouteStyle,
                                            altitudeStyle: CameraFlightAltitudeStyle)
        -> CameraFlightMath.OverviewFlightProfile? {
        guard altitudeStyle == .overviewFirst else {
            return nil
        }

        let routeDistance: Double
        switch routeStyle {
        case .mercatorShortestPath:
            routeDistance = CameraFlightMath.mercatorRouteDistance(from: startState.centerWorldMercator,
                                                                   to: targetState.centerWorldMercator)
        case .greatCircle:
            routeDistance = CameraFlightMath.greatCircleRouteDistance(from: startState.centerWorldMercator,
                                                                      to: targetState.centerWorldMercator)
        }
        return CameraFlightMath.OverviewFlightProfile.make(startZoom: startState.zoom,
                                                           targetZoom: targetState.zoom,
                                                           normalizedWorldDistance: routeDistance)
    }

    func advance(currentTime: CFTimeInterval) -> Step? {
        guard let flight else {
            return nil
        }

        let rawProgress = flight.duration > 0 ? (currentTime - flight.startTime) / flight.duration : 1
        let clampedProgress = min(max(rawProgress, 0), 1)
        let easedProgress = CameraFlightMath.easeInOutCubic(clampedProgress)
        let didFinish = clampedProgress >= 1
        if didFinish {
            self.flight = nil
        }
        let padding = flight.startPadding.interpolated(to: flight.targetPadding, progress: easedProgress)
        if let spline = flight.spline {
            // Waypoint times are absolute within the flight. Easing them
            // again would move the camera off its scheduled positions.
            let state = didFinish ? flight.targetState : spline.state(at: currentTime - flight.startTime)
            return Step(cameraState: state, padding: padding, didFinish: didFinish)
        }
        // The profile couples pan and zoom: near the ground the center barely
        // moves, the camera covers most of the distance at the apex, so the pan
        // follows panProgress.
        let overviewSample = flight.overviewProfile?.sample(atProgress: easedProgress)
        let panProgress = overviewSample?.panProgress ?? easedProgress
        let centerWorldMercator: SIMD2<Double>
        switch flight.routeStyle {
        case .mercatorShortestPath:
            centerWorldMercator = CameraFlightMath.mercatorCenter(from: flight.startState.centerWorldMercator,
                                                                  to: flight.targetState.centerWorldMercator,
                                                                  progress: panProgress)
        case .greatCircle:
            centerWorldMercator = CameraFlightMath.greatCircleCenter(from: flight.startState.centerWorldMercator,
                                                                     to: flight.targetState.centerWorldMercator,
                                                                     progress: panProgress)
            ?? CameraFlightMath.mercatorCenter(from: flight.startState.centerWorldMercator,
                                               to: flight.targetState.centerWorldMercator,
                                               progress: panProgress)
        }

        let zoom = overviewSample?.zoom
            ?? flight.startState.zoom + (flight.targetState.zoom - flight.startState.zoom) * easedProgress
        let bearing = CameraFlightMath.interpolateBearing(from: flight.startState.bearing,
                                                          to: flight.targetState.bearing,
                                                          progress: easedProgress)
        let pitch = flight.startState.pitch + (flight.targetState.pitch - flight.startState.pitch) * Float(easedProgress)
        let nextState = ImmersiveMapCameraState(centerWorldMercator: centerWorldMercator,
                                                zoom: zoom,
                                                bearing: bearing,
                                                pitch: pitch)
        return Step(cameraState: nextState, padding: padding, didFinish: didFinish)
    }

    func cancel() {
        flight = nil
    }
}
