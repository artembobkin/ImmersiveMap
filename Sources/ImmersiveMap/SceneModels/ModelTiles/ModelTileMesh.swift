// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat
import simd

enum ModelTileMeshError: Error, Equatable {
    case allocationFailed
}

/// The meshes the models of a tile that stand in for no building cast their
/// own shadows by, on the GPU: positions alone, `shadowVertexStride` bytes
/// each, and 32-bit indices counted from the first of them.
struct ModelTileShadowMesh {
    let instances: ModelTileInstanceMesh?
    // Absent if every owner has a placement table.
    let vertexBuffer: MTLBuffer?
    let indexBuffer: MTLBuffer?
    /// The models that cast, each with its range of the index buffer, in
    /// its order: what a hidden model's shadow is left out by.
    let models: [ModelTileModelRange]
    /// What a draw of every shadow mesh takes.
    let runs: [ModelTileRun]

    /// The ranges of the shadow indices of the models that have any.
    static func models(of contents: CompactModelTile) -> [ModelTileModelRange] {
        let casting = contents.models.filter { $0.shadowIndexCount > 0 }
        let bounds = Dictionary(casting.map {
            ($0.firstShadowIndex, ModelTileModelRange.Bounds(minimum: $0.boundsMinimum, maximum: $0.boundsMaximum, firstIndex: $0.firstIndex))
        }, uniquingKeysWith: { first, _ in first })
        return ModelTileMesh.modelRanges(of: casting.map { ($0.id, $0.firstShadowIndex, $0.shadowIndexCount) },
                                         indexCount: contents.shadowIndices.count)
            .map { range in
                var range = range
                range.bounds = bounds[range.indices.lowerBound]
                return range
            }
    }
}

/// A model tile on the GPU: one vertex buffer, one index buffer and, for a
/// tile of version 6 of the format, one texture array for every model of
/// the tile. The vertices are in the tile's space and the indices count
/// from the tile's first vertex, so the frame binds each once, sets the
/// tile's matrix, and draws the ordinary models in one call. IMSI
/// pieces keep the same ranges for visibility, with a placement buffer
/// and device-wide forms in place of their fallback vertices.
///
/// A tile of version 7 (`CompactModelTile`, `isCompact`) has its colours in
/// its vertices and no tile-local texture. Its models lie in the order of the
/// cells of a grid over it (`cells`), so a tile at the view's edge draws
/// only the cells in view, a call for every run of them.
///
/// Immutable after creation, so it is shared between the load that makes it
/// and the frames that draw it (`@unchecked Sendable`: Metal objects are
/// safe to use from any thread, and nothing here changes).
final class ModelTileMesh: @unchecked Sendable {
    let tile: Tile
    /// Every index of the tile.
    let indexCount: Int
    /// What a draw of the whole tile takes: one run for a tile of version
    /// 6, a run a model for one of version 7.
    let runs: [ModelTileRun]
    /// The ids of the tile's models: a building tile names the model that
    /// stands in for a building by its id.
    let modelIDs: Set<String>
    /// The tile's models in the order of the index buffer, each with its
    /// range of it: what the frame leaves a hidden model out by
    /// (`ModelTileCuts`). Empty when the tile's table does not cut the
    /// index buffer into whole triangles (the format does not promise it):
    /// the tile then draws whole, and none of its models can be hidden.
    let models: [ModelTileModelRange]
    /// The bounds of the whole tile, in tile space.
    let boundsMinimum: SIMD3<Float>
    let boundsMaximum: SIMD3<Float>
    /// The vertices' stored positions into tile space
    /// (`ModelTileContents.positionMatrix`): the first matrix a vertex of
    /// the tile takes.
    let positionMatrix: matrix_float4x4
    // Absent if every owner has a placement table.
    let vertexBuffer: MTLBuffer?
    let indexBuffer: MTLBuffer?
    /// The array of the tile's textures, one layer per source atlas, nil
    /// for a tile of version 7.
    let texture: MTLTexture?
    /// The shadow meshes of the tile's models that cast shadows of their
    /// own, nil for a tile that has none: a model that stands in for a
    /// building casts nothing itself, the building's box does.
    let shadow: ModelTileShadowMesh?
    /// Optional shared prototypes and placements of the tile's generated models.
    let instances: ModelTileInstanceMesh?
    let partLoad: ModelTilePartLoad?
    /// What the tile holds on the GPU, the cost the store budgets by.
    let costInBytes: Int
    /// The ETag the tile came with, what it is asked for again by after a
    /// refresh (`VersionedTileSource.Held`), nil when its source sent none.
    /// The tag of a tile the app gave (`LocalTile.tag`).
    let sourceETag: String?

    /// Whether the tile is of version 7 of the format: which vertices,
    /// indices and pipelines it draws with.
    var isCompact: Bool { texture == nil }
    /// The grid over a tile of version 7, its cells along the Z-order curve
    /// (`CompactModelTile.cells`). None for a tile of version 6, which
    /// draws whole.
    let cells: [ModelTileCell]
    /// The models of a tile of version 7 in the order of its indices, each
    /// with the cell it stands in. None for a tile of version 6.
    let modelPlaces: [ModelTilePlace]
    /// The cells each of the tile's models stands in, as a mask
    /// (`BuildingTileCells`), by its id. None for a tile of version 6.
    let modelCells: [String: UInt64]

    var indexType: MTLIndexType { .uint32 }

    var vertexStride: Int { isCompact ? CompactModelTile.vertexStride : ModelTileContents.vertexStride }

    /// Whether the device samples the textures a model tile carries. ASTC
    /// is on every Apple GPU, and absent from the Intel Macs' and from
    /// some simulators'.
    static func isSupported(device: MTLDevice) -> Bool {
        device.supportsFamily(.apple2)
    }

    /// How long a load from the tile's file may take before the bytes are
    /// copied from memory instead. A tile is a few megabytes and a healthy
    /// load ends in milliseconds, so this is reached only by a request the
    /// driver never answers.
    static let fileLoadTimeout: TimeInterval = 15

    /// Puts a decoded tile on the GPU and checks its geometry there.
    /// `data` is the bytes `contents` was decoded from.
    ///
    /// A tile from the disk cache comes with its file (`fileURL`): the
    /// vertex, index and texture blocks lie in it uncompressed and aligned,
    /// in the form the GPU takes, and the device's IO queue loads them from
    /// the file straight into the buffers and the texture, so the bulk of a
    /// tile never passes through the process's memory. `data` is then a
    /// mapping read only as far as the tables. A tile fresh from the
    /// archive is in memory already and is copied from there, as is a tile
    /// on a device without the IO queue (the simulator, a Mac without
    /// Metal 3), and one whose load from the file did not complete.
    static func make(contents: ModelTileContents,
                     data: Data,
                     fileURL: URL?,
                     sourceETag: String? = nil,
                     device: MTLDevice) async throws -> ModelTileMesh {
        guard let pixelFormat = Self.pixelFormat(blockEdge: contents.texture.blockEdge) else {
            throw ModelTileFormatError.malformed("the engine has no pixel format for ASTC \(contents.texture.blockEdge)x\(contents.texture.blockEdge)")
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = pixelFormat
        descriptor.width = contents.texture.width
        descriptor.height = contents.texture.height
        descriptor.arrayLength = contents.texture.layerCount
        descriptor.mipmapLevelCount = contents.texture.mipLevelCount
        descriptor.usage = [.shaderRead]
        // Shared memory is the GPU's own on the devices that have ASTC, so
        // the blocks are written once and no second copy is kept.
        descriptor.storageMode = .shared
        guard contents.vertexRange.isEmpty == false,
              contents.indexRange.isEmpty == false,
              let vertexBuffer = device.makeBuffer(length: contents.vertexRange.count, options: .storageModeShared),
              let indexBuffer = device.makeBuffer(length: contents.indexRange.count, options: .storageModeShared),
              let texture = device.makeTexture(descriptor: descriptor) else {
            throw ModelTileMeshError.allocationFailed
        }
        let name = "ModelTile \(contents.tile.z)/\(contents.tile.x)/\(contents.tile.y)"
        vertexBuffer.label = "\(name) vertices"
        indexBuffer.label = "\(name) indices"
        texture.label = "\(name) textures"

        var isLoaded = false
#if !targetEnvironment(simulator)
        if let fileURL, let queue = MetalIOCommandQueues.shared(for: device) {
            isLoaded = await load(contents: contents,
                                  from: fileURL,
                                  vertexBuffer: vertexBuffer,
                                  indexBuffer: indexBuffer,
                                  texture: texture,
                                  device: device,
                                  queue: queue)
        }
#endif
        if isLoaded == false {
            copy(contents: contents, from: data, vertexBuffer: vertexBuffer, indexBuffer: indexBuffer, texture: texture)
        }
        // Whichever way the blocks came, they are checked where the GPU
        // reads them.
        try contents.checkGeometry(vertices: UnsafeRawBufferPointer(start: vertexBuffer.contents(),
                                                                    count: contents.vertexRange.count),
                                   indices: UnsafeRawBufferPointer(start: indexBuffer.contents(),
                                                                   count: contents.indexRange.count))
        return ModelTileMesh(contents: contents,
                             sourceETag: sourceETag,
                             vertexBuffer: vertexBuffer,
                             indexBuffer: indexBuffer,
                             texture: texture)
    }

    /// Puts a decoded tile of version 7 on the GPU. Its columns were made
    /// vertices and indices, and checked, as it was decoded, so nothing of
    /// its file is the GPU's to load.
    static func make(compact contents: CompactModelTile,
                     instances: ModelTileInstanceMesh? = nil,
                     partLoad: ModelTilePartLoad? = nil,
                     sourceETag: String? = nil,
                     device: MTLDevice) throws -> ModelTileMesh {
        guard !contents.vertices.isEmpty, !contents.indices.isEmpty else { throw ModelTileMeshError.allocationFailed }
        let name = "ModelTile \(contents.tile.z)/\(contents.tile.x)/\(contents.tile.y)"
        func upload<T>(_ data: [T], _ label: String) throws -> MTLBuffer {
            guard let buffer = data.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
            }) else { throw ModelTileMeshError.allocationFailed }
            buffer.label = name + " " + label
            return buffer
        }
        // Keep the compact ranges for visibility even on an all-instance
        // tile, but put neither its painted fallback nor its shadow on the
        // GPU when the whole pass can draw the prototype buffers instead.
        let usesCompact = instances?.ordinary.isEmpty != true
        let vertexBuffer = usesCompact ? try upload(contents.vertices, "vertices") : nil
        let indexBuffer = usesCompact ? try upload(contents.indices, "indices") : nil
        var shadow: ModelTileShadowMesh?
        let shadowModels = ModelTileShadowMesh.models(of: contents)
        if !shadowModels.isEmpty {
            let usesShadow = instances?.ordinaryShadows.isEmpty != true
            let positions = usesShadow ? try upload(contents.shadowVertices, "shadow vertices") : nil
            let triangles = usesShadow ? try upload(contents.shadowIndices, "shadow indices") : nil
            shadow = ModelTileShadowMesh(instances: instances?.casts == true ? instances : nil,
                                         vertexBuffer: positions, indexBuffer: triangles,
                                         models: shadowModels,
                                         runs: ModelTileCut.runs(of: shadowModels, without: []))
        }
        return ModelTileMesh(contents: contents,
                             sourceETag: sourceETag,
                             vertexBuffer: vertexBuffer,
                             indexBuffer: indexBuffer,
                             shadow: shadow,
                             instances: instances, partLoad: partLoad)
    }

    private init(contents: CompactModelTile,
                 sourceETag: String?,
                 vertexBuffer: MTLBuffer?,
                 indexBuffer: MTLBuffer?,
                 shadow: ModelTileShadowMesh?,
                 instances: ModelTileInstanceMesh?, partLoad: ModelTilePartLoad?) {
        self.partLoad = partLoad
        self.tile = contents.tile
        self.sourceETag = sourceETag
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.texture = nil
        self.shadow = shadow
        self.instances = instances
        let geometryBytes = (vertexBuffer?.length ?? 0) + (indexBuffer?.length ?? 0)
        let shadowBytes = (shadow?.vertexBuffer?.length ?? 0) + (shadow?.indexBuffer?.length ?? 0)
        self.costInBytes = geometryBytes + shadowBytes + (instances?.costInBytes ?? 0)
        self.indexCount = contents.indices.count
        self.boundsMinimum = contents.boundsMinimum
        self.boundsMaximum = contents.boundsMaximum
        self.positionMatrix = contents.positionMatrix
        self.modelIDs = Set(contents.models.map(\.id))
        self.models = Self.modelRanges(of: contents.models.map { ($0.id, $0.firstIndex, $0.indexCount) },
                                       indexCount: contents.indices.count)
        self.runs = [ModelTileRun(indices: 0..<contents.indices.count)]
        self.cells = contents.cells.map {
            ModelTileCell(indices: $0.firstIndex..<($0.firstIndex + $0.indexCount),
                          minimum: $0.boundsMinimum,
                          maximum: $0.boundsMaximum)
        }
        let tile = self.tile
        self.modelPlaces = contents.models.map { ModelTilePlace($0, in: tile) }
        self.modelCells = Dictionary(zip(contents.models.map(\.id), modelPlaces.map { 1 << UInt64($0.cell) }), uniquingKeysWith: |)
    }

    private init(contents: ModelTileContents,
                 sourceETag: String?,
                 vertexBuffer: MTLBuffer,
                 indexBuffer: MTLBuffer,
                 texture: MTLTexture) {
        self.tile = contents.tile
        self.sourceETag = sourceETag
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.texture = texture
        self.shadow = nil
        self.instances = nil
        self.partLoad = nil
        self.costInBytes = contents.vertexRange.count + contents.indexRange.count + contents.textureRange.count
        self.indexCount = contents.indexCount
        self.boundsMinimum = contents.boundsMinimum
        self.boundsMaximum = contents.boundsMaximum
        self.positionMatrix = contents.positionMatrix
        self.modelIDs = Set(contents.models.map(\.id))
        self.models = Self.modelRanges(of: contents.models.map { ($0.id, $0.firstIndex, $0.indexCount) },
                                       indexCount: contents.indexCount)
        self.runs = [ModelTileRun(indices: 0..<contents.indexCount)]
        self.cells = []
        self.modelPlaces = []
        self.modelCells = [:]
    }

    /// The ids of the models that stand in the cells of `mask`, the ones a
    /// tile with finer ones in it draws (`ModelTileCells.runs(of:in:)`).
    func modelIDs(in mask: UInt64) -> Set<String> {
        guard mask != BuildingTileCells.all, modelCells.isEmpty == false else { return modelIDs }
        return Set(modelCells.lazy.filter { $0.value & mask != 0 }.map(\.key))
    }

    /// The models as ranges of the index buffer, in its order, or none when
    /// one of them does not hold whole triangles inside the buffer.
    static func modelRanges(of models: [(id: String, firstIndex: Int, indexCount: Int)],
                            indexCount: Int) -> [ModelTileModelRange] {
        let isWhole = models.allSatisfy { model in
            model.firstIndex >= 0 && model.indexCount >= 0 && model.firstIndex % 3 == 0 && model.indexCount % 3 == 0
                && model.firstIndex + model.indexCount <= indexCount
        }
        guard isWhole else { return [] }
        return models.sorted { $0.firstIndex < $1.firstIndex }
            .map { ModelTileModelRange(id: $0.id, indices: $0.firstIndex..<($0.firstIndex + $0.indexCount)) }
    }

    /// Each texture layer of each mip level with its place in the tile's
    /// bytes, in the order the texture block keeps them.
    private static func forEachTextureImage(of contents: ModelTileContents,
                                            _ body: (_ level: Int, _ layer: Int, _ size: MTLSize,
                                                     _ byteOffset: Int, _ bytesPerRow: Int, _ byteCount: Int) -> Void) {
        var offset = contents.textureRange.lowerBound
        for level in 0..<contents.texture.mipLevelCount {
            let layerByteCount = contents.texture.layerByteCount(level: level)
            let size = MTLSize(width: max(1, contents.texture.width >> level),
                               height: max(1, contents.texture.height >> level),
                               depth: 1)
            for layer in 0..<contents.texture.layerCount {
                body(level, layer, size, offset, contents.texture.bytesPerRow(level: level), layerByteCount)
                offset += layerByteCount
            }
        }
    }

    /// The blocks copied from the tile's bytes in memory.
    private static func copy(contents: ModelTileContents,
                             from data: Data,
                             vertexBuffer: MTLBuffer,
                             indexBuffer: MTLBuffer,
                             texture: MTLTexture) {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            vertexBuffer.contents().copyMemory(from: base + contents.vertexRange.lowerBound,
                                               byteCount: contents.vertexRange.count)
            indexBuffer.contents().copyMemory(from: base + contents.indexRange.lowerBound,
                                              byteCount: contents.indexRange.count)
            forEachTextureImage(of: contents) { level, layer, size, byteOffset, bytesPerRow, byteCount in
                texture.replace(region: MTLRegion(origin: MTLOrigin(x: 0, y: 0, z: 0), size: size),
                                mipmapLevel: level,
                                slice: layer,
                                withBytes: base + byteOffset,
                                bytesPerRow: bytesPerRow,
                                bytesPerImage: byteCount)
            }
        }
    }

#if !targetEnvironment(simulator)
    /// The blocks loaded from the tile's file by the device's IO queue, in
    /// one command buffer. False when the file could not be opened, the
    /// load ended in error, or the queue did not answer in time.
    private static func load(contents: ModelTileContents,
                             from fileURL: URL,
                             vertexBuffer: MTLBuffer,
                             indexBuffer: MTLBuffer,
                             texture: MTLTexture,
                             device: MTLDevice,
                             queue: MTLIOCommandQueue) async -> Bool {
        guard let fileHandle = try? device.makeIOFileHandle(url: fileURL) else {
            return false
        }
        let commandBuffer = queue.makeCommandBuffer()
        commandBuffer.load(vertexBuffer,
                           offset: 0,
                           size: contents.vertexRange.count,
                           sourceHandle: fileHandle,
                           sourceHandleOffset: contents.vertexRange.lowerBound)
        commandBuffer.load(indexBuffer,
                           offset: 0,
                           size: contents.indexRange.count,
                           sourceHandle: fileHandle,
                           sourceHandleOffset: contents.indexRange.lowerBound)
        forEachTextureImage(of: contents) { level, layer, size, byteOffset, bytesPerRow, byteCount in
            commandBuffer.load(texture,
                               slice: layer,
                               level: level,
                               size: size,
                               sourceBytesPerRow: bytesPerRow,
                               sourceBytesPerImage: byteCount,
                               destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                               sourceHandle: fileHandle,
                               sourceHandleOffset: byteOffset)
        }
        let completed: Bool? = await CallbackTimeout.await(seconds: fileLoadTimeout) { complete in
            commandBuffer.addCompletedHandler { completedBuffer in
                complete(completedBuffer.status == .complete)
            }
            commandBuffer.commit()
        }
        if completed == nil {
            // Best effort: the copy from memory that follows writes the
            // same bytes a late answer would.
            commandBuffer.tryCancel()
        }
        return completed == true
    }
#endif

    private static func pixelFormat(blockEdge: Int) -> MTLPixelFormat? {
        switch blockEdge {
        case 4: return .astc_4x4_ldr
        case 5: return .astc_5x5_ldr
        case 6: return .astc_6x6_ldr
        case 8: return .astc_8x8_ldr
        case 10: return .astc_10x10_ldr
        case 12: return .astc_12x12_ldr
        default: return nil
        }
    }
}
