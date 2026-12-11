// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Mirror of `TilePaletteColor` in TilePalette.h: one colour of the frame's
/// palette, final for the frame.
struct TilePaletteColor: Equatable {
    var color: SIMD4<Float>
}

/// The frame's palette, as the tile drawers bind it: every tile pipeline
/// reads a style's colour from it (`TilePolygonStyle.paletteIndex`), at
/// the same buffer index of the vertex and the fragment stage.
struct TilePaletteFrame: FrameState {
    /// Mirror of `kTilePaletteBufferIndex` in TilePalette.h.
    static let bufferIndex = 20

    /// The colours of this frame, nil before the palette's subsystem has
    /// run (a frame then draws no tile).
    var buffer: MTLBuffer?
    /// A hash of the colours of this frame: equal revisions are the same
    /// colours, what a texture drawn from the tiles keeps until it changes
    /// (`RasterTileRenderSubsystem`).
    var revision: UInt64 = 0
    /// The colours of this frame on the CPU, what the buffer holds: the
    /// labels, whose colours are a draw's uniforms, read them here.
    var colors: [SIMD4<Float>] = []

    init() {}

    init(buffer: MTLBuffer, revision: UInt64, colors: [SIMD4<Float>]) {
        self.buffer = buffer
        self.revision = revision
        self.colors = colors
    }

    /// A colour of this frame, transparent for one the palette has not.
    func color(_ id: ImmersiveMapColorID) -> SIMD4<Float> {
        let index = Int(id.index)
        return index < colors.count ? colors[index] : SIMD4<Float>(repeating: 0)
    }

    /// A colour of this frame, its RGB alone: a label's colour, whose
    /// opacity is the label's own.
    func rgb(_ id: ImmersiveMapColorID) -> SIMD3<Float> {
        let color = color(id)
        return SIMD3<Float>(color.x, color.y, color.z)
    }

    /// Binds the palette to both stages of the encoder's tile draws.
    func bind(encoder: MTLRenderCommandEncoder) {
        guard let buffer else { return }
        encoder.setVertexBuffer(buffer, offset: 0, index: Self.bufferIndex)
        encoder.setFragmentBuffer(buffer, offset: 0, index: Self.bufferIndex)
    }
}

/// Writes the frame's palette: the colours of the style's palette
/// (`ImmersiveMapPalette`, read from the settings, so a palette changed on
/// an open map shows in the next frame), each resolved on the CPU for the
/// frame, the globe's look handed over to the plane's by the air
/// (`FrameContext.groundHandover`, 1 on the plane) and a look switched at
/// a camera zoom read at the planning zoom, the one the styles' fades are
/// read at. The tiles name a colour by its place, and every tile pipeline
/// reads it from here, so the GPU decides nothing of a colour. The labels
/// read the same colours on the CPU (`TilePaletteFrame.colors`): their
/// colours are a draw's uniforms.
///
/// One buffer per frame in flight (`InFlightFramePool`), the frame's slot
/// written in `update` while the GPU may still read the others, so a
/// colour never changes under a frame on its way. First in the graph:
/// every subsystem that draws a tile reads the frame's palette
/// (`TilePaletteFrame`).
final class TilePaletteRenderSubsystem: RenderSubsystem {
    let name: String = "TilePalette"

    private let device: MTLDevice
    private var buffers: [MTLBuffer?]
    private var resolved: [TilePaletteColor] = []

    init(device: MTLDevice) {
        self.device = device
        self.buffers = Array(repeating: nil, count: InFlightFramePool.inFlightFramesCount)
    }

    func update(frameContext: FrameContext) {
        let palette = frameContext.services.settings.mapStyle.palette
        let handover = frameContext.groundHandover
        let cameraZoom = Float(frameContext.planningZoom)
        resolved.removeAll(keepingCapacity: true)
        for color in palette.frameColors {
            resolved.append(TilePaletteColor(color: color.resolved(handover: handover, cameraZoom: cameraZoom)))
        }
        let slot = min(max(frameContext.frameSlotIndex, 0), buffers.count - 1)
        let length = max(resolved.count, 1) * MemoryLayout<TilePaletteColor>.stride
        if buffers[slot] == nil || (buffers[slot]?.length ?? 0) < length {
            buffers[slot] = device.makeBuffer(length: length, options: .storageModeShared)
            buffers[slot]?.label = "TilePalette \(slot)"
        }
        guard let buffer = buffers[slot] else {
            frameContext.state[TilePaletteFrame.self] = TilePaletteFrame()
            return
        }
        var revision: UInt64 = 14_695_981_039_346_656_037
        resolved.withUnsafeBytes { bytes in
            buffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            for byte in bytes {
                revision = (revision ^ UInt64(byte)) &* 1_099_511_628_211
            }
        }
        frameContext.state[TilePaletteFrame.self] = TilePaletteFrame(buffer: buffer,
                                                                     revision: revision,
                                                                     colors: resolved.map(\.color))
    }
}
