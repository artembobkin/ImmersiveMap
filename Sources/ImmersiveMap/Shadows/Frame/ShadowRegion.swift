// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// A part of a previously rendered depth slice. The hardware scissor
/// protects all other texels. The same rectangle in clip space also
/// rejects meshes before Metal has to transform any of their vertices.
struct ShadowRegion {
    let scissor: MTLScissorRect
    let minimum: SIMD2<Float>
    let maximum: SIMD2<Float>

    func clip(_ matrix: matrix_float4x4) -> MeshClip {
        MeshClip(matrix, minimum: minimum, maximum: maximum)
    }

    init(x: Range<Int>, y: Range<Int>, side: Int) {
        scissor = MTLScissorRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count)
        let step = 2 / Float(side)
        // Metal's framebuffer origin is the upper left. Include one
        // extra texel in the CPU test for projection rounding.
        minimum = SIMD2(Float(x.lowerBound - 1) * step - 1, 1 - Float(y.upperBound + 1) * step)
        maximum = SIMD2(Float(x.upperBound + 1) * step - 1, 1 - Float(y.lowerBound - 1) * step)
    }
}

/// Value snapshots of the casters drawn into one window. No tile, mesh
/// or Metal resource is retained by the shadow cache. The fit is anchored
/// to the map, so unchanged keys cover the same texels even during a pan.
struct ShadowFootprints {
    enum Change {
        case unchanged
        case region(ShadowRegion)
        case full
    }

    enum Caster: Hashable {
        case buildings(ShadowMapReuseController.CasterKey)
        case hidden(ShadowMapReuseController.CasterKey, String)
        case models(StaticModelCasterKey)
    }

    private struct Rect {
        let low: SIMD2<Float>
        let high: SIMD2<Float>
    }

    private var rects: [Caster: Rect] = [:]

    /// A shadow projection is affine. Sum the contributions of each
    /// axis to bound all eight corners, including a tall clamped caster.
    mutating func add(_ caster: Caster, matrix: matrix_float4x4,
                      minimum: SIMD3<Float>, maximum: SIMD3<Float>) -> Bool {
        guard all(minimum .<= maximum),
              matrix.columns.0.w == 0, matrix.columns.1.w == 0,
              matrix.columns.2.w == 0, matrix.columns.3.w == 1 else { return false }
        let center = matrix * SIMD4((minimum + maximum) * 0.5, 1)
        let half = (maximum - minimum) * 0.5
        let radius = abs(matrix.columns.0 * half.x) + abs(matrix.columns.1 * half.y) + abs(matrix.columns.2 * half.z)
        let point = SIMD2(center.x, -center.y)
        let extent = SIMD2(radius.x, radius.y)
        let low = point - extent
        let high = point + extent
        guard low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite else { return false }
        rects[caster] = Rect(low: low, high: high)
        return true
    }

    /// Added and removed casters both matter. A replacement hides only
    /// the volumes that name it, counted here as negative casters.
    func change(from previous: Self, side: Int) -> Change {
        var low = SIMD2<Float>(repeating: .infinity)
        var high = -low
        let margin = 4 / Float(side) // two texels in clip coordinates
        func include(_ rect: Rect) {
            guard rect.high.min() >= -1 - margin, rect.low.max() <= 1 + margin else { return }
            low = simd_min(low, rect.low)
            high = simd_max(high, rect.high)
        }
        for (key, rect) in previous.rects where rects[key] == nil { include(rect) }
        for (key, rect) in rects where previous.rects[key] == nil { include(rect) }
        guard low.x <= high.x else { return .unchanged }

        func pixels(_ a: Float, _ b: Float) -> Range<Int> {
            let start = (max(-1, a - margin) + 1) * 0.5 * Float(side)
            let end = (min(1, b + margin) + 1) * 0.5 * Float(side)
            return Int(floor(start))..<Int(ceil(end))
        }
        let x = pixels(low.x, high.x)
        let y = pixels(low.y, high.y)
        guard !x.isEmpty, !y.isEmpty else { return .unchanged }
        // Loading a depth attachment has a cost on a tile-based GPU.
        // Keep the fast full clear when most of the window is dirty.
        if x.count * y.count * 2 >= side * side { return .full }
        return .region(ShadowRegion(x: x, y: y, side: side))
    }

    static func resolve(frameContext: FrameContext, slot: ShadowCascadeSlot) -> Self? {
        guard frameContext.services.groundRelief == nil,
              let light = frameContext.shadowFrameState?.lightProjectionView(for: slot) else { return nil }
        let scene = frameContext.state[SceneModelFrameState.self]
        guard !scene.hasMovingShadowCasters else { return nil }
        var result = Self()
        for (key, matrix) in scene.staticShadowCasters {
            guard result.add(.models(key), matrix: light * matrix,
                             minimum: .zero, maximum: SIMD3(repeating: 1)) else { return nil }
        }
        let buildings = frameContext.state[BuildingFrameState.self]
        let flat = frameContext.resolvedPresentation.flatRenderState
        for (index, placement) in buildings.standingPlacements.enumerated() {
            let steps = buildings.standingRiseSteps
            let step = index < steps.count ? steps[index] : 1
            guard step > 0 else { continue }
            let key = ShadowMapReuseController.casterKey(placement, riseStep: step)
            let matrix = light * BuildingExtrusionDrawer.placementMatrix(placement, heightScale: step, flatRenderState: flat)
            let tile = placement.buildingTile
            let box = tile.bounds.whole
            guard result.add(.buildings(key), matrix: matrix, minimum: box.minimum, maximum: box.maximum) else { return nil }
            for id in tile.modelRanges.keys where scene.drawnModelIDs.contains(id) {
                guard let bounds = tile.bounds.replaced[id],
                      result.add(.hidden(key, id), matrix: matrix,
                                 minimum: bounds.minimum, maximum: bounds.maximum) else { return nil }
            }
        }
        return result
    }
}
