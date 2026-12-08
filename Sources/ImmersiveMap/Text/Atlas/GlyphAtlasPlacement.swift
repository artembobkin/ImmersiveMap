// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// A face a tile's glyphs are drawn from, beside the number the tile's
/// vertices name it by (`GlyphKey.face`): the number the process that
/// prepared the tile gave it, which the process that draws the tile
/// reads the face from and numbers again.
struct TileGlyphFace: Sendable {
    var number: UInt32
    var face: GlyphFace

    /// The faces the glyphs of `vertices` name, each once.
    static func collect(from vertices: [[LabelVertex]]) -> [TileGlyphFace] {
        var numbers: [UInt32] = []
        var last: UInt32?
        for vertex in vertices.joined() {
            let number = GlyphKey(rawValue: vertex.glyph).face
            guard number != last else {
                continue
            }
            last = number
            if numbers.contains(number) == false {
                numbers.append(number)
            }
        }
        return numbers.compactMap { number in
            GlyphFaceRegistry.shared.face(numbered: number).map { TileGlyphFace(number: number, face: $0) }
        }
    }
}

/// The hold of a tile's glyphs in the atlas, given back when the tile
/// goes.
final class GlyphLease: @unchecked Sendable {
    private let atlas: any GlyphAtlas
    private let keys: [GlyphKey]

    init(atlas: any GlyphAtlas, keys: [GlyphKey]) {
        self.atlas = atlas
        self.keys = keys
    }

    deinit {
        atlas.release(keys)
    }
}

/// A tile's label glyphs in the atlas: whether they are placed yet, and
/// the hold of them once they are.
///
/// A tile whose glyphs are all in the atlas is placed as it is uploaded.
/// One with a glyph still to be drawn is handed to the frames at once
/// with its text not ready, so the ground never waits for a picture, and
/// a background job draws the glyphs, places the vertices and marks the
/// text ready (`MetalTileFactory`). The frames offer a tile's labels only
/// once it is ready (`MetalTile.isTextReady`), since until then its
/// vertices name no place in the atlas.
final class TileGlyphs: @unchecked Sendable {
    private let lock = NSLock()
    private var lease: GlyphLease?
    private var ready = false

    /// Glyphs still to be placed.
    init() {}

    /// Glyphs placed already.
    init(lease: GlyphLease?) {
        self.lease = lease
        self.ready = true
    }

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready
    }

    func finish(lease: GlyphLease?) {
        lock.lock()
        self.lease = lease
        ready = true
        lock.unlock()
    }
}

/// The step between the layout and a draw: the glyphs the vertices name
/// are held in the atlas, and each vertex's `uv` moves from its picture's
/// own texels to the picture's place in the atlas (`GlyphQuadVertex`). A
/// set of vertices takes the step once.
enum GlyphAtlasPlacement {
    /// What a try at placing came to.
    enum Outcome {
        /// The vertices are placed. The hold is nil when they name no
        /// glyph the atlas shows.
        case placed(GlyphLease?)
        /// A glyph is still to be drawn, and nothing was changed.
        case awaitsDrawing
    }

    /// Places the vertices, drawing the glyphs the atlas does not have
    /// on this thread.
    /// - Parameter faces: the faces the vertices' numbers stand for, for
    ///   vertices another process wrote. Nil for vertices of this
    ///   process, whose numbers are its own.
    /// - Returns: the hold of the glyphs placed, nil when there are none.
    static func place<Vertex: GlyphQuadVertex>(_ spans: [UnsafeMutableBufferPointer<Vertex>],
                                               faces: [TileGlyphFace]?,
                                               in atlas: any GlyphAtlas) -> GlyphLease? {
        guard case .placed(let lease) = place(spans, faces: faces, hold: atlas.hold, in: atlas) else {
            return nil
        }
        return lease
    }

    /// Places the vertices, drawing the glyphs the atlas does not have
    /// on this thread, and changes nothing when they cannot be drawn now.
    static func placeIfDrawable<Vertex: GlyphQuadVertex>(_ spans: [UnsafeMutableBufferPointer<Vertex>],
                                                         faces: [TileGlyphFace]?,
                                                         in atlas: any GlyphAtlas) -> Outcome {
        place(spans, faces: faces, hold: atlas.holdIfDrawable, in: atlas)
    }

    /// Places the vertices if every glyph they name is in the atlas
    /// already, and changes nothing otherwise.
    static func placeIfPresent<Vertex: GlyphQuadVertex>(_ spans: [UnsafeMutableBufferPointer<Vertex>],
                                                        faces: [TileGlyphFace]?,
                                                        in atlas: any GlyphAtlas) -> Outcome {
        place(spans, faces: faces, hold: atlas.holdIfPresent, in: atlas)
    }

    private static func place<Vertex: GlyphQuadVertex>(_ spans: [UnsafeMutableBufferPointer<Vertex>],
                                                       faces: [TileGlyphFace]?,
                                                       hold: ([GlyphKey]) -> [SIMD2<Float>?]?,
                                                       in atlas: any GlyphAtlas) -> Outcome {
        var faceNumbers: [UInt32: UInt32]?
        if let faces {
            var numbers: [UInt32: UInt32] = [:]
            for face in faces {
                numbers[face.number] = GlyphFaceRegistry.shared.number(of: face.face)
            }
            faceNumbers = numbers
        }

        // The glyphs the vertices name, each once, by the key as written.
        var indexByWrittenKey: [UInt32: Int] = [:]
        var keys: [GlyphKey?] = []
        for span in spans {
            var last: UInt32?
            for vertex in span where vertex.glyph != last {
                last = vertex.glyph
                guard indexByWrittenKey[vertex.glyph] == nil else {
                    continue
                }
                indexByWrittenKey[vertex.glyph] = keys.count
                let written = GlyphKey(rawValue: vertex.glyph)
                if let faceNumbers {
                    keys.append(faceNumbers[written.face].map { GlyphKey(face: $0, glyph: written.glyph) })
                } else {
                    keys.append(written)
                }
            }
        }
        guard keys.isEmpty == false else {
            return .placed(nil)
        }

        let known = keys.compactMap { $0 }
        guard let knownOrigins = hold(known) else {
            return .awaitsDrawing
        }
        var origins: [SIMD2<Float>?] = []
        origins.reserveCapacity(keys.count)
        var held: [GlyphKey] = []
        var knownIndex = 0
        for key in keys {
            guard let key else {
                origins.append(nil)
                continue
            }
            let origin = knownOrigins[knownIndex]
            knownIndex += 1
            origins.append(origin)
            if origin != nil {
                held.append(key)
            }
        }

        for span in spans {
            for index in span.indices {
                guard let keyIndex = indexByWrittenKey[span[index].glyph] else {
                    continue
                }
                if let origin = origins[keyIndex] {
                    span[index].uv += origin
                    if let key = keys[keyIndex] {
                        span[index].glyph = key.rawValue
                    }
                } else {
                    span[index].uv = GlyphAtlasEmptyTexel.uv
                }
            }
        }
        return .placed(held.isEmpty ? nil : GlyphLease(atlas: atlas, keys: held))
    }
}
