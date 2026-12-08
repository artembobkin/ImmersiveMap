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
        // The new glyphs are asked for together, so they are drawn together.
        var missing: [GlyphKey] = []
        var lastKey: UInt32?
        for vertex in vertices where vertex.glyph != lastKey {
            lastKey = vertex.glyph
            let key = GlyphKey(rawValue: vertex.glyph)
            if keptOrigins[vertex.glyph] == nil, missing.contains(key) == false {
                missing.append(key)
            }
        }
        if missing.isEmpty == false {
            for (key, origin) in zip(missing, glyphs.hold(missing)) {
                keptOrigins[key.rawValue] = origin
            }
        }
        for index in vertices.indices {
            if let origin = keptOrigins[vertices[index].glyph] {
                vertices[index].uv += origin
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
