// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// The look the extruded buildings are drawn with by a frame that asks for
/// one: the colours by the height of the roof
/// (`ExtrusionSettings.buildingHeightColors`) and the city's daylight
/// (`CityLightingSettings`). A frame with neither has no look, and its
/// buildings are drawn by the plain shader, which knows nothing of this:
/// the look's pipelines are made at the first frame that has one
/// (`ExtrudedTilePipeline.lookPipelineState`). A port of the web's
/// `tile/drawers/city-lighting.ts` and `StandingFrame.writeBuildingLook`.
final class BuildingLook {
    /// The places in the height colours (`kHeightColorCount` in
    /// TileExtruded.metal).
    static let heightColorCount = 256
    /// The tile units of z the basemap's style packs a metre of a
    /// building's height into at its anchor zoom
    /// (`ExtrusionStyle.heightScale`), whatever the latitude.
    /// `heightCorrection(tile:)` makes true metres of them.
    static let extrusionUnitsPerMetre: Float = 8

    /// The flat world's units a metre of the height of a building of `tile`
    /// is drawn at: a metre of the ground at the latitude of the tile's
    /// centre, so a building keeps its proportions at every latitude, as the
    /// trees and the models do. The tile's latitude and not the camera's, so
    /// a building and its kept shadow stay as they are while the camera
    /// moves. The walls, the casters, the shader's metres and the labels on
    /// the roofs all go by it.
    static func worldUnitsPerMetre(tile: Tile, renderMapSize: Double) -> Float {
        Float(groundUnitsPerMetre(tile: tile, renderMapSize: renderMapSize))
    }

    /// What the packed heights of `tile` are scaled by, over the tile's own
    /// scale, to stand at `worldUnitsPerMetre(tile:renderMapSize:)`. A
    /// tile's z is packed `extrusionUnitsPerMetre` units a metre at the
    /// anchor zoom of 16 and halves with every zoom below it, and the tile's
    /// matrix scales by the size of the map over the tiles of its zoom, so
    /// the tile's zoom cancels and the packed metre is one length the world
    /// over, while Mercator stretches the ground by 1 / cos(latitude). A
    /// style with a scale or an anchor zoom of its own keeps its proportion
    /// to the built-in one.
    static func heightCorrection(tile: Tile) -> Float {
        let packedUnitsPerMetre = Double(extrusionUnitsPerMetre) / (TileCoordinateSpace.tileExtentDouble * 65536)
        return Float(groundUnitsPerMetre(tile: tile, renderMapSize: 1) / packedUnitsPerMetre)
    }

    private static func groundUnitsPerMetre(tile: Tile, renderMapSize: Double) -> Double {
        let latitude = ImmersiveMapProjection.latitude(
            fromNormalizedWorldY: (Double(tile.y) + 0.5) / Double(1 << tile.z))
        return ImmersiveMapProjection.worldUnitsPerMeter(latitudeRadians: latitude, renderMapSize: renderMapSize)
    }

    /// A frame's look as the drawer binds it.
    struct Frame {
        var uniform: BuildingLookUniform
        /// The height colours, zeros without them.
        let heightColors: MTLBuffer
        /// The places in the height colours a true metre spans, zero
        /// without them.
        let heightColorScale: Float
    }

    private let device: MTLDevice
    /// The ramp of the settings' colours and the colours it was made of,
    /// made again when they are others. A buffer in flight is never
    /// written: a change makes a new one.
    private var ramp: (colors: [ImmersiveMapSettings.BuildingHeightColor], buffer: MTLBuffer, scale: Float)?

    init(device: MTLDevice) {
        self.device = device
    }

    /// The frame's look, nil for a frame whose buildings are plain: no
    /// height colours, and every strength of the city's daylight zero at
    /// the camera's zoom or the map off the plane.
    func frame(scene: ImmersiveMapSettings.SceneSettings, zoom: Double, onPlane: Bool) -> Frame? {
        let lighting = Self.lighting(scene.cityLighting, zoom: zoom, onPlane: onPlane)
        let colors = scene.extrusion.buildingHeightColors
        guard lighting != nil || colors.isEmpty == false else {
            ramp = nil
            return nil
        }
        if ramp?.colors != colors {
            let made = Self.heightRamp(colors)
            var values = made?.ramp ?? [SIMD4<Float>](repeating: .zero, count: Self.heightColorCount)
            guard let buffer = device.makeBuffer(bytes: &values,
                                                 length: MemoryLayout<SIMD4<Float>>.stride * values.count,
                                                 options: .storageModeShared) else {
                return nil
            }
            buffer.label = "Building height colours"
            ramp = (colors, buffer, made?.scale ?? 0)
        }
        guard let ramp else { return nil }
        return Frame(uniform: lighting ?? BuildingLookUniform(), heightColors: ramp.buffer, heightColorScale: ramp.scale)
    }

    /// The city's daylight on the buildings at a zoom, nil with every
    /// strength zero or off the plane: it is the flat map's without relief.
    static func lighting(_ settings: ImmersiveMapSettings.CityLightingSettings,
                         zoom: Double,
                         onPlane: Bool) -> BuildingLookUniform? {
        guard onPlane else { return nil }
        func strength(_ curve: ImmersiveMapZoomCurve) -> Float {
            let value = curve.value(atZoom: zoom)
            return value.isFinite ? min(max(value, 0), 0.1) : 0
        }
        let variation = strength(settings.buildingVariation)
        let roofLight = strength(settings.roofLight)
        let wallTint = strength(settings.wallTint)
        guard variation > 0 || roofLight > 0 || wallTint > 0 else { return nil }
        return BuildingLookUniform(strengths: SIMD4<Float>(variation, roofLight, wallTint, 0),
                                   variationTint: SIMD4<Float>(settings.buildingVariationTint, 0),
                                   wallTintAxis: SIMD4<Float>(settings.wallTintAxis, 0))
    }

    /// The height colours as the shader reads them: a ramp from the ground
    /// to the highest stop, a colour and its share a place, and the places
    /// a metre spans. Nil without colours.
    static func heightRamp(_ colors: [ImmersiveMapSettings.BuildingHeightColor]) -> (ramp: [SIMD4<Float>], scale: Float)? {
        let stops = colors.filter { $0.heightMeters.isFinite }.sorted { $0.heightMeters < $1.heightMeters }
        guard let highest = stops.last else { return nil }
        let last = heightColorCount - 1
        let height = max(highest.heightMeters, 1)
        var ramp: [SIMD4<Float>] = []
        ramp.reserveCapacity(heightColorCount)
        var upper = 0
        for place in 0...last {
            let metres = height * Double(place) / Double(last)
            while upper < stops.count, stops[upper].heightMeters <= metres {
                upper += 1
            }
            let lowerIndex = max(upper - 1, 0)
            let upperIndex = min(upper, stops.count - 1)
            let (a, b) = (stops[lowerIndex], stops[upperIndex])
            var t: Float = 0
            if lowerIndex != upperIndex, b.heightMeters > a.heightMeters {
                let x = min(max((metres - a.heightMeters) / (b.heightMeters - a.heightMeters), 0), 1)
                t = Float(x * x * (3 - 2 * x))
            }
            ramp.append(a.color + (b.color - a.color) * t)
        }
        return (ramp, Float(Double(last) / height))
    }
}

/// Mirror of `BuildingLook` in TileExtruded.metal (fragment buffer 7): the
/// building variation, the roof light and the wall tint at the camera's
/// zoom, and the colours the tones and the walls' tint move along.
struct BuildingLookUniform {
    var strengths = SIMD4<Float>.zero
    var variationTint = SIMD4<Float>.zero
    var wallTintAxis = SIMD4<Float>.zero
}

/// Mirror of `BuildingLookDraw` in TileExtruded.metal (fragment buffer 6):
/// the plain draw's metres, and the places in the height colours a metre
/// of the building's finished height spans.
struct BuildingLookDrawUniform {
    var metersToWorldZ: Float
    var heightColorScale: Float
}
