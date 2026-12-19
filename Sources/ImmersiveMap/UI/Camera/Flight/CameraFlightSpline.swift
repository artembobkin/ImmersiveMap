// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// Cubic Hermite segments sharing one velocity in seconds at each waypoint.
/// Resolve constraints and unwrap the two periodic coordinates once at takeoff.
struct CameraFlightSpline {
    private struct Knot {
        let time: TimeInterval
        let center: SIMD2<Double>
        let anglesAndZoom: SIMD3<Double>
        var velocity = SIMD2<Double>.zero
        var rates = SIMD3<Double>.zero
    }

    private let knots: [Knot]

    init?(from start: ImmersiveMapCameraState, to end: ImmersiveMapCameraState,
          options: CameraFlightOptions, settings: ImmersiveMapSettings.CameraSettings) {
        guard !options.waypoints.isEmpty else { return nil }
        var previous = start
        var x = start.centerWorldMercator.x
        var bearing = Double(start.bearing)
        var points: [Knot] = []

        func append(_ state: ImmersiveMapCameraState, at time: TimeInterval) {
            x += CameraFlightMath.shortestWrappedWorldDelta(from: previous.centerWorldMercator.x,
                                                           to: state.centerWorldMercator.x)
            bearing += Double(CameraFlightMath.shortestBearingDelta(from: previous.bearing, to: state.bearing))
            points.append(Knot(time: time, center: SIMD2(x, state.centerWorldMercator.y),
                               anglesAndZoom: SIMD3(bearing, Double(state.pitch), state.zoom)))
            previous = state
        }
        append(start, at: 0)
        for waypoint in options.waypoints {
            append(ImmersiveMapCameraState(cameraPosition: waypoint.position, cameraSettings: settings),
                   at: waypoint.time)
        }
        append(end, at: options.duration)

        for index in 1..<(points.count - 1) {
            let a = points[index - 1], b = points[index], c = points[index + 1]
            let before = b.time - a.time, after = c.time - b.time
            let incoming = (b.center - a.center) / before
            let outgoing = (c.center - b.center) / after
            let u = simd_length(incoming), v = simd_length(outgoing)
            // Bisect the turn, slowing at sharp corners. Limiting the speed
            // by both legs keeps a long approach from swamping a close-up.
            if u > 0, v > 0 {
                points[index].velocity = (incoming / u + outgoing / v) / (1 / u + 1 / v)
            }
            // A monotone cubic for each scalar. Stop just the component
            // that holds or reverses, without overshooting its key values.
            let left = (b.anglesAndZoom - a.anglesAndZoom) / before
            let right = (c.anglesAndZoom - b.anglesAndZoom) / after
            for axis in 0..<3 where left[axis] * right[axis] > 0 {
                points[index].rates[axis] = 2 / (1 / left[axis] + 1 / right[axis])
            }
        }
        knots = points
    }

    func state(at time: TimeInterval) -> ImmersiveMapCameraState {
        var low = 0, high = knots.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if knots[mid].time <= time {
                low = mid
            } else {
                high = mid
            }
        }
        let a = knots[low], b = knots[high]
        let duration = b.time - a.time
        let t = min(1, max(0, (time - a.time) / duration))
        let blend = t * t * (3 - 2 * t)
        let outgoing = duration * t * (1 - t) * (1 - t)
        let incoming = -duration * t * t * (1 - t)
        let center = a.center + (b.center - a.center) * blend + a.velocity * outgoing + b.velocity * incoming
        let values = a.anglesAndZoom + (b.anglesAndZoom - a.anglesAndZoom) * blend
            + a.rates * outgoing + b.rates * incoming
        return ImmersiveMapCameraState(centerWorldMercator: center, zoom: values.z,
                                       bearing: CameraBearingConstraintResolver.normalized(Float(values.x)),
                                       pitch: Float(values.y))
    }
}
