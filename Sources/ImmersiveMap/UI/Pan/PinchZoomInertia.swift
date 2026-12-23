// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// The zoom a pinch leaves behind as the fingers lift: the map goes on
/// zooming and slows to a stop, as it glides on after a drag.
///
/// The fingers are taken to glide on apart at the speed they had, slowing by
/// the half-life of the pan's inertia, and the map zooms as that glide
/// spreads them: by the logarithm of how many times further apart they
/// get. A pinch that closed zooms out by as much. So the same settings
/// (`globePanInertia*`, in points a second) say when a lift is fast enough,
/// how long the glide lasts and where it stops, for the drag and the pinch
/// alike.
final class PinchZoomInertia {
    struct Step {
        /// The zoom levels this step adds, negative for a pinch that closed.
        let zoomDelta: Double
        let isActive: Bool
    }

    private var configuration: GlobeCameraPanInertia.Configuration
    private var isActive = false
    /// How fast the fingers part now, in points a second, never negative.
    private var spreadSpeed: Double = 0
    /// How far apart the fingers are taken to be now, in points.
    private var fingerDistance: Double = 0
    /// 1 for a pinch that opened, -1 for one that closed.
    private var direction: Double = 1
    private var lastTickTime: CFTimeInterval?

    init(configuration: GlobeCameraPanInertia.Configuration) {
        self.configuration = configuration
    }

    @discardableResult
    func updateConfiguration(_ configuration: GlobeCameraPanInertia.Configuration) -> Bool {
        self.configuration = configuration
        if configuration.isEnabled == false {
            cancel()
        }

        return isActive
    }

    /// The fingers lifted `fingerDistance` points apart, parting at
    /// `spreadVelocity` points a second (closing when negative).
    @discardableResult
    func start(spreadVelocity: Double,
               fingerDistance: Double,
               currentTime: CFTimeInterval) -> Bool {
        let speed = abs(spreadVelocity)
        guard configuration.isEnabled,
              speed.isFinite,
              fingerDistance.isFinite,
              fingerDistance > 0,
              speed >= configuration.activationVelocity else {
            cancel()
            return false
        }

        let limit = configuration.maximumInitialVelocity
        spreadSpeed = limit > 0 ? min(speed, limit) : speed
        self.fingerDistance = fingerDistance
        direction = spreadVelocity < 0 ? -1 : 1
        lastTickTime = currentTime
        isActive = true
        return true
    }

    func advance(currentTime: CFTimeInterval) -> Step {
        guard isActive, let lastTickTime else {
            return Step(zoomDelta: 0, isActive: false)
        }

        let deltaTime = HalfLifeDecay.clampedDeltaTime(currentTime - lastTickTime)
        self.lastTickTime = currentTime
        guard deltaTime > 0 else {
            return Step(zoomDelta: 0, isActive: isActive)
        }

        let glide = spreadSpeed * deltaTime
        let zoomDelta = direction * log2((fingerDistance + glide) / fingerDistance)
        fingerDistance += glide
        spreadSpeed *= HalfLifeDecay.remaining(deltaTime: deltaTime, halfLife: configuration.halfLife)
        if spreadSpeed <= configuration.stopVelocity {
            cancel()
        }

        return Step(zoomDelta: zoomDelta, isActive: isActive)
    }

    func cancel() {
        isActive = false
        spreadSpeed = 0
        lastTickTime = nil
    }
}
