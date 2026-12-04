// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

enum ImmersiveMapCameraSnapshotResolver {
    static func resolve(position: ImmersiveMapCameraPosition,
                        constraints: CameraConstraints,
                        isSphericalSurfaceActive: Bool,
                        planningZoom: Double? = nil,
                        metersPerPoint: Double? = nil,
                        padding: ImmersiveMapCameraPadding = .zero) -> ImmersiveMapCameraSnapshot {
        let bearingLimits = ImmersiveMapCameraBearingLimits(maximumAbsoluteBearing: constraints.bearing.maximumAbsoluteBearing ?? .pi)
        let pitchLimits = ImmersiveMapCameraAngleLimits(minimum: constraints.pitch.clampedMinimumPitch,
                                                        maximum: constraints.pitch.clampedMaximumPitch)
        let snapshot = ImmersiveMapCameraSnapshot(position: position,
                                                  bearingLimits: bearingLimits,
                                                  pitchLimits: pitchLimits,
                                                  isSphericalSurfaceActive: isSphericalSurfaceActive)
        return ImmersiveMapCameraSnapshot(position: snapshot.clampedPosition(position),
                                          bearingLimits: bearingLimits,
                                          pitchLimits: pitchLimits,
                                          isSphericalSurfaceActive: isSphericalSurfaceActive,
                                          planningZoom: planningZoom,
                                          metersPerPoint: metersPerPoint,
                                          padding: padding)
    }
}
