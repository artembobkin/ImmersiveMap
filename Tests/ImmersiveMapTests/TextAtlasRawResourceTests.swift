// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CryptoKit
@testable import ImmersiveMap
@testable import ImmersiveMapBakedText
import Metal
import XCTest

/// The text atlases ship as raw BGRA8 pixels next to their JSON metrics:
/// the file is exactly the atlas the JSON describes, and `TextAtlas`
/// uploads it byte for byte.
final class TextAtlasRawResourceTests: XCTestCase {
    private let atlasNames = ["atlas", "atlas_thin"]

    func testEveryAtlasShipsItsPixelsRawAtTheSizeTheMetricsDescribe() throws {
        for name in atlasNames {
            let jsonURL = try XCTUnwrap(BakedTextResourceBundle.bundle()?.url(forResource: name, withExtension: "json"), "\(name).json ships")
            let pixelsURL = try XCTUnwrap(BakedTextResourceBundle.bundle()?.url(forResource: name, withExtension: "bgra"), "\(name).bgra ships")
            let atlas = try JSONDecoder().decode(AtlasData.self, from: Data(contentsOf: jsonURL)).atlas
            let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: pixelsURL.path)[.size] as? Int)
            XCTAssertEqual(size, atlas.width * atlas.height * 4,
                           "\(name).bgra holds one BGRA8 pixel per texel of the \(atlas.width)x\(atlas.height) atlas")
        }
    }

    /// The atlases are baked in ImmersiveMapCore (`crates/map-assets/labels`,
    /// whose README records these digests), and the package ships a copy,
    /// since SwiftPM takes its resources from the package alone: each JSON
    /// as it is, and each image's pixels as raw BGRA where the core keeps a
    /// WebP. So the metrics are checked by the file's digest and the pixels
    /// by the digest of what the core's image decodes to, RGBA with the top
    /// row first. A new bake changes the core's files and README first, then
    /// this copy (`Tools/TextAtlas/import_text_atlases.sh`) and these values
    /// together, so a copy that drifted from the core's fails here.
    func testBundledAtlasesAreTheOnesImmersiveMapCoreRecords() throws {
        let recorded = [
            "atlas": (metrics: "7fe1d572a48a74232661fcba7f6c4f1c79baf0179d44aafba65dbdf8a0b384e2",
                      pixels: "1d29599c52cb0042bd13e2dd5b34af32aba982b2c1a88b27af2626609f6dd149"),
            "atlas_thin": (metrics: "6557b0a4ebdcc1fbfde0784e41d727c6e8c57f2086e0061267b1dc14182560f6",
                           pixels: "62423df3ec01339073c9d1b226f720072ddf4e8bf65c8d34d6c0ea917604b3fe"),
        ]
        for name in atlasNames {
            let digests = try XCTUnwrap(recorded[name])
            let jsonURL = try XCTUnwrap(BakedTextResourceBundle.bundle()?.url(forResource: name, withExtension: "json"), "\(name).json ships")
            let pixelsURL = try XCTUnwrap(BakedTextResourceBundle.bundle()?.url(forResource: name, withExtension: "bgra"), "\(name).bgra ships")

            XCTAssertEqual(Self.hexDigest(of: try Data(contentsOf: jsonURL)), digests.metrics,
                           "\(name).json is the core's file")

            var pixels = try Data(contentsOf: pixelsURL)
            XCTAssertEqual(pixels.count % 4, 0)
            // BGRA to the RGBA the core's digest is taken over.
            pixels.withUnsafeMutableBytes { bytes in
                for offset in stride(from: 0, to: bytes.count - 3, by: 4) {
                    bytes.swapAt(offset, offset + 2)
                }
            }
            XCTAssertEqual(Self.hexDigest(of: pixels), digests.pixels,
                           "\(name).bgra holds the pixels of the core's \(name).webp")
        }
    }

    private static func hexDigest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testTheAtlasUploadsTheFileByteForByte() throws {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let bundle = try XCTUnwrap(BakedTextResourceBundle.bundle())
        let atlas = BakedGlyphAtlas(device: device, source: BakedGlyphSource(bundle: bundle), bundle: bundle)
        let pixelsURL = try XCTUnwrap(bundle.url(forResource: "atlas", withExtension: "bgra"))
        let file = try Data(contentsOf: pixelsURL)

        let texture = atlas.texture(for: .bold)
        XCTAssertEqual(texture.pixelFormat, .bgra8Unorm)
        XCTAssertEqual(texture.storageMode, .private, "The atlas keeps no CPU copy")
        XCTAssertEqual(file.count, texture.width * texture.height * 4)

        // The private texture is read back through a shared copy.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: texture.width,
                                                                  height: texture.height,
                                                                  mipmapped: false)
        descriptor.storageMode = .shared
        let copy = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
        let blit = try XCTUnwrap(commandBuffer.makeBlitCommandEncoder())
        blit.copy(from: texture, to: copy)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        var readback = [UInt8](repeating: 0, count: file.count)
        copy.getBytes(&readback,
                      bytesPerRow: texture.width * 4,
                      from: MTLRegionMake2D(0, 0, texture.width, texture.height),
                      mipmapLevel: 0)
        XCTAssertTrue(readback.elementsEqual(file), "What the GPU holds is the file")
    }
}
