// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit
import simd

/// A single fullscreen draw over the finished world. The camera and the
/// sun are in the same earth-fixed coordinates as the globe tile vertices.
final class CloudPipeline: SharedGPUResources {
    private static let driftPeriod: TimeInterval = 1_800

    struct Projection {
        let rays: matrix_float4x4
        let eyeAndVisibility: SIMD4<Float>
        let light: GlobeLightUniform

        init(scene: PostProcessingScene, visibility: Float) {
            let (latitude, longitude) = scene.globe.getRotation()
            let rotation = GlobeFrameConstantsUniform.rotationMatrix(panLatitude: latitude, panLongitude: longitude)
            // Inverse projection includes pitch, bearing and camera padding.
            // Subtract the eye in homogeneous space to obtain directions.
            var fromEye = matrix_identity_float4x4
            fromEye.columns.3 = SIMD4(-scene.eye, 1)
            rays = rotation * fromEye * simd_inverse(scene.projectionView)
            let eye = rotation * SIMD4(scene.eyeInGlobeRadii, 0)
            eyeAndVisibility = SIMD4(eye.x, eye.y, eye.z, visibility)

            let sun = GlobeLightUniform.earthDirection(latitudeDegrees: scene.light.subsolarLatitudeDegrees,
                                                       longitudeDegrees: scene.light.subsolarLongitudeDegrees)
            light = GlobeLightUniform.resolve(settings: scene.light, lightDirection: sun,
                                               renderSurfaceMode: scene.surface,
                                               transition: scene.globe.transition, zoom: scene.zoom)
        }
    }

    private struct FragmentUniform {
        let eyeAndVisibility: SIMD4<Float>
        let light: GlobeLightUniform
        let rotationAndCoverage: SIMD4<Float>
    }

    private let maskURL: URL?
    private let state: MTLRenderPipelineState

    static func make(_ build: SharedGPUResourceBuild) throws -> CloudPipeline {
        try CloudPipeline(build: build)
    }

    private init(build: SharedGPUResourceBuild) throws {
        maskURL = build.resourceBundle.url(forResource: "blue_marble_clouds", withExtension: "ktx")
        state = try PostProcessingPipelineStates.makeState(fragment: "cloudFragmentShader",
                                                           vertex: "cloudVertexShader",
                                                           pixelFormat: build.pixelFormat,
                                                           destination: .output,
                                                           blend: .overMap,
                                                           build: build)
    }

    /// A single-channel cube with its mip chain, loaded only on first use.
    /// From NASA Blue Marble's cloud_combined_2048.jpg (see README):
    /// xcrun TextureConverter --mode=Convert --equirect_to_cubemap --format=R8
    ///     --disable_annotation --output=blue_marble_clouds.ktx cloud_combined_2048.jpg
    func makeMask() -> MTLTexture? {
        guard let maskURL else { return nil }
        let texture = try? MTKTextureLoader(device: state.device).newTexture(URL: maskURL, options: [
            .SRGB: false, .textureStorageMode: MTLStorageMode.private.rawValue
        ])
        texture?.label = "Blue Marble clouds"
        return texture
    }

    func draw(projection: Projection, mask: MTLTexture, time: TimeInterval, coverage: Float,
              encoder: MTLRenderCommandEncoder) {
        let phase = time.truncatingRemainder(dividingBy: Self.driftPeriod) / Self.driftPeriod
        let angle = Float(phase) * 2 * Float.pi
        var rays = projection.rays
        var uniform = FragmentUniform(eyeAndVisibility: projection.eyeAndVisibility,
                                      light: projection.light,
                                      rotationAndCoverage: SIMD4(cos(angle), sin(angle), coverage, 0))
        encoder.setRenderPipelineState(state)
        encoder.setVertexBytes(&rays, length: MemoryLayout<matrix_float4x4>.stride, index: 0)
        encoder.setFragmentBytes(&uniform, length: MemoryLayout<FragmentUniform>.stride, index: 0)
        encoder.setFragmentTexture(mask, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
