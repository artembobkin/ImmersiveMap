// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// The ground shade's window of a frame (`ShadowSettings.groundShadeStrength`):
/// the flat ground darkens next to what stands on it, whatever the sun does.
/// A port of the web's `shadows/ground-shade.ts`.
///
/// The casters around the camera, the buildings and the models, are drawn
/// once from straight above into a depth map of their roofs, the heights. A
/// pyramid of how much of the sky the roofs block is made of them
/// (GroundShadeFilter.metal), and the ground's mask reads it at three scales
/// (GroundShadowMask.metal).
///
/// The window is a square of the plane around the place the camera looks
/// at, its side a power of two of the map's size and its middle on a grid of
/// the map, so while the camera pans within a step and keeps its height the
/// heights drawn stay right, and a frame draws them again only when the
/// window moved or a caster came, went or rose.
struct GroundShadeWindow: Equatable {
    /// The height a depth of 0 stands for, in metres: no caster is taller.
    static let topMeters: Double = 3000
    /// How far under the plane a depth of 1 lies, in metres.
    static let floorMeters: Double = 8
    /// The window's half side in distances from the eye to the place it
    /// looks at, before the rounding up to a power of two.
    private static let halfInEyeDistances: Double = 1.5
    /// The steps of the window's half its middle moves by.
    private static let stepsInHalf: Double = 8
    /// The widths of the band at the wall, the close one and the wide one,
    /// in distances from the eye.
    private static let contactInEyeDistances: Double = 0.003
    private static let nearInEyeDistances: Double = 0.004
    private static let wideInEyeDistances: Double = 0.009

    /// Names the heights the window reads: two frames of one key read the
    /// same ones.
    struct Key: Hashable {
        let halfInMaps: Double
        let anchor: SIMD2<Double>
        let resolution: Int
    }

    let key: Key
    /// The window's middle in the frame's world.
    let center: SIMD2<Double>
    /// Its half side in world units.
    let half: Double
    let strength: Float
    /// The levels of the coverage the band at the wall, the close one and
    /// the wide one are read at.
    let levels: SIMD3<Float>
    /// How much each of the three weighs.
    let weights: SIMD3<Float>
    /// The fade about the view's centre, whatever the snap and the rounded
    /// size of the window.
    let inverseFadeRadius: Float
    let unitsPerMeter: Double
    /// The side of the heights, in texels.
    let resolution: Int

    /// The frame's window, nil without a strength, a camera or a reach.
    static func resolve(shadows: ImmersiveMapSettings.ShadowSettings,
                        cameraEye: SIMD3<Float>,
                        flatRenderPan: SIMD2<Double>,
                        renderMapSize: Double,
                        unitsPerMeter: Double,
                        resolution: Int) -> GroundShadeWindow? {
        let strength = Double(shadows.groundShadeStrength)
        let reach = Double(shadows.groundShadeReachMeters)
        let eyeDistance = simd_length(SIMD3<Double>(cameraEye))
        let halfMap = renderMapSize * 0.5
        guard [strength, reach, eyeDistance, halfMap, unitsPerMeter].allSatisfy({ $0.isFinite && $0 > 0 }),
              resolution >= 2 else {
            return nil
        }
        // In halves of the map, as the pan is: the same window at any size
        // the map is drawn at.
        let required = max(halfInEyeDistances * eyeDistance, 2 * reach * unitsPerMeter)
        let halfInMaps = pow(2, (log2(required / halfMap)).rounded(.up))
        guard halfInMaps.isFinite, halfInMaps > 0 else { return nil }
        let step = halfInMaps / stepsInHalf
        // A place of the map stands at its own coordinate plus the pan east
        // and minus it north: the camera looks at the world's origin.
        let anchor = SIMD2<Double>((-flatRenderPan.x / step).rounded() * step,
                                   (flatRenderPan.y / step).rounded() * step)
        let half = halfInMaps * halfMap
        // The first level averages 2x2 texels of the roofs. The widths are
        // in metres, so they hold across a change of the window's scale.
        let texelMeters = 2 * half / Double(resolution / 2) / unitsPerMeter
        let eyeMeters = eyeDistance / unitsPerMeter
        let contact = hypot(min(0.035 * reach, 1), contactInEyeDistances * eyeMeters)
        let near = hypot(min(0.12 * reach, 6), nearInEyeDistances * eyeMeters)
        let wide = hypot(0.4 * reach, wideInEyeDistances * eyeMeters)
        func level(_ width: Double) -> Float {
            Float(max(log2(width / (0.5 * texelMeters)), 0))
        }
        func weight(_ value: Float) -> Float {
            value.isFinite ? max(value, 0) : 0
        }
        return GroundShadeWindow(key: Key(halfInMaps: halfInMaps, anchor: anchor, resolution: resolution),
                                 center: SIMD2<Double>((anchor.x + flatRenderPan.x) * halfMap,
                                                       (anchor.y - flatRenderPan.y) * halfMap),
                                 half: half,
                                 strength: Float(min(strength, 1)),
                                 levels: SIMD3<Float>(level(contact), level(near), level(wide)),
                                 weights: SIMD3<Float>(weight(shadows.groundShadeContact),
                                                       weight(shadows.groundShadeClose),
                                                       weight(shadows.groundShadeWide)),
                                 inverseFadeRadius: Float(1 / (eyeDistance * halfInEyeDistances * 0.93)),
                                 unitsPerMeter: unitsPerMeter,
                                 resolution: resolution)
    }

    /// World to clip of the camera straight above the window: east to the
    /// right, north up, `topMeters` at a depth of 0 and `floorMeters` under
    /// the plane at 1.
    var projectionView: matrix_float4x4 {
        let top = Self.topMeters * unitsPerMeter
        let range = (Self.topMeters + Self.floorMeters) * unitsPerMeter
        return matrix_float4x4(columns: (
            SIMD4<Float>(Float(1 / half), 0, 0, 0),
            SIMD4<Float>(0, Float(1 / half), 0, 0),
            SIMD4<Float>(0, 0, Float(-1 / range), 0),
            SIMD4<Float>(Float(-center.x / half), Float(-center.y / half), Float(top / range), 1)
        ))
    }

    /// The side of the coverage's first level and how many levels it has:
    /// the widest band is narrower than an eighth of the window.
    static func coverageSize(resolution: Int) -> (side: Int, levels: Int) {
        let side = max(resolution / 2, 1)
        let powerOfTwo = Int((log2(Double(side))).rounded(.up))
        return (side, max(powerOfTwo - 1, 1))
    }
}
