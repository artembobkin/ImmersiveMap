// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ImmersiveMap
import Foundation

/// What the debug panel's Export tab writes: the values the panel tunes,
/// as the `ImmersiveMapView` modifiers that set them, so a look found by
/// hand is pasted into an app as it is. The sky, the ground fog with its
/// zoom curves and the air over the mountains, the light and the shadows,
/// the globe's atmosphere, and how the country around the camera is read
/// as mountains or a plain.
///
/// And the labels' opacity curves where the panel has dragged them: a
/// style's values, not a setting's, so they come as the built-in style
/// they are applied to.
///
/// Only those. The rest of `ImmersiveMapSettings` holds the tile archive's
/// address and request headers, where an access token lives, and a file
/// made to be passed around must not carry one.
enum DebugOverlaySettingsExport {
    /// The file's text: a header naming when and where it was taken, then
    /// the modifiers, one per line.
    static func swiftCode(settings: ImmersiveMapSettings,
                          date: Date,
                          cameraLines: [String],
                          labelOpacity: ImmersiveMapLabelOpacity? = nil) -> String {
        let scene = settings.scene
        var lines = ["// ImmersiveMap settings exported from the debug panel",
                     "// \(ISO8601DateFormatter().string(from: date))"]
        lines += cameraLines.map { "// \($0)" }
        lines += ["", "ImmersiveMapView()"]
        lines += modifiers(scene, surroundings: settings.tiles.groundRelief.surroundings).map { "    \($0)" }
        if let labelOpacity {
            lines.append("    " + labelOpacityModifier(labelOpacity))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The labels' opacity curves as a change to the built-in style's
    /// theme.
    static func labelOpacityModifier(_ opacity: ImmersiveMapLabelOpacity) -> String {
        ".mapTheme { $0.labelOpacity = "
            + "ImmersiveMapLabelOpacity(names: \(curve(opacity.names)), pois: \(curve(opacity.pois))) })"
    }

    /// The file's name: sortable by when it was taken.
    static func fileName(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "ImmersiveMapSettings-\(formatter.string(from: date)).swift"
    }

    static func modifiers(_ scene: ImmersiveMapSettings.SceneSettings,
                          surroundings: ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings) -> [String] {
        let fog = scene.fog
        let shadows = scene.shadows
        let atmosphere = scene.atmosphere
        let globeLight = scene.globeLight
        var lines = [
            ".fogSettings(ImmersiveMapSettings.FogSettings(isEnabled: \(fog.isEnabled), "
                + "skyColor: \(curve(fog.skyColor)), "
                + "horizonColor: \(curve(fog.horizonColor))))",
            ".groundFog(\(groundFogArguments(scene.groundFog).joined(separator: ", ")))"
        ]
        if let mountainGroundFog = scene.mountainGroundFog {
            lines.append(".mountainGroundFog(\(groundFogArguments(mountainGroundFog).joined(separator: ", ")))")
        }
        return lines + [
            ".sceneLight(direction: \(vector(scene.light.direction)))",
            ".shadows(isEnabled: \(shadows.isEnabled), "
                + "strength: \(curve(shadows.strength)), "
                + "mapResolution: \(shadows.mapResolution), "
                + "nearCoverageMeters: \(curve(shadows.nearCoverageMeters)), "
                + "farCoverageMeters: \(curve(shadows.farCoverageMeters)), "
                + "maxCasterHeightMeters: \(number(shadows.maxCasterHeightMeters)), "
                + "normalOffsetTexels: \(number(shadows.normalOffsetTexels)), "
                + "softness: \(curve(shadows.softness)), "
                + "tint: \(curve(shadows.tint)), "
                + "maximumReach: \(number(shadows.maximumReach)), "
                + "groundSoftness: \(number(shadows.groundSoftness)))",
            ".atmosphereSettings(ImmersiveMapSettings.AtmosphereSettings(isEnabled: \(atmosphere.isEnabled), "
                + "color: \(curve(atmosphere.color)), "
                + "intensity: \(curve(atmosphere.intensity)), "
                + "thickness: \(curve(atmosphere.thickness)), "
                + "sunInfluence: \(curve(atmosphere.sunInfluence))))",
            ".globeLight(isEnabled: \(globeLight.isEnabled), "
                + "subsolarLatitudeDegrees: \(number(globeLight.subsolarLatitudeDegrees)), "
                + "subsolarLongitudeDegrees: \(number(globeLight.subsolarLongitudeDegrees)), "
                + "strength: \(curve(globeLight.strength)), "
                + "terminatorSoftness: \(curve(globeLight.terminatorSoftness)), "
                + "nightColor: \(curve(globeLight.nightColor)))",
            ".terrainSurroundings(sampleRadiusMetres: \(number(surroundings.sampleRadiusMetres)), "
                + "plainBelowMetres: \(number(surroundings.plainBelowMetres)), "
                + "mountainsAboveMetres: \(number(surroundings.mountainsAboveMetres)), "
                + "smoothingHalfLife: \(number(Float(surroundings.smoothingHalfLife))))"
        ]
    }

    /// An air's values as the arguments of `groundFog(...)` and
    /// `mountainGroundFog(...)`, which take the same.
    static func groundFogArguments(_ groundFog: ImmersiveMapSettings.GroundFogSettings) -> [String] {
        var arguments = ["isEnabled: \(groundFog.isEnabled)",
                         "densityPerKilometer: \(curve(groundFog.densityPerKilometer))",
                         "heightMeters: \(curve(groundFog.heightMeters))",
                         "startDistanceMeters: \(curve(groundFog.startDistanceMeters))",
                         "startSoftnessMeters: \(curve(groundFog.startSoftnessMeters))"]
        if let color = groundFog.color {
            arguments.append("color: \(curve(color))")
        }
        arguments.append("maximumOpacity: \(curve(groundFog.maximumOpacity))")
        arguments.append("veilsBuildings: \(groundFog.veilsBuildings)")
        arguments.append("takesSkyColor: \(groundFog.takesSkyColor)")
        arguments.append("heightsFromSeaLevel: \(groundFog.heightsFromSeaLevel)")
        arguments.append("baseAltitudeMeters: \(number(groundFog.baseAltitudeMeters))")
        return arguments
    }

    /// A curve as the literal that writes it: one value, or its stops, with
    /// the way to run between them where it is not the default.
    static func curve(_ curve: ImmersiveMapZoomCurve) -> String {
        literal(curve, value: number)
    }

    /// A colour by the zoom, the same way.
    static func curve(_ curve: ImmersiveMapRGBCurve) -> String {
        literal(curve) { "[\(number($0.x)), \(number($0.y)), \(number($0.z))]" }
    }

    private static func literal<Value>(_ curve: ImmersiveMapCurve<Value>, value text: (Value) -> String) -> String {
        if let value = curve.constantValue {
            return text(value)
        }
        let stops = curve.stops.map { "\(zoom($0.zoom)): \(text($0.value))" }
        let literal = "[\(stops.joined(separator: ", "))]"
        return curve.interpolation == .smooth ? literal : ".init(\(literal), interpolation: .\(curve.interpolation.rawValue))"
    }

    static func zoomFade(_ fade: ImmersiveMapZoomFade) -> String {
        if fade == .none {
            return ".none"
        }
        if fade.zeroAlphaZoom < fade.fullAlphaZoom {
            return ".fadeIn(from: \(zoom(fade.zeroAlphaZoom)), to: \(zoom(fade.fullAlphaZoom)))"
        }
        return ".fadeOut(from: \(zoom(fade.fullAlphaZoom)), to: \(zoom(fade.zeroAlphaZoom)))"
    }

    /// A value with as many decimals as it has, up to four: a hand-tuned
    /// 0.3 reads 0.3, not 0.30000001.
    static func number(_ value: Float) -> String {
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private static func zoom(_ value: Double) -> String {
        number(Float(value))
    }

    private static func vector(_ value: SIMD3<Float>) -> String {
        "SIMD3<Float>(\(number(value.x)), \(number(value.y)), \(number(value.z)))"
    }
}
