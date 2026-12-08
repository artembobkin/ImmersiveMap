// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import MetalPerformanceShaders

/// A glyph as Core Text draws it, before it is a distance field: a byte
/// of coverage per pixel, row major, top row first, 255 fully inside.
package struct GlyphCoverage: Sendable {
    package var width: Int
    package var height: Int
    package var pixels: [UInt8]

    package init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

/// The distance fields of many glyphs at once, on the GPU, by Apple's own
/// kernels (`MPSImageEuclideanDistanceTransform`).
///
/// The glyphs of a batch are laid on one page. The page is cut into what
/// is inside a glyph and what is outside, the distance to each is
/// measured, and the field is the one less the other. The glyphs lie
/// side by side: each comes with a margin of half the range, so another
/// glyph's ink is past the end of the range.
///
/// The transform tells only a pixel that is ink from one that is not, so
/// the antialiasing of the coverage is lost. `scale` buys it back: a
/// glyph drawn at twice the size has a field four times finer, averaged
/// down.
///
/// Called from any thread but not for the frame's own work: it waits for
/// the GPU.
final class GlyphDistanceFieldBuilder: @unchecked Sendable {
    /// Pixels of a glyph's coverage per texel of its field, 1 or 2.
    static let scale = 1
    /// The glyphs of one page, which bounds its memory and how long it
    /// keeps the GPU from a frame.
    static let batchLimit = 64

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    /// Guards the kernels, which are encoded by one thread at a time.
    private let lock = NSLock()
    private let inside: MPSImageThresholdBinary
    private let outside: MPSImageThresholdBinaryInverse
    private let transform: MPSImageEuclideanDistanceTransform
    private let toEdge: MPSImageAdd
    private let difference: MPSImageSubtract
    private let shrink: MPSImageBilinearScale
    private let scale: Int

    /// - Parameter range: the width of the field's range in texels.
    /// - Returns: nil on a device the kernels do not run on, which no
    ///   device of the systems the engine supports is.
    init?(device: MTLDevice, range: Float, scale: Int = GlyphDistanceFieldBuilder.scale) {
        guard MPSSupportsMTLDevice(device),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        queue.label = "ImmersiveMap.GlyphDistanceField"
        self.device = device
        self.queue = queue
        self.scale = scale
        let pixelRange = range * Float(scale)
        inside = MPSImageThresholdBinary(device: device,
                                         thresholdValue: 0.5,
                                         maximumValue: 1,
                                         linearGrayColorTransform: nil)
        outside = MPSImageThresholdBinaryInverse(device: device,
                                                 thresholdValue: 0.5,
                                                 maximumValue: 1,
                                                 linearGrayColorTransform: nil)
        transform = MPSImageEuclideanDistanceTransform(device: device)
        // Past the range's end a distance need only be large.
        transform.searchLimitRadius = pixelRange / 2 + 2
        // The transform measures to the centre of the nearest pixel, and
        // the edge runs half a pixel before it.
        toEdge = MPSImageAdd(device: device)
        toEdge.secondaryScale = 0
        toEdge.bias = -0.5
        toEdge.minimumValue = 0
        difference = MPSImageSubtract(device: device)
        difference.primaryScale = 1 / pixelRange
        difference.secondaryScale = 1 / pixelRange
        difference.bias = 0.5
        shrink = MPSImageBilinearScale(device: device)
    }

    /// The fields of `glyphs`, in their order.
    /// - Parameter glyphs: drawn at `scale` pixels per texel, so their
    ///   sides are multiples of it.
    /// - Returns: nil when the GPU did not do the work, as it does not
    ///   for an app in the background.
    func fields(of glyphs: [GlyphCoverage]) -> [GlyphBitmap]? {
        var fields: [GlyphBitmap] = []
        fields.reserveCapacity(glyphs.count)
        for start in stride(from: 0, to: glyphs.count, by: Self.batchLimit) {
            let batch = Array(glyphs[start..<min(start + Self.batchLimit, glyphs.count)])
            guard let page = autoreleasepool(invoking: { pageFields(of: batch) }) else {
                return nil
            }
            fields += page
        }
        return fields
    }

    private func pageFields(of glyphs: [GlyphCoverage]) -> [GlyphBitmap]? {
        let page = Self.layout(glyphs)
        let fieldWidth = page.width / scale
        let fieldHeight = page.height / scale
        // The page goes to the GPU and the fields come back in buffers,
        // which every device and the simulator read and write alike.
        guard let upload = device.makeBuffer(length: page.width * page.height, options: .storageModeShared),
              let download = device.makeBuffer(length: fieldWidth * fieldHeight, options: .storageModeShared),
              let coverage = texture(.r8Unorm, page.width, page.height),
              let inkMask = texture(.r8Unorm, page.width, page.height),
              let blankMask = texture(.r8Unorm, page.width, page.height),
              let toInk = texture(.r32Float, page.width, page.height),
              let toInkEdge = texture(.r32Float, page.width, page.height),
              let toBlank = texture(.r32Float, page.width, page.height),
              let toBlankEdge = texture(.r32Float, page.width, page.height),
              let field = texture(.r8Unorm, page.width, page.height),
              let result = scale == 1 ? field : texture(.r8Unorm, fieldWidth, fieldHeight),
              let commands = queue.makeCommandBuffer(),
              let uploading = commands.makeBlitCommandEncoder() else {
            return nil
        }
        let pixels = upload.contents()
        pixels.initializeMemory(as: UInt8.self, repeating: 0, count: upload.length)
        for (glyph, origin) in zip(glyphs, page.origins) {
            glyph.pixels.withUnsafeBytes { source in
                for row in 0..<glyph.height {
                    pixels.advanced(by: (origin.y + row) * page.width + origin.x)
                        .copyMemory(from: source.baseAddress!.advanced(by: row * glyph.width),
                                    byteCount: glyph.width)
                }
            }
        }
        uploading.copy(from: upload,
                       sourceOffset: 0,
                       sourceBytesPerRow: page.width,
                       sourceBytesPerImage: upload.length,
                       sourceSize: MTLSize(width: page.width, height: page.height, depth: 1),
                       to: coverage,
                       destinationSlice: 0,
                       destinationLevel: 0,
                       destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        uploading.endEncoding()
        lock.lock()
        inside.encode(commandBuffer: commands, sourceTexture: coverage, destinationTexture: inkMask)
        outside.encode(commandBuffer: commands, sourceTexture: coverage, destinationTexture: blankMask)
        transform.encode(commandBuffer: commands, sourceTexture: inkMask, destinationTexture: toInk)
        transform.encode(commandBuffer: commands, sourceTexture: blankMask, destinationTexture: toBlank)
        toEdge.encode(commandBuffer: commands,
                      primaryTexture: toInk,
                      secondaryTexture: toInk,
                      destinationTexture: toInkEdge)
        toEdge.encode(commandBuffer: commands,
                      primaryTexture: toBlank,
                      secondaryTexture: toBlank,
                      destinationTexture: toBlankEdge)
        // Positive inside a glyph, where the blank is what is far.
        difference.encode(commandBuffer: commands,
                          primaryTexture: toBlankEdge,
                          secondaryTexture: toInkEdge,
                          destinationTexture: field)
        if scale != 1 {
            shrink.encode(commandBuffer: commands, sourceTexture: field, destinationTexture: result)
        }
        lock.unlock()
        guard let downloading = commands.makeBlitCommandEncoder() else {
            return nil
        }
        downloading.copy(from: result,
                         sourceSlice: 0,
                         sourceLevel: 0,
                         sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                         sourceSize: MTLSize(width: fieldWidth, height: fieldHeight, depth: 1),
                         to: download,
                         destinationOffset: 0,
                         destinationBytesPerRow: fieldWidth,
                         destinationBytesPerImage: download.length)
        downloading.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else {
            return nil
        }
        return zip(glyphs, page.origins).map { glyph, origin in
            let width = glyph.width / scale
            let height = glyph.height / scale
            var bytes: [UInt8] = []
            bytes.reserveCapacity(width * height)
            for row in 0..<height {
                let start = (origin.y / scale + row) * fieldWidth + origin.x / scale
                bytes.append(contentsOf: UnsafeRawBufferPointer(start: download.contents() + start, count: width))
            }
            return GlyphBitmap(width: width, height: height, pixels: bytes)
        }
    }

    /// Where the glyphs lie on a page: in rows, left to right.
    private static func layout(_ glyphs: [GlyphCoverage]) -> (width: Int, height: Int, origins: [(x: Int, y: Int)]) {
        let area = glyphs.reduce(0) { $0 + $1.width * $1.height }
        let widest = glyphs.map(\.width).max() ?? 1
        let limit = max(widest, Int(Double(area).squareRoot().rounded(.up)))
        var origins: [(x: Int, y: Int)] = []
        var x = 0
        var y = 0
        var rowHeight = 0
        var width = 0
        for glyph in glyphs {
            if x + glyph.width > limit {
                x = 0
                y += rowHeight
                rowHeight = 0
            }
            origins.append((x, y))
            x += glyph.width
            width = max(width, x)
            rowHeight = max(rowHeight, glyph.height)
        }
        return (width, y + rowHeight, origins)
    }

    private func texture(_ format: MTLPixelFormat,
                         _ width: Int,
                         _ height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }
}
