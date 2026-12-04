// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  FrameCameraMatrices.swift
//  ImmersiveMap
//

import simd

struct FrameCameraMatrices {
    let projectionView: matrix_float4x4
    let view: matrix_float4x4
    let screen: matrix_float4x4
    /// Where the projection draws the point the camera looks at from the
    /// middle of the view, in normalized device coordinates, zero without
    /// a camera padding. Already in `projectionView`. A draw that builds a
    /// projection of its own (the stars') applies it with
    /// `RenderCamera.centerShift`.
    var centerOffsetNDC: SIMD2<Float> = .zero

    static let identity = FrameCameraMatrices(projectionView: matrix_identity_float4x4,
                                              view: matrix_identity_float4x4,
                                              screen: matrix_identity_float4x4)
}
