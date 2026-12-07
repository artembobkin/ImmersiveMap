// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal

/// The text of the map on the GPU: the source its glyphs come from, the
/// layout that sets a string with it and the atlas the draws sample
/// (`GlyphSource`, `TextLayout`, `GlyphAtlas`). One per source for the
/// process (`TextAtlasLibrary`): a glyph's picture is uploaded once.
final class TextAtlas: @unchecked Sendable {
    let layout: TextLayout
    let glyphs: any GlyphAtlas

    private let lock = NSLock()
    /// Where the glyphs of the text drawn outside the tiles are, held for
    /// good: the debug overlay and the tile grid set a few dozen glyphs
    /// over and over.
    private var keptOrigins: [UInt32: SIMD2<Float>] = [:]

    init(device: MTLDevice, source: any GlyphSource) {
        self.layout = TextLayout(source: source)
        self.glyphs = source.makeAtlas(device: device)
    }

    func texture(for weight: LabelFontWeight) -> MTLTexture {
        glyphs.texture(for: weight)
    }

    /// Places vertices the layout just made in the atlas, for text drawn
    /// outside the tiles (`GlyphQuadVertex`). The glyphs stay held.
    func place<Vertex: GlyphQuadVertex>(_ vertices: inout [Vertex]) {
        lock.lock()
        defer { lock.unlock() }
        var lastKey: UInt32?
        var lastOrigin: SIMD2<Float>?
        for index in vertices.indices {
            let key = vertices[index].glyph
            if key != lastKey {
                lastKey = key
                if let kept = keptOrigins[key] {
                    lastOrigin = kept
                } else {
                    lastOrigin = glyphs.hold([GlyphKey(rawValue: key)])[0]
                    keptOrigins[key] = lastOrigin
                }
            }
            if let lastOrigin {
                vertices[index].uv += lastOrigin
            } else {
                vertices[index].uv = GlyphAtlasEmptyTexel.uv
            }
        }
    }
}

/// The text atlases of the process, one per source of glyphs a map of
/// the process names (`ImmersiveMapTextGlyphs`), shared by every renderer
/// (`SharedRenderResources`). An atlas is made when a renderer first asks
/// for its source, so a process whose maps all draw with one source holds
/// one atlas.
final class TextAtlasLibrary: SharedGPUResources, @unchecked Sendable {
    private let device: MTLDevice
    private let lock = NSLock()
    private var atlases: [String: TextAtlas] = [:]

    init(device: MTLDevice) {
        self.device = device
    }

    func atlas(for glyphs: ImmersiveMapTextGlyphs) -> TextAtlas {
        lock.lock()
        defer { lock.unlock() }
        if let atlas = atlases[glyphs.identity] {
            return atlas
        }
        let atlas = TextAtlas(device: device, source: glyphs.makeSource())
        atlases[glyphs.identity] = atlas
        return atlas
    }

    static func make(_ build: SharedGPUResourceBuild) -> TextAtlasLibrary {
        TextAtlasLibrary(device: build.device)
    }
}
