// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

public struct ImmersiveMapCameraAngleLimits: Equatable, Sendable {
    public let minimum: Float
    public let maximum: Float

    public init(minimum: Float, maximum: Float) {
        self.minimum = min(minimum, maximum)
        self.maximum = max(minimum, maximum)
    }

    public func clamped(_ value: Float) -> Float {
        min(max(value, minimum), maximum)
    }
}

public struct ImmersiveMapCameraBearingLimits: Equatable, Sendable {
    public let maximumAbsoluteBearing: Float

    public var minimum: Float {
        -maximumAbsoluteBearing
    }

    public var maximum: Float {
        maximumAbsoluteBearing
    }

    public init(maximumAbsoluteBearing: Float) {
        self.maximumAbsoluteBearing = min(max(maximumAbsoluteBearing, 0), Float.pi)
    }

    public func clamped(_ bearing: Float) -> Float {
        min(max(ImmersiveMapCameraSnapshot.normalizedBearing(bearing), minimum), maximum)
    }
}

public struct ImmersiveMapCameraSnapshot: Equatable, Sendable {
    public let position: ImmersiveMapCameraPosition
    public let bearingLimits: ImmersiveMapCameraBearingLimits
    public let pitchLimits: ImmersiveMapCameraAngleLimits
    public let isSphericalSurfaceActive: Bool
    /// The zoom the map is planned by: the zoom of the tiles, the rings
    /// and the relief's thresholds. It moves only with a zoom set on
    /// purpose, a gesture or a position, while `position.zoom`, the
    /// camera's own, also follows the ground relief under the point the
    /// camera looks at through a drag. Equal to it off the relief.
    public let planningZoom: Double
    /// How many metres of ground one point of the map view spans at the
    /// point the camera looks at, as the frame draws it, on the globe and
    /// on the flat map alike: the scale across the view through its
    /// centre. Nil while the map view has no size.
    public let metersPerPoint: Double?
    /// The part of the map view the camera leaves out when it centres
    /// (`ImmersiveMapCameraPadding`), as the frame draws it: through a
    /// flight, the padding of the moment.
    public let padding: ImmersiveMapCameraPadding

    public init(position: ImmersiveMapCameraPosition,
                bearingLimits: ImmersiveMapCameraBearingLimits,
                pitchLimits: ImmersiveMapCameraAngleLimits,
                isSphericalSurfaceActive: Bool,
                planningZoom: Double? = nil,
                metersPerPoint: Double? = nil,
                padding: ImmersiveMapCameraPadding = .zero) {
        self.position = position
        self.bearingLimits = bearingLimits
        self.pitchLimits = pitchLimits
        self.isSphericalSurfaceActive = isSphericalSurfaceActive
        self.planningZoom = planningZoom ?? position.zoom
        self.metersPerPoint = metersPerPoint
        self.padding = padding
    }

    public func clampedPosition(_ position: ImmersiveMapCameraPosition) -> ImmersiveMapCameraPosition {
        ImmersiveMapCameraPosition(latitudeDegrees: position.latitudeDegrees,
                                   longitudeDegrees: position.longitudeDegrees,
                                   zoom: position.zoom,
                                   bearing: bearingLimits.clamped(position.bearing),
                                   pitch: pitchLimits.clamped(position.pitch))
    }

    public static func normalizedBearing(_ bearing: Float) -> Float {
        CameraBearingConstraintResolver.normalized(bearing)
    }
}
