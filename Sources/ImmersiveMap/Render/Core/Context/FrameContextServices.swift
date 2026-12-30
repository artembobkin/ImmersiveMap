// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  FrameContextServices.swift
//  ImmersiveMap
//

import Foundation

protocol FrameDiagnosticsService: AnyObject {
    func incrementCounter(_ counter: FrameDiagnostics.Counter, by value: Int)
    func setCounter(_ counter: FrameDiagnostics.Counter, value: Int)
    func setMeasurement(_ measurement: FrameDiagnostics.Measurement, value: Double)
    func recordSkipReason(_ reason: RenderSkipReason)
}

struct FrameContextServices {
    let diagnostics: any FrameDiagnosticsService
    let settings: ImmersiveMapSettings
    /// What no tile paints, from the style at the planning zoom: the frame's
    /// clear colour once the surface is the plane, and the horizon fog's
    /// tint.
    let baseColors: FrameBaseColors
    let now: Date
    /// The frame's ground relief, which the ground, the buildings, the
    /// labels and the shadows rise by (`GroundReliefFrame`), nil while it
    /// is off.
    var groundRelief: GroundReliefFrame? = nil
    /// How opaque the names and the POIs are this frame, the style's
    /// curves or the debug panel's over them, read at the planning zoom
    /// (`ImmersiveMapLabelOpacity`). Every label drawer multiplies a
    /// label's own opacity by it.
    var labelOpacity: LabelOpacityFrame = .solid
    /// How many building tiles of each zoom deeper than the map's draw (`PyramidCoverage.Near`).
    var nearBuildingTileCount = PyramidCoverage.Near.standardCount
}
