// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Compression
import Foundation
import Metal

/// Shared across views, render passes, sample counts, tiles and zooms.
/// IMSF v1 has one mip pyramid per stable material slot. An equally
/// numbered colour and normal map shares a packed RGBA layer.
final class ModelTileSurfaces {
    let texture: MTLTexture
    let sampler: MTLSamplerState

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var devices: [ObjectIdentifier: ModelTileSurfaces] = [:]
    }
    private static let cache = Cache()

    static func shared(device: MTLDevice, bundle: Bundle) throws -> ModelTileSurfaces {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        let key = ObjectIdentifier(device)
        if let existing = cache.devices[key] { return existing }
        let surfaces = try ModelTileSurfaces(device: device, bundle: bundle)
        cache.devices[key] = surfaces
        return surfaces
    }

    private init(device: MTLDevice, bundle: Bundle) throws {
        let pyramid = (0...8).map { 256 >> $0 }
        let layers = Self.read(bundle: bundle, pyramid: pyramid)
        // A missing asset in a custom bundle leaves the buildings painted.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                                   width: layers == nil ? 1 : 256,
                                                                   height: layers == nil ? 1 : 256,
                                                                   mipmapped: layers != nil)
        descriptor.textureType = .type2DArray
        descriptor.arrayLength = layers?.count ?? 1
        descriptor.usage = .shaderRead
        #if os(macOS)
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        #else
        descriptor.storageMode = .shared
        #endif
        let sampling = MTLSamplerDescriptor()
        sampling.minFilter = .linear
        sampling.magFilter = .linear
        sampling.mipFilter = .linear
        sampling.sAddressMode = .repeat
        sampling.tAddressMode = .repeat
        sampling.maxAnisotropy = 4
        guard let image = device.makeTexture(descriptor: descriptor),
              let sampler = device.makeSamplerState(descriptor: sampling)
        else { throw ModelTileMeshError.allocationFailed }
        image.label = "Shared model surfaces"
        self.texture = image
        self.sampler = sampler
        let pixels = layers?.pixels ?? Data([128, 128, 255, 255])
        pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let start = bytes.baseAddress else { return }
            var offset = 0
            for layer in 0..<image.arrayLength {
                for mip in 0..<image.mipmapLevelCount {
                    let side = image.width >> mip
                    image.replace(region: MTLRegionMake2D(0, 0, side, side),
                                  mipmapLevel: mip, slice: layer,
                                  withBytes: start.advanced(by: offset),
                                  bytesPerRow: side * 4, bytesPerImage: side * side * 4)
                    offset += side * side * 4
                }
            }
        }
    }

    private static func read(bundle: Bundle, pyramid: [Int]) -> (count: Int, pixels: Data)? {
        guard let url = bundle.url(forResource: "surfaces-v1", withExtension: "bin"),
              let file = try? Data(contentsOf: url), file.count > 6,
              file.prefix(4).elementsEqual("IMSF".utf8), file[4] == 1, file[5] > 0
        else { return nil }
        let count = Int(file[5])
        let size = count * pyramid.reduce(0) { $0 + $1 * $1 * 4 }
        var pixels = Data(count: size)
        let n = pixels.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            file.withUnsafeBytes { (compressed: UnsafeRawBufferPointer) in
                compression_decode_buffer(out.baseAddress!.assumingMemoryBound(to: UInt8.self), size,
                                          compressed.baseAddress!.advanced(by: 6).assumingMemoryBound(to: UInt8.self),
                                          file.count - 6, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? (count, pixels) : nil
    }
}
