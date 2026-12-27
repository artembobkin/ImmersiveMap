// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Why the bytes of a road tile are no road tile.
enum RoadTileFormatError: Error, Equatable {
    case badMagic
    case unsupportedVersion(UInt32)
    /// The bytes end before the tile does.
    case truncated
    case malformed(String)
}

/// A road tile, version 1 of the format IMRD: the roads of a tile's square
/// as meshes, with what is painted on their decks. The format is
/// ImmersiveMapCore's (the `road-tile` crate, whose `tile.rs` is its
/// reference), shared by the engines, and this is its reader in Swift: a
/// change to the format is made there first and ported here.
///
/// A tile is read whole and checked: nothing of it names what is not there,
/// so what comes back may be handed to the GPU (`PreparedRoadTile`).
struct RoadTile: Equatable {
    /// The zooms there are road tiles at, a pyramid over the same ground as
    /// the model tiles', lighter in the coarser ones. A camera closer than
    /// the deepest zoom sees the deepest zoom's tiles, and one farther than
    /// the coarsest sees the map's own flat roads. The core's `road-tile`
    /// names the same zooms (`COARSEST_ZOOM`, `DEEPEST_ZOOM`).
    static let zooms = 13...16

    /// The coarsest zoom whose tiles hold every road of their square (the
    /// core's `EVERY_ROAD_ZOOM`). A coarser tile holds the bridges of its
    /// square alone, so the map's own flat roads draw under it.
    static let everyRoadZoom = 14

    static let magic: [UInt8] = Array("IMRD".utf8)
    static let version: UInt32 = 1
    static let headerByteCount = 60
    static let styleByteCount = 10
    /// The bytes of an object after its id.
    static let objectByteCount = 52
    static let lineByteCount = 24
    static let markByteCount = 28
    static let deckVertexStride = 16
    static let plainVertexStride = 8
    static let shadowVertexStride = 8
    /// The step of the grid the tile's west and south edges are.
    static let gridOrigin: Float = 8192
    /// The steps of the grid across the tile.
    static let gridTile: Float = 49152
    static let mostVertices = 65_535
    /// The lines, the marks and the hatches an object may have: what a
    /// fragment of its deck is asked about, each one.
    static let mostLines = 8
    static let mostMarks = 8
    static let mostHatches = 4
    static let mostHatchPoints = 16
    static let castsShadow: UInt8 = 1
    static let takesShadows: UInt8 = 2
    /// The kind of an object that is driven or walked on: the only one with
    /// u, v and markings.
    static let deckKind: UInt8 = 0
    /// Every kind there is: deck, underside, side, rail, pier, structure.
    static let kinds: ClosedRange<UInt8> = 0...5
    /// The kinds of a mark: stop line, crossing, arrow, text.
    static let markKinds: Set<UInt8> = [0, 1, 3, 4]

    struct LineStyle: Equatable {
        var colour: UInt8
        var widthMillimetres: UInt16
        var dashCentimetres: UInt16
        var gapCentimetres: UInt16
        var pairMillimetres: UInt16
    }

    /// A straight run of paint in u and v.
    struct Line: Equatable {
        var style: UInt16
        var v0: Float
        var v1: Float
        var u0: Float
        var u1: Float
        var phase: Float
    }

    /// A figure painted once, in a rectangle of the deck.
    struct Mark: Equatable {
        var kind: UInt8
        var detail: UInt8
        var colour: UInt8
        var u: Float
        var v: Float
        var turn: Float
        var width: Float
        var length: Float
        var step: Float
    }

    /// Stripes inside a ring of a deck.
    struct Hatch: Equatable {
        var colour: UInt8
        var stripe: Float
        var gap: Float
        var turn: Float
        /// Each point v and then u.
        var ring: [SIMD2<Float>]
    }

    /// A run of the tile's triangles drawn as one: a piece of a road's
    /// deck, or of what holds it up.
    struct Object: Equatable {
        var id: String
        var fragment: UInt32
        var kind: UInt8
        var level: Int8
        var castsShadow: Bool
        var takesShadows: Bool
        var material: UInt8
        var firstVertex: Int
        var vertexCount: Int
        var firstIndex: Int
        var indexCount: Int
        var firstLine: Int
        var lineCount: Int
        var firstMark: Int
        var markCount: Int
        var firstHatch: Int
        var hatchCount: Int
        var firstShadowIndex: Int
        var shadowIndexCount: Int

        var isDeck: Bool { kind == RoadTile.deckKind }
    }

    var zoom: Int
    var x: Int
    var y: Int
    /// Centimetres above the map's plane that a stored height of 0 stands
    /// at.
    var baseHeightCentimetres: Int32
    var styles: [LineStyle]
    var objects: [Object]
    var lines: [Line]
    var marks: [Mark]
    var hatches: [Hatch]
    /// `deckVertexStride` bytes each.
    var deckVertices: [UInt8]
    /// `plainVertexStride` bytes each.
    var plainVertices: [UInt8]
    /// Each counted from its object's first vertex.
    var indices: [UInt16]
    /// `shadowVertexStride` bytes each.
    var shadowVertices: [UInt8]
    /// Counted from the tile's first shadow vertex.
    var shadowIndices: [UInt32]

    var deckVertexCount: Int { deckVertices.count / Self.deckVertexStride }
    var plainVertexCount: Int { plainVertices.count / Self.plainVertexStride }
    var shadowVertexCount: Int { shadowVertices.count / Self.shadowVertexStride }

    /// Metres above the map's plane of a stored height.
    func height(_ stored: UInt16) -> Double {
        (Double(baseHeightCentimetres) + Double(stored)) / 100
    }

    /// Reads a tile and everything in it, checked.
    init(decoding data: Data) throws {
        self = try data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes)
            return try RoadTile(reader: &reader)
        }
        try check()
    }

    private init(reader: inout Reader) throws {
        guard try reader.take(4).elementsEqual(Self.magic) else {
            throw RoadTileFormatError.badMagic
        }
        let version = try reader.u32()
        guard version == Self.version else {
            throw RoadTileFormatError.unsupportedVersion(version)
        }
        zoom = try reader.count()
        x = try reader.count()
        y = try reader.count()
        baseHeightCentimetres = Int32(bitPattern: try reader.u32())
        let objectCount = try reader.count()
        let deckVertexCount = try reader.count()
        let plainVertexCount = try reader.count()
        let indexCount = try reader.count()
        let shadowVertexCount = try reader.count()
        let shadowIndexCount = try reader.count()
        let lineCount = try reader.count()
        let markCount = try reader.count()
        let styleCount = Int(try reader.u16())
        let hatchCount = Int(try reader.u16())

        // A count is the tile's word: nothing is reserved by it before its
        // bytes are there.
        _ = try reader.peek(styleCount, Self.styleByteCount)
        styles = []
        for _ in 0 ..< styleCount {
            let colour = try reader.u8()
            _ = try reader.u8()
            styles.append(LineStyle(colour: colour,
                                    widthMillimetres: try reader.u16(),
                                    dashCentimetres: try reader.u16(),
                                    gapCentimetres: try reader.u16(),
                                    pairMillimetres: try reader.u16()))
        }
        objects = []
        for _ in 0 ..< objectCount {
            let idByteCount = Int(try reader.u16())
            guard let id = String(bytes: try reader.take(idByteCount), encoding: .utf8) else {
                throw RoadTileFormatError.malformed("an object's id is not text")
            }
            let fragment = try reader.u32()
            let kind = try reader.u8()
            let level = Int8(bitPattern: try reader.u8())
            let flags = try reader.u8()
            let material = try reader.u8()
            guard Self.kinds.contains(kind) else {
                throw RoadTileFormatError.malformed("object \(id): its kind \(kind) is none there is")
            }
            guard flags & ~(Self.castsShadow | Self.takesShadows) == 0 else {
                throw RoadTileFormatError.malformed("object \(id): its flags \(flags) are none there are")
            }
            let firstVertex = try reader.count()
            let vertexCount = try reader.count()
            let firstIndex = try reader.count()
            let indexCount = try reader.count()
            let firstLine = try reader.count()
            let lineCount = Int(try reader.u16())
            let markCount = Int(try reader.u16())
            let firstMark = try reader.count()
            let firstHatch = try reader.count()
            let hatchCount = Int(try reader.u16())
            guard try reader.u16() == 0 else {
                throw RoadTileFormatError.malformed("object \(id): its spare bytes are not zero")
            }
            let firstShadowIndex = try reader.count()
            let shadowIndexCount = try reader.count()
            objects.append(Object(id: id,
                                  fragment: fragment,
                                  kind: kind,
                                  level: level,
                                  castsShadow: flags & Self.castsShadow != 0,
                                  takesShadows: flags & Self.takesShadows != 0,
                                  material: material,
                                  firstVertex: firstVertex,
                                  vertexCount: vertexCount,
                                  firstIndex: firstIndex,
                                  indexCount: indexCount,
                                  firstLine: firstLine,
                                  lineCount: lineCount,
                                  firstMark: firstMark,
                                  markCount: markCount,
                                  firstHatch: firstHatch,
                                  hatchCount: hatchCount,
                                  firstShadowIndex: firstShadowIndex,
                                  shadowIndexCount: shadowIndexCount))
        }
        _ = try reader.peek(lineCount, Self.lineByteCount)
        lines = []
        for _ in 0 ..< lineCount {
            let style = try reader.u16()
            guard try reader.u16() == 0 else {
                throw RoadTileFormatError.malformed("a line's spare bytes are not zero")
            }
            lines.append(Line(style: style,
                              v0: try reader.f32(),
                              v1: try reader.f32(),
                              u0: try reader.f32(),
                              u1: try reader.f32(),
                              phase: try reader.f32()))
        }
        _ = try reader.peek(markCount, Self.markByteCount)
        marks = []
        for _ in 0 ..< markCount {
            let kind = try reader.u8()
            guard Self.markKinds.contains(kind) else {
                throw RoadTileFormatError.malformed("a mark's kind \(kind) is none there is")
            }
            let detail = try reader.u8()
            let colour = try reader.u8()
            _ = try reader.u8()
            marks.append(Mark(kind: kind,
                              detail: detail,
                              colour: colour,
                              u: try reader.f32(),
                              v: try reader.f32(),
                              turn: try reader.f32(),
                              width: try reader.f32(),
                              length: try reader.f32(),
                              step: try reader.f32()))
        }
        hatches = []
        for _ in 0 ..< hatchCount {
            let colour = try reader.u8()
            let pointCount = Int(try reader.u8())
            _ = try reader.u16()
            let stripe = try reader.f32()
            let gap = try reader.f32()
            let turn = try reader.f32()
            var ring: [SIMD2<Float>] = []
            for _ in 0 ..< pointCount {
                ring.append(SIMD2(try reader.f32(), try reader.f32()))
            }
            hatches.append(Hatch(colour: colour, stripe: stripe, gap: gap, turn: turn, ring: ring))
        }
        deckVertices = Array(try reader.many(deckVertexCount, Self.deckVertexStride))
        plainVertices = Array(try reader.many(plainVertexCount, Self.plainVertexStride))
        _ = try reader.peek(indexCount, 2)
        indices = []
        indices.reserveCapacity(indexCount)
        for _ in 0 ..< indexCount {
            indices.append(try reader.u16())
        }
        shadowVertices = Array(try reader.many(shadowVertexCount, Self.shadowVertexStride))
        _ = try reader.peek(shadowIndexCount, 4)
        shadowIndices = []
        shadowIndices.reserveCapacity(shadowIndexCount)
        for _ in 0 ..< shadowIndexCount {
            shadowIndices.append(try reader.u32())
        }
        guard reader.isAtEnd else {
            throw RoadTileFormatError.malformed("bytes follow the tile's last section")
        }
    }

    /// The u and the v of a deck vertex.
    private func deckUV(_ vertex: Int) -> SIMD2<Float> {
        let at = vertex * Self.deckVertexStride + 8
        return deckVertices.withUnsafeBytes { bytes in
            SIMD2(Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self))),
                  Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self))))
        }
    }

    /// Whether the tile is one: every count within its format's, and
    /// nothing naming a vertex, a line, a mark or a style there is not.
    func check() throws {
        func malformed(_ what: String) -> RoadTileFormatError { .malformed(what) }
        guard zoom <= 24, x >> zoom == 0, y >> zoom == 0 else {
            throw malformed("the tile coordinate is outside its zoom")
        }
        for (at, style) in styles.enumerated()
        where style.widthMillimetres == 0 || (style.dashCentimetres == 0) != (style.gapCentimetres == 0) {
            throw malformed("style \(at): its sizes are not a line's")
        }
        for vertex in 0 ..< deckVertexCount {
            let uv = deckUV(vertex)
            guard uv.x.isFinite, uv.y.isFinite else {
                throw malformed("a deck vertex's u or v is not a number")
            }
        }
        func within(_ first: Int, _ count: Int, _ length: Int) -> Bool {
            let (end, overflow) = first.addingReportingOverflow(count)
            return overflow == false && end <= length
        }
        for object in objects {
            func wrong(_ what: String) -> RoadTileFormatError { malformed("object \(object.id): \(what)") }
            let vertexCount = object.isDeck ? deckVertexCount : plainVertexCount
            guard object.vertexCount <= Self.mostVertices, within(object.firstVertex, object.vertexCount, vertexCount) else {
                throw wrong("its vertices are not the tile's")
            }
            guard object.indexCount % 3 == 0, within(object.firstIndex, object.indexCount, indices.count) else {
                throw wrong("its indices are not whole triangles of the tile's")
            }
            guard indices[object.firstIndex ..< object.firstIndex + object.indexCount]
                .allSatisfy({ Int($0) < object.vertexCount }) else {
                throw wrong("an index names a vertex there is not")
            }
            // What a deck is painted with: no more of a kind than a fragment
            // is asked about, the tile's, and a deck's alone.
            for (first, count, most, length, name) in [
                (object.firstLine, object.lineCount, Self.mostLines, lines.count, "lines"),
                (object.firstMark, object.markCount, Self.mostMarks, marks.count, "marks"),
                (object.firstHatch, object.hatchCount, Self.mostHatches, hatches.count, "hatches")
            ] {
                guard count <= most, within(first, count, length), object.isDeck || count == 0 else {
                    throw wrong("its \(name) are not a deck's of the tile's")
                }
            }
            guard object.shadowIndexCount % 3 == 0,
                  within(object.firstShadowIndex, object.shadowIndexCount, shadowIndices.count) else {
                throw wrong("its shadow indices are not whole triangles of the tile's")
            }
        }
        for (at, line) in lines.enumerated() {
            let numbers = [line.v0, line.v1, line.u0, line.u1, line.phase]
            guard Int(line.style) < styles.count, numbers.allSatisfy(\.isFinite), line.v0 < line.v1 else {
                throw malformed("line \(at): it is not a run of a style there is")
            }
        }
        for (at, mark) in marks.enumerated() {
            let numbers = [mark.u, mark.v, mark.turn, mark.width, mark.length, mark.step]
            guard numbers.allSatisfy(\.isFinite), mark.width > 0, mark.length > 0, mark.step >= 0 else {
                throw malformed("mark \(at): its sizes are not a figure's")
            }
        }
        for (at, hatch) in hatches.enumerated() {
            let numbers = [hatch.stripe, hatch.gap, hatch.turn] + hatch.ring.flatMap { [$0.x, $0.y] }
            guard (3 ... Self.mostHatchPoints).contains(hatch.ring.count),
                  numbers.allSatisfy(\.isFinite), hatch.stripe > 0, hatch.gap >= 0 else {
                throw malformed("hatch \(at): it is not stripes in a ring")
            }
        }
        let shadowVertexCount = shadowVertexCount
        guard shadowIndices.allSatisfy({ Int($0) < shadowVertexCount }) else {
            throw malformed("a shadow index names a vertex there is not")
        }
    }

    /// Reads little-endian values in order, each checked to be there.
    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var at = 0

        var isAtEnd: Bool { at == bytes.count }

        mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
            guard count >= 0, count <= bytes.count - at else {
                throw RoadTileFormatError.truncated
            }
            defer { at += count }
            return UnsafeRawBufferPointer(rebasing: bytes[at ..< at + count])
        }

        /// The byte count of `count` records of `size` bytes each, which are
        /// there.
        func peek(_ count: Int, _ size: Int) throws -> Int {
            let (byteCount, overflow) = count.multipliedReportingOverflow(by: size)
            guard overflow == false, byteCount <= bytes.count - at else {
                throw RoadTileFormatError.truncated
            }
            return byteCount
        }

        /// `count` records of `size` bytes each.
        mutating func many(_ count: Int, _ size: Int) throws -> UnsafeRawBufferPointer {
            try take(try peek(count, size))
        }

        mutating func u8() throws -> UInt8 {
            try take(1)[0]
        }

        mutating func u16() throws -> UInt16 {
            UInt16(littleEndian: try take(2).loadUnaligned(as: UInt16.self))
        }

        mutating func u32() throws -> UInt32 {
            UInt32(littleEndian: try take(4).loadUnaligned(as: UInt32.self))
        }

        mutating func f32() throws -> Float {
            Float(bitPattern: try u32())
        }

        /// A count or a place among the tile's records, stored as a `u32`.
        mutating func count() throws -> Int {
            Int(try u32())
        }
    }
}
