// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// A tile of version 7 of the format, for models of plain colours, decoded
/// into what a GPU draws. Version 6 (`ModelTileContents`) stays for models
/// with textures and for the tiles baked before. `ModelTileContents`'s
/// `formatVersion(of:)` tells the two apart.
///
/// The format is written by ImmersiveMapCore (`crates/model-tile`,
/// `CompactTile`), whose comment is its reference. This is its reader.
///
/// It holds no texture: a vertex has its colour, how shaded it is and the
/// light it belongs to. Every model is a piece whole in itself, its
/// positions in its own box, its colours in its own table, its indices
/// counted from its own first vertex, so a tile is its header and the
/// pieces of its models one after another.
///
/// What is decoded is one mesh for the tile: its indices count from the
/// tile's first vertex and every vertex says how tall its model is, so a
/// tile whole in the view is one draw. The models come out in the order of
/// the cells of a grid over the tile (`cells`), so what a camera sees of a
/// tile at the view's edge is a few runs of its indices. None of that is in
/// the bytes: the grid is the decoder's (`cellsPerSide(zoom:)`).
///
/// All integers and floats are little-endian, none aligned.
///
/// Header, `headerByteCount` bytes:
///
///     0   4 bytes  magic "IMMT"
///     4   u32      version, 7
///     8   u32 x 3  tile zoom, x, y
///     20  u32      model count
///
/// Then the models, each:
///
///     0   u32      byte count of the piece, these four included
///     4   f64 x 2  latitude, longitude of the model's origin, degrees
///     20  f32      altitude of the origin above the map surface, meters,
///                  already in the vertices
///     24  f32 x 3  minimum of the model's bounding box, tile space
///     36  f32 x 3  maximum of the model's bounding box, tile space
///     48  u32      vertex count, 65535 at most
///     52  u32      index count, a multiple of three
///     56  u16      byte count of the id
///     58  u16      colour count, 256 at most, in the low fourteen bits.
///                  The top bit says the vertices have the windows' columns,
///                  the next (0x4000) that the model casts a shadow of its
///                  own and the piece ends with its shadow mesh
///     60  u32      replaced building count
///     64           the id, UTF-8
///                  the replaced buildings: u64 element, u32 map tile zoom
///                  the colours: u8 x 3 each, red, green, blue
///                  the vertices' columns
///                  the indices' columns
///                  the shadow mesh, in a piece that says it has one
///
/// A replaced building's element is as in version 6.
///
/// The vertices' columns, each of the vertex count:
///
///     u16  position x, across the model's box as in version 6
///     u16  position y
///     u16  position z
///     u8   normal, octahedral x
///     u8   normal, octahedral y
///     u8   colour, a place in the model's table
///     u8   shade: what the colour is multiplied by, 255 for 1
///     u8   light: the row of the map's lights the vertex burns by (0 to
///          23), 255 for none
///
/// A column holds the differences of each value from the one before it
/// (from 0 for the first), wrapping, zigzag coded: 0, -1, 1, -2 as 0, 1, 2,
/// 3. A column of u16 is two of bytes, every low byte and then every high
/// one.
///
/// The indices are a triangle list, counter-clockwise front faces seen from
/// outside, and the vertices come in the order the indices first name them.
/// So an index is at most the next vertex not yet named, and what is
/// written is how far below that one it lies, 0 for a vertex named for the
/// first time: a u16 column, its low bytes and then its high ones.
///
/// The corners of a triangle are of one light.
///
/// The windows of a wall may be drawn, not modelled: the face is plain, and
/// its vertices say where on it they stand, counted in windows. A piece that
/// has such a face has seven more columns after the light's, and says so in
/// the top bit of its colour count:
///
///     u16  the bay: how many windows along the wall the vertex stands, in
///          256ths of one (a column of u16, as a position's)
///     u16  the storey: how many rows of windows up, in 256ths of one
///     u8   the window, 0 for a face with none: in its low four bits how
///          wide it is in sixteenths of a bay (1 to 15), in the next three
///          how tall, `(2 + n) / 10` of a storey, and in the top bit
///          whether its head is an arch
///     u8 x 3  the glass, red, green, blue: three columns
///
/// The bay and the storey run evenly between the corners of a face, so a
/// fragment knows which window's cell it is in and where in the cell, and a
/// window stands in the middle of its cell. A face need not start or end at
/// a cell's edge, and which of a wall's windows are lit at night is told by
/// the cells' whole numbers. The light of such a face is its windows', the
/// row they burn by: the wall itself never burns, and the face's colour is
/// the wall's between the windows.
///
/// A model that stands in for no building casts a shadow of its own: no box
/// of a building is there to cast it. Such a piece says so in the bit 0x4000
/// of its colour count, and after its indices comes the mesh it casts by,
/// positions alone:
///
///     0   u32      shadow vertex count, 65535 at most
///     4   u32      shadow index count, a multiple of three
///     8            the shadow vertices' columns: u16 position x, y and z,
///                  across the model's box and written as the positions above
///                  the shadow indices' columns, written as the indices above
///
/// The model's box holds the shadow mesh too. Both counts 0 say the model
/// casts by the mesh it is drawn by. A model with no such bit casts nothing
/// itself: the buildings it stands in for do.
public struct CompactModelTile: Equatable, Sendable {
    public static let version: UInt32 = 7
    public static let headerByteCount = 24
    /// The bytes of a piece before its id.
    public static let modelHeaderByteCount = 64
    public static let replacedBuildingEntryByteCount = 12
    /// The bytes a vertex takes in a piece, and an index.
    public static let packedVertexByteCount = 11
    /// The same in a piece with the windows' columns.
    public static let packedWindowedVertexByteCount = 19
    /// The bit of a piece's colour count that says it has them.
    public static let windowsFlag: UInt16 = 0x8000
    /// The bit of a piece's colour count that says the model casts a shadow
    /// of its own, and the piece ends with its shadow mesh.
    public static let shadowFlag: UInt16 = 0x4000
    /// The bytes a shadow vertex takes in a piece, and a decoded one.
    public static let packedShadowVertexByteCount = 6
    public static let shadowVertexStride = 8
    public static let packedIndexByteCount = 2
    /// The bytes of a decoded vertex, and the byte offsets inside it.
    public static let vertexStride = 24
    public static let normalOffset = 6
    public static let colorOffset = 8
    public static let lightOffset = 11
    public static let wallOffset = 12
    public static let windowOffset = 16
    public static let glassOffset = 17
    public static let heightOffset = 20
    /// Zero-width codes. For a shared surface the glass bytes name its
    /// colour layer, normal layer (255 for none) and strength. For a pane
    /// the first byte names the matching painted window shape, and the
    /// grid carries the address of that room for the night lighting.
    public static let sharedSurface: UInt8 = 0x20
    public static let modelledPane: UInt8 = 0x30
    /// The steps of a window's cell a wall's coordinate counts in.
    public static let wallSteps: Float = 256
    public static let maximumVertexCount = 65_535
    public static let maximumColorCount = 256
    /// The cells a side of the grid over a tile of `zoom`: more in a coarser
    /// tile, which is more ground, so a cell is some 600 metres of the
    /// equator from zoom 15 down to 12, half that at 16 and a quarter at
    /// 17. Under zoom 12 the grid stays 16 a side. A power of two. A port
    /// of the core's `CompactTile::cells_per_side`.
    public static func cellsPerSide(zoom: Int) -> Int {
        zoom <= 12 ? 16 : zoom == 13 ? 8 : zoom == 14 ? 4 : 2
    }

    /// The cell of the grid of the tile `zoom`/`x`/`y` a model with its
    /// origin at `latitude` and `longitude` lies in, as its place on the
    /// curve. An origin outside the tile is in the cell nearest to it. A
    /// port of the core's `CompactTile::cell_of_origin`.
    public static func cellOfOrigin(latitude: Double, longitude: Double, zoom: Int, x: Int, y: Int) -> Int {
        let cells = cellsPerSide(zoom: zoom)
        let tiles = pow(2, Double(zoom))
        let east = (longitude + 180) / 360 * tiles - Double(x)
        let south = (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2 * tiles - Double(y)
        func place(_ share: Double) -> Int {
            Int(min(max((share * Double(cells)).rounded(.down), 0), Double(cells - 1)))
        }
        return cellOrder(column: place(east), row: place(1 - south))
    }

    /// The place on the Z-order curve of the cell in `column` and `row` of
    /// the grid, both counted from the tile's corner at (0, 0) of tile
    /// space, its south-west: the bits of the two taken in turn, the
    /// column's lowest. A port of the core's `CompactTile::cell_order`.
    public static func cellOrder(column: Int, row: Int) -> Int {
        var order = 0
        for bit in 0..<16 {
            order |= ((column >> bit) & 1) << (2 * bit) | ((row >> bit) & 1) << (2 * bit + 1)
        }
        return order
    }

    /// The height of a model's top over the ground as its vertices say it,
    /// in whole metres from 1 to 4095, which `ModelTile.metal` shades the
    /// model's walls toward the ground by: `top` is the z of the maximum of
    /// the model's box, in tile space, of a model at `latitude` in a tile
    /// of `zoom`. 0 is a height not known. A port of the core's
    /// `CompactTile::model_height`.
    public static func modelHeight(top: Float, latitude: Double, zoom: Int) -> Int {
        let metersPerUnit = 40_075_016.686 * cos(latitude * .pi / 180)
            / (Double(ModelTileContents.tileExtent) * pow(2, Double(zoom)))
        let meters = Double(top) * metersPerUnit
        return meters.isFinite ? Int(min(max(meters.rounded(), 1), 4095)) : 0
    }

    /// The rows of the map's lights.
    public static let lightCount: UInt8 = 24
    /// The light of a vertex that never burns.
    public static let unlit: UInt8 = 255

    /// A model of the tile: its description and its part of the tile's
    /// vertices and indices.
    public struct Model: Equatable, Sendable {
        public var id: String
        /// The origin, in degrees, and its height above the map's surface
        /// in meters, already in the vertices.
        public var latitude: Double
        public var longitude: Double
        public var altitudeMeters: Float
        public var replacedBuildings: [ModelTileContents.ReplacedBuilding]
        /// The model's first vertex of the tile's.
        public var firstVertex: Int
        public var vertexCount: Int
        public var firstIndex: Int
        public var indexCount: Int
        /// In tile space.
        public var boundsMinimum: SIMD3<Float>
        public var boundsMaximum: SIMD3<Float>
        /// The model's part of the tile's shadow indices: none for a model
        /// that casts no shadow of its own.
        public var firstShadowIndex: Int
        public var shadowIndexCount: Int
    }

    /// A cell of the grid over the tile: the models whose origins lie in
    /// it, as one run of the tile's indices.
    public struct Cell: Equatable, Sendable {
        public var firstIndex: Int
        /// 0 for a cell with no model.
        public var indexCount: Int
        /// The box of the cell's models, in tile space: what a camera sees
        /// the cell by. A model is never cut, so the box may reach past the
        /// cell's square and past the tile's.
        public var boundsMinimum: SIMD3<Float>
        public var boundsMaximum: SIMD3<Float>
    }

    /// The map tile the models' origins lie in.
    public var zoom: Int
    public var x: Int
    public var y: Int
    /// In the order of the cells, and in the tile's own order inside a cell.
    public var models: [Model]
    /// The cells a side of the grid over the tile (`cellsPerSide(zoom:)`).
    public var cellsPerSide: Int
    /// The grid's cells, `cellsPerSide` squared, along the Z-order curve
    /// (`cellOrder`): the cells one after another are the tile's indices
    /// one after another, so cells next to each other on the curve draw as
    /// one run, and the cells of a quarter are a run of their own. A model
    /// lies in the cell of its origin, as it lies in the tile of its
    /// origin, so the cells over the ground of a finer tile hold that
    /// tile's models and no others: a tile gives a finer one its ground by
    /// leaving those cells out. From zoom 15 down to 12 a cell is the
    /// ground of a tile of zoom 16, and in a deeper tile the ground of a
    /// tile a zoom deeper than it.
    public var cells: [Cell]
    /// The box of every model, in tile space: what the vertices' positions
    /// are shares of.
    public var boundsMinimum: SIMD3<Float>
    public var boundsMaximum: SIMD3<Float>
    /// The vertices, `vertexStride` bytes each:
    ///
    ///     0   u16 x 3  position, unsigned normalized across the tile's box
    ///     6   i8 x 2   normal, signed normalized, octahedral
    ///     8   u8 x 3   colour, shaded
    ///     11  u8       light, 255 for none
    ///     12  u16 x 2  the bay and the storey of a wall with drawn windows,
    ///                  in 256ths of a window's cell
    ///     16  u8       the drawn window, 0 for none
    ///     17  u8 x 3   the drawn window's glass
    ///     20  u16      the height of the model's top over the ground, whole
    ///                  metres (`modelHeight`), 0 for one not known
    ///     22  u16      zero
    ///
    /// The eight bytes of the windows are zero in a vertex of a piece
    /// without the windows' columns.
    public var vertices: [UInt8]
    /// A triangle list counted from the tile's first vertex, so the tile
    /// draws in one call.
    public var indices: [UInt32]
    /// The vertices of the meshes the tile's models cast their own shadows
    /// by, `shadowVertexStride` bytes each: the position as a vertex has
    /// it, and two bytes of zero.
    public var shadowVertices: [UInt8]
    /// The shadow meshes' indices, a triangle list counted from the tile's
    /// first shadow vertex, so the models' shadows draw in one call.
    public var shadowIndices: [UInt32]

    /// A stored position into tile space (`ModelTileContents.positionMatrix`).
    public var positionMatrix: matrix_float4x4 {
        ModelTileContents.positionMatrix(boundsMinimum: boundsMinimum, boundsMaximum: boundsMaximum)
    }

    /// Reads a tile and everything in it, checked: no index names a vertex
    /// past its model's, no vertex a colour or a light there is not.
    public init(decoding data: Data) throws {
        self = try data.withUnsafeBytes { try CompactModelTile(decoding: $0) }
    }

    private init(decoding data: UnsafeRawBufferPointer) throws {
        var reader = Reader(data: data)
        guard try reader.bytes(4).elementsEqual(ModelTileContents.magic) else {
            throw ModelTileFormatError.badMagic
        }
        let version = try reader.uint32()
        guard version == Self.version else {
            throw ModelTileFormatError.unsupportedVersion(version)
        }
        let zoom = Int(try reader.uint32())
        let x = Int(try reader.uint32())
        let y = Int(try reader.uint32())
        let modelCount = Int(try reader.uint32())
        guard zoom <= 24, x < 1 << zoom, y < 1 << zoom else {
            throw ModelTileFormatError.malformed("the tile coordinate is outside its zoom")
        }
        // The count is the tile's word: nothing is reserved by it.
        var pieceBytes: [UnsafeRawBufferPointer] = []
        for _ in 0..<modelCount {
            var ahead = reader
            let byteCount = Int(try ahead.uint32())
            guard byteCount >= Self.modelHeaderByteCount else {
                throw ModelTileFormatError.malformed("a model's piece is shorter than its header")
            }
            pieceBytes.append(try reader.bytes(byteCount))
        }
        guard reader.isAtEnd else {
            throw ModelTileFormatError.malformed("bytes follow the tile's last model")
        }

        // The models in the order of their cells, each cell's as they came.
        let cellsPerSide = Self.cellsPerSide(zoom: zoom)
        func cell(of piece: Piece) -> Int {
            Self.cellOfOrigin(latitude: piece.latitude, longitude: piece.longitude, zoom: zoom, x: x, y: y)
        }
        let placed = try pieceBytes.map(Piece.init(reading:)).map { (cell: cell(of: $0), piece: $0) }
        // The sort keeps the order of equals: the pieces of a cell stay as
        // they came.
        let ordered = placed.enumerated().sorted { ($0.element.cell, $0.offset) < ($1.element.cell, $1.offset) }
        let pieces = ordered.map(\.element.piece)
        let pieceCells = ordered.map(\.element.cell)
        var minimum = pieces.first?.minimum ?? .zero
        var maximum = pieces.first?.maximum ?? .zero
        for piece in pieces {
            minimum = simd_min(minimum, piece.minimum)
            maximum = simd_max(maximum, piece.maximum)
        }
        let vertexCount = pieces.reduce(0) { $0 + $1.vertexCount }
        let indexCount = pieces.reduce(0) { $0 + $1.indexCount }
        guard vertexCount <= Int(UInt32.max) else {
            throw ModelTileFormatError.malformed("the tile has more vertices than an index counts")
        }
        var cells: [Cell] = []
        cells.reserveCapacity(cellsPerSide * cellsPerSide)
        var models: [Model] = []
        models.reserveCapacity(pieces.count)
        var vertices = [UInt8](repeating: 0, count: vertexCount * Self.vertexStride)
        var indices = [UInt32](repeating: 0, count: indexCount)
        var shadowVertices: [UInt8] = []
        var shadowIndices: [UInt32] = []
        try vertices.withUnsafeMutableBufferPointer { vertices in
            try indices.withUnsafeMutableBufferPointer { indices in
                var firstVertex = 0
                var firstIndex = 0
                for (piece, cell) in zip(pieces, pieceCells) {
                    let start = firstVertex * Self.vertexStride
                    let end = start + piece.vertexCount * Self.vertexStride
                    let pieceVertices = UnsafeMutableBufferPointer(rebasing: vertices[start..<end])
                    let pieceIndices = UnsafeMutableBufferPointer(
                        rebasing: indices[firstIndex..<(firstIndex + piece.indexCount)])
                    try piece.writeVertices(tileMinimum: minimum, tileMaximum: maximum, to: pieceVertices)
                    let height = UInt16(Self.modelHeight(top: piece.maximum.z, latitude: piece.latitude, zoom: zoom))
                    for vertex in 0..<piece.vertexCount {
                        let at = vertex * Self.vertexStride + Self.heightOffset
                        pieceVertices[at] = UInt8(truncatingIfNeeded: height)
                        pieceVertices[at + 1] = UInt8(truncatingIfNeeded: height >> 8)
                    }
                    try piece.writeIndices(first: UInt32(firstVertex), to: pieceIndices)
                    while cells.count <= cell {
                        cells.append(Cell(firstIndex: firstIndex, indexCount: 0, boundsMinimum: .zero, boundsMaximum: .zero))
                    }
                    if cells[cell].indexCount == 0 {
                        cells[cell].boundsMinimum = piece.minimum
                        cells[cell].boundsMaximum = piece.maximum
                    }
                    cells[cell].boundsMinimum = simd_min(cells[cell].boundsMinimum, piece.minimum)
                    cells[cell].boundsMaximum = simd_max(cells[cell].boundsMaximum, piece.maximum)
                    cells[cell].indexCount += piece.indexCount
                    let firstShadowIndex = shadowIndices.count
                    try piece.appendShadow(tileMinimum: minimum,
                                           tileMaximum: maximum,
                                           drawnVertices: pieceVertices,
                                           drawnIndices: pieceIndices,
                                           firstDrawnVertex: UInt32(firstVertex),
                                           vertices: &shadowVertices,
                                           indices: &shadowIndices)
                    models.append(Model(id: piece.id,
                                        latitude: piece.latitude,
                                        longitude: piece.longitude,
                                        altitudeMeters: piece.altitudeMeters,
                                        replacedBuildings: piece.replacedBuildings,
                                        firstVertex: firstVertex,
                                        vertexCount: piece.vertexCount,
                                        firstIndex: firstIndex,
                                        indexCount: piece.indexCount,
                                        boundsMinimum: piece.minimum,
                                        boundsMaximum: piece.maximum,
                                        firstShadowIndex: firstShadowIndex,
                                        shadowIndexCount: shadowIndices.count - firstShadowIndex))
                    firstVertex += piece.vertexCount
                    firstIndex += piece.indexCount
                }
            }
        }

        while cells.count < cellsPerSide * cellsPerSide {
            cells.append(Cell(firstIndex: indexCount, indexCount: 0, boundsMinimum: .zero, boundsMaximum: .zero))
        }
        self.zoom = zoom
        self.x = x
        self.y = y
        self.models = models
        self.cellsPerSide = cellsPerSide
        self.cells = cells
        self.boundsMinimum = minimum
        self.boundsMaximum = maximum
        self.vertices = vertices
        self.indices = indices
        self.shadowVertices = shadowVertices
        self.shadowIndices = shadowIndices
    }

    /// A piece's description read and checked, its columns still as
    /// written, in the tile's bytes.
    private struct Piece {
        let id: String
        let latitude: Double
        let longitude: Double
        let altitudeMeters: Float
        let minimum: SIMD3<Float>
        let maximum: SIMD3<Float>
        let vertexCount: Int
        let indexCount: Int
        let replacedBuildings: [ModelTileContents.ReplacedBuilding]
        let colorCount: Int
        /// Whether the vertices have the windows' columns.
        let isWindowed: Bool
        let colors: UnsafeRawBufferPointer
        let vertexColumns: UnsafeRawBufferPointer
        let indexColumns: UnsafeRawBufferPointer
        /// The mesh the model casts its own shadow by, if it casts one: its
        /// columns still as written. No vertex and no index says the model
        /// casts by the mesh it is drawn by.
        let shadow: (vertexCount: Int, indexCount: Int,
                     vertexColumns: UnsafeRawBufferPointer, indexColumns: UnsafeRawBufferPointer)?

        init(reading data: UnsafeRawBufferPointer) throws {
            var reader = Reader(data: data)
            _ = try reader.uint32()
            latitude = Double(bitPattern: try reader.uint64())
            longitude = Double(bitPattern: try reader.uint64())
            altitudeMeters = try reader.float32()
            minimum = try reader.vector()
            maximum = try reader.vector()
            vertexCount = Int(try reader.uint32())
            indexCount = Int(try reader.uint32())
            let idByteCount = Int(try reader.uint16())
            let colorField = try reader.uint16()
            isWindowed = colorField & CompactModelTile.windowsFlag != 0
            let casts = colorField & CompactModelTile.shadowFlag != 0
            colorCount = Int(colorField & ~(CompactModelTile.windowsFlag | CompactModelTile.shadowFlag))
            let replacedCount = Int(try reader.uint32())
            guard let id = String(validating: try reader.bytes(idByteCount), as: UTF8.self) else {
                throw ModelTileFormatError.malformed("a model's id is not text")
            }
            self.id = id
            guard vertexCount <= CompactModelTile.maximumVertexCount,
                  colorCount <= CompactModelTile.maximumColorCount,
                  indexCount % 3 == 0 else {
                throw ModelTileFormatError.malformed("model \(id): its counts are not a model's")
            }
            guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180,
                  altitudeMeters.isFinite,
                  minimum.x.isFinite, minimum.y.isFinite, minimum.z.isFinite,
                  maximum.x.isFinite, maximum.y.isFinite, maximum.z.isFinite,
                  minimum.x <= maximum.x, minimum.y <= maximum.y, minimum.z <= maximum.z else {
                throw ModelTileFormatError.malformed("model \(id): its placement is not a number")
            }
            var entries = Reader(data: try reader.bytes(replacedCount * CompactModelTile.replacedBuildingEntryByteCount))
            var replacedBuildings: [ModelTileContents.ReplacedBuilding] = []
            replacedBuildings.reserveCapacity(replacedCount)
            for _ in 0..<replacedCount {
                let entry = try entries.uint64()
                let mapTileZoom = Int(try entries.uint32())
                let shift = ModelTileContents.replacedBuildingKindShift
                guard let element = ModelTileElement(kind: entry >> shift, id: entry & (1 << shift - 1)) else {
                    throw ModelTileFormatError.malformed("model \(id): a replaced building is an element of an unknown kind")
                }
                guard mapTileZoom <= 24 else {
                    throw ModelTileFormatError.malformed("model \(id): a replaced building is listed for a zoom no map tile has")
                }
                replacedBuildings.append(.init(element: element, mapTileZoom: mapTileZoom))
            }
            self.replacedBuildings = replacedBuildings
            colors = try reader.bytes(colorCount * 3)
            vertexColumns = try reader.bytes(vertexCount * (isWindowed
                ? CompactModelTile.packedWindowedVertexByteCount
                : CompactModelTile.packedVertexByteCount))
            indexColumns = try reader.bytes(indexCount * CompactModelTile.packedIndexByteCount)
            if casts {
                let shadowVertexCount = Int(try reader.uint32())
                let shadowIndexCount = Int(try reader.uint32())
                guard shadowVertexCount <= CompactModelTile.maximumVertexCount, shadowIndexCount % 3 == 0 else {
                    throw ModelTileFormatError.malformed("model \(id): its shadow's counts are not a mesh's")
                }
                shadow = (shadowVertexCount,
                          shadowIndexCount,
                          try reader.bytes(shadowVertexCount * CompactModelTile.packedShadowVertexByteCount),
                          try reader.bytes(shadowIndexCount * CompactModelTile.packedIndexByteCount))
            } else {
                shadow = nil
            }
            guard reader.isAtEnd else {
                throw ModelTileFormatError.malformed("model \(id): bytes follow its indices")
            }
        }

        /// The model's shadow mesh after the tile's: its own, or the mesh it
        /// is drawn by for a piece whose shadow mesh is empty. Nothing for
        /// a piece without one.
        func appendShadow(tileMinimum: SIMD3<Float>,
                          tileMaximum: SIMD3<Float>,
                          drawnVertices: UnsafeMutableBufferPointer<UInt8>,
                          drawnIndices: UnsafeMutableBufferPointer<UInt32>,
                          firstDrawnVertex: UInt32,
                          vertices: inout [UInt8],
                          indices: inout [UInt32]) throws {
            guard let shadow else { return }
            let stride = CompactModelTile.shadowVertexStride
            let first = vertices.count / stride
            guard shadow.indexCount > 0 else {
                vertices.reserveCapacity(vertices.count + vertexCount * stride)
                for vertex in 0..<vertexCount {
                    let at = vertex * CompactModelTile.vertexStride
                    vertices.append(contentsOf: drawnVertices[at..<(at + 6)])
                    vertices.append(contentsOf: [0, 0])
                }
                indices.append(contentsOf: drawnIndices.lazy.map { UInt32(first) + ($0 - firstDrawnVertex) })
                return
            }
            vertices.append(contentsOf: repeatElement(0, count: shadow.vertexCount * stride))
            vertices.withUnsafeMutableBufferPointer { vertices in
                writePositions(columns: shadow.vertexColumns,
                               count: shadow.vertexCount,
                               stride: stride,
                               tileMinimum: tileMinimum,
                               tileMaximum: tileMaximum,
                               to: UnsafeMutableBufferPointer(rebasing: vertices[(first * stride)...]))
            }
            var own = [UInt32](repeating: 0, count: shadow.indexCount)
            try own.withUnsafeMutableBufferPointer { own in
                try Self.readIndices(id: id,
                                     columns: shadow.indexColumns,
                                     count: shadow.indexCount,
                                     vertexCount: shadow.vertexCount,
                                     first: UInt32(first),
                                     to: own)
            }
            indices.append(contentsOf: own)
        }

        /// The positions of `count` vertices from their six columns, each a
        /// share of the tile's box, at the start of every `stride` bytes.
        private func writePositions(columns: UnsafeRawBufferPointer,
                                    count: Int,
                                    stride: Int,
                                    tileMinimum: SIMD3<Float>,
                                    tileMaximum: SIMD3<Float>,
                                    to out: UnsafeMutableBufferPointer<UInt8>) {
            for axis in 0..<3 {
                let tileSize = Double(tileMaximum[axis]) - Double(tileMinimum[axis])
                let size = Double(maximum[axis]) - Double(minimum[axis])
                let start = tileSize > 0
                    ? (Double(minimum[axis]) - Double(tileMinimum[axis])) / tileSize * 65_535
                    : 0
                let step = tileSize > 0 ? size / tileSize : 0
                let low = axis * 2 * count
                let high = low + count
                var value: UInt16 = 0
                for vertex in 0..<count {
                    let coded = UInt16(columns[low + vertex]) | UInt16(columns[high + vertex]) << 8
                    value &+= Self.unzigzag(coded)
                    // Neither term is negative, so adding a half and
                    // cutting rounds.
                    let place = UInt16(min(start + Double(value) * step + 0.5, 65_535))
                    out[vertex * stride + axis * 2] = UInt8(truncatingIfNeeded: place)
                    out[vertex * stride + axis * 2 + 1] = UInt8(truncatingIfNeeded: place >> 8)
                }
            }
        }

        /// The vertices as the GPU draws them, their positions shares of
        /// the tile's box.
        func writeVertices(tileMinimum: SIMD3<Float>,
                           tileMaximum: SIMD3<Float>,
                           to out: UnsafeMutableBufferPointer<UInt8>) throws {
            let count = vertexCount
            let stride = CompactModelTile.vertexStride
            writePositions(columns: vertexColumns,
                           count: count,
                           stride: stride,
                           tileMinimum: tileMinimum,
                           tileMaximum: tileMaximum,
                           to: out)
            for component in 0..<2 {
                let column = (6 + component) * count
                var value: UInt8 = 0
                for vertex in 0..<count {
                    value &+= Self.unzigzag(vertexColumns[column + vertex])
                    out[vertex * stride + CompactModelTile.normalOffset + component] = value
                }
            }
            var color: UInt8 = 0
            var shade: UInt8 = 0
            var light: UInt8 = 0
            for vertex in 0..<count {
                color &+= Self.unzigzag(vertexColumns[8 * count + vertex])
                shade &+= Self.unzigzag(vertexColumns[9 * count + vertex])
                light &+= Self.unzigzag(vertexColumns[10 * count + vertex])
                guard Int(color) < colorCount else {
                    throw ModelTileFormatError.malformed("model \(id): a vertex names a colour there is not")
                }
                guard light == CompactModelTile.unlit || light < CompactModelTile.lightCount else {
                    throw ModelTileFormatError.malformed("model \(id): a vertex names a light there is not")
                }
                let at = vertex * stride
                for channel in 0..<3 {
                    let base = UInt32(colors[Int(color) * 3 + channel])
                    out[at + CompactModelTile.colorOffset + channel] = UInt8((base * UInt32(shade) + 127) / 255)
                }
                out[at + CompactModelTile.lightOffset] = light
            }
            // A piece without the columns leaves the eight bytes as they
            // came, zero. The four after them are the decoder's.
            guard isWindowed else { return }
            for axis in 0..<2 {
                let low = (11 + axis * 2) * count
                let high = low + count
                var value: UInt16 = 0
                for vertex in 0..<count {
                    let coded = UInt16(vertexColumns[low + vertex]) | UInt16(vertexColumns[high + vertex]) << 8
                    value &+= Self.unzigzag(coded)
                    let at = vertex * stride + CompactModelTile.wallOffset + axis * 2
                    out[at] = UInt8(truncatingIfNeeded: value)
                    out[at + 1] = UInt8(truncatingIfNeeded: value >> 8)
                }
            }
            // The window and its glass's three.
            for component in 0..<4 {
                let column = (15 + component) * count
                var value: UInt8 = 0
                for vertex in 0..<count {
                    value &+= Self.unzigzag(vertexColumns[column + vertex])
                    out[vertex * stride + CompactModelTile.windowOffset + component] = value
                }
            }
        }

        /// The indices, counted from the tile's first vertex: `first` is
        /// the model's own first vertex of the tile's.
        func writeIndices(first: UInt32, to out: UnsafeMutableBufferPointer<UInt32>) throws {
            try Self.readIndices(id: id,
                                 columns: indexColumns,
                                 count: indexCount,
                                 vertexCount: vertexCount,
                                 first: first,
                                 to: out)
        }

        /// `count` indices of a mesh of `vertexCount` vertices from their
        /// two columns, counted from `first` before the mesh's first vertex.
        private static func readIndices(id: String,
                                        columns: UnsafeRawBufferPointer,
                                        count: Int,
                                        vertexCount: Int,
                                        first: UInt32,
                                        to out: UnsafeMutableBufferPointer<UInt32>) throws {
            var next = 0
            for index in 0..<count {
                let step = Int(columns[index]) | Int(columns[count + index]) << 8
                guard step <= next, step != 0 || next < vertexCount else {
                    throw ModelTileFormatError.malformed("model \(id): an index names a vertex there is not")
                }
                out[index] = first + UInt32(next - step)
                if step == 0 { next += 1 }
            }
        }

        private static func unzigzag<T: FixedWidthInteger & UnsignedInteger>(_ coded: T) -> T {
            (coded >> 1) ^ (0 &- (coded & 1))
        }
    }

    /// Reads little-endian values in order, each checked to be there.
    private struct Reader {
        private let data: UnsafeRawBufferPointer
        private var offset = 0

        init(data: UnsafeRawBufferPointer) {
            self.data = data
        }

        var isAtEnd: Bool {
            offset == data.count
        }

        mutating func bytes(_ count: Int) throws -> UnsafeRawBufferPointer {
            guard count <= data.count - offset else {
                throw ModelTileFormatError.truncated
            }
            defer { offset += count }
            return UnsafeRawBufferPointer(rebasing: data[offset..<(offset + count)])
        }

        private mutating func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            T(littleEndian: try bytes(MemoryLayout<T>.size).loadUnaligned(as: T.self))
        }

        mutating func uint16() throws -> UInt16 { try integer(UInt16.self) }
        mutating func uint32() throws -> UInt32 { try integer(UInt32.self) }
        mutating func uint64() throws -> UInt64 { try integer(UInt64.self) }
        mutating func float32() throws -> Float { Float(bitPattern: try uint32()) }

        mutating func vector() throws -> SIMD3<Float> {
            SIMD3(try float32(), try float32(), try float32())
        }
    }
}
