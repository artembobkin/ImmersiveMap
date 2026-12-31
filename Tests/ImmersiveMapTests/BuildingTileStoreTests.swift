// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import PMTiles
import ModelTileFormat
import ModelTileFormatTestSupport
#if canImport(MvtTestSupport)
import MvtTestSupport
#endif
import os
import XCTest

/// The closer buildings' store: what a host answers becomes buildings, none,
/// or another try later, and a store that follows another keeps its
/// buildings standing.
final class BuildingTileStoreTests: XCTestCase {
    private static let tile = Tile(x: 39632, y: 20560, z: 16)

    private final class Sink: RenderFrameEventSink, @unchecked Sendable {
        let reasons = Locked<[RenderInvalidationReason]>([])
        func invalidate(_ reason: RenderInvalidationReason) { reasons.withLock { $0.append(reason) } }
        func applyActivityState(_ state: RenderActivityState) {}
        func completeSceneModelPathAnimations(_: [SceneModelPathAnimationResult]) {}
        func updateSelectionPickData(_ pickData: [any SelectionPickData]) {}
        func updateDebugOverlayHUDSnapshot(_ snapshot: DebugOverlayHUDSnapshot?) {}
        func updateAnnotationProjectionSnapshot(_ snapshot: AnnotationProjectionSnapshot) {}
    }

    private func makeStore(sink: Sink,
                           predecessor: BuildingTileStore? = nil,
                           discard: @escaping @Sendable (Tile) -> Void = { _ in },
                           now: @escaping @Sendable () -> TimeInterval = { 1_000 },
                           load: @escaping @Sendable (Tile) async throws -> VersionedTileSource.Outcome) throws -> BuildingTileStore {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        let store = BuildingTileStore(device: device,
                                      parser: .forTests(settings: .day),
                                      costLimitBytes: 1 << 20,
                                      partLimits: ImmersiveMapSettings.day.buildingTiles.partLimits,
                                      predecessor: predecessor,
                                      loadTile: load,
                                      discardCachedTile: discard,
                                      now: now,
                                      networkAvailability: NetworkAvailability(monitorsSystemPath: false))
        store.eventSink = sink
        return store
    }

    private func wait(_ count: Int, _ sink: Sink) async throws {
        let deadline = Date().addingTimeInterval(10)
        while sink.reasons.withLock({ $0.count }) < count {
            guard Date() < deadline else { return XCTFail("The load never ended") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private static let building = BuildingTileFixture.tileData([BuildingTileFixture.building(id: 1, model: "tower")])

    func testATileLoadsAndDrawsItsBuildings() async throws {
        let sink = Sink()
        let store = try makeStore(sink: sink) { _ in .tile(Self.building, fileURL: nil) }
        XCTAssertEqual(store.contents(for: [Self.tile]).pending, [Self.tile])
        try await wait(1, sink)
        let answer = store.contents(for: [Self.tile])
        XCTAssertTrue(answer.pending.isEmpty)
        XCTAssertEqual(answer.ready.first?.tile, Self.tile)
        XCTAssertEqual(answer.ready.first.map { Set($0.modelRanges.keys) }, ["tower"])
        XCTAssertEqual(sink.reasons.withLock { $0.first }, .buildingTileLoaded)
    }

    /// The tile of the models' fixture, 14/9904/5121.
    private static let modelsTile = Tile(x: 9904, y: 5121, z: 14)

    /// A building tile with a model tile in it, as the core's
    /// `building_tile::with_models` writes it: the field 16 of the vector
    /// tile's message.
    private static func withModels(_ buildings: Data, _ models: Data) -> Data {
        var length = models.count
        var field = Data([0x82, 0x01])
        while length >= 0x80 {
            field.append(UInt8(length & 0x7F) | 0x80)
            length >>= 7
        }
        field.append(UInt8(length))
        return buildings + field + models
    }

    /// The models of a place come in its building tile and are kept with
    /// it: one tile, one load.
    func testATileCarriesItsModels() async throws {
        let sink = Sink()
        let data = Self.withModels(Self.building, CompactModelTileFixture.tile)
        let store = try makeStore(sink: sink) { _ in .tile(data, fileURL: nil) }
        _ = store.contents(for: [Self.modelsTile])
        try await wait(1, sink)
        let tile = try XCTUnwrap(store.contents(for: [Self.modelsTile]).ready.first)
        XCTAssertTrue(tile.hasBuildings)
        XCTAssertEqual(Set(tile.modelRanges.keys), ["tower"])
        let models = try XCTUnwrap(tile.models)
        XCTAssertEqual(models.tile, Self.modelsTile)
        XCTAssertEqual(models.modelIDs, ["west", "east"])
        XCTAssertEqual(tile.costInBytes, tile.vertices.buffer.length + tile.indices.buffer.length + tile.styles.buffer.length + models.costInBytes)
    }

    /// A map tile with the same in it: its own bytes of the buildings make
    /// them, and bytes that cannot be read leave the ground without any.
    func testAMapTileStandsItsBuildingsAndModels() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        let settings = ImmersiveMapSettings.day
        func buildings(_ settings: ImmersiveMapSettings) -> MapTileBuildings? {
            MapTileBuildings(settings: settings, styleRuntime: MapStyleRuntime(settings: settings), localTiles: EmptyLocalTilesSource(), device: device)
        }
        let maker = try XCTUnwrap(buildings(settings))
        let map = Self.withModels(VectorTileFixture.layerTile(layerName: "roads", features: []) + Self.building, CompactModelTileFixture.tile)
        let source = try BuildingTileModels.buildingTile(in: map, layer: BuildingTileParser.layerName)
        XCTAssertEqual(source, Self.withModels(Self.building, CompactModelTileFixture.tile), "The ground is left out")

        let made = try XCTUnwrap(maker.make(tile: Self.modelsTile, source: source).buildings)
        XCTAssertEqual(Set(made.modelRanges.keys), ["tower"])
        XCTAssertEqual(made.models?.modelIDs, ["west", "east"])
        XCTAssertNil(try maker.make(tile: Self.modelsTile, source: Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF])).buildings)
        XCTAssertNil(try maker.make(tile: Self.modelsTile, source: Data()).buildings)
        XCTAssertNil(buildings(settings.buildingTiles(nil)), "A map without buildings")
    }

    /// Models where no building is are a tile all the same, with nothing
    /// of the buildings to draw.
    func testATileOfModelsAloneIsATile() async throws {
        let sink = Sink()
        let data = Self.withModels(Data(), CompactModelTileFixture.tile)
        let store = try makeStore(sink: sink) { _ in .tile(data, fileURL: nil) }
        _ = store.contents(for: [Self.modelsTile])
        try await wait(1, sink)
        let tile = try XCTUnwrap(store.contents(for: [Self.modelsTile]).ready.first)
        XCTAssertFalse(tile.hasBuildings)
        XCTAssertNotNil(tile.models)
        XCTAssertFalse(store.isKnownEmpty(Self.modelsTile))
    }

    /// Models that say they are of another tile are no tile's: the tile is
    /// dropped, and its cached file with it.
    func testModelsOfAnotherTileAreRefused() async throws {
        let sink = Sink()
        let discarded = OSAllocatedUnfairLock(initialState: [Tile]())
        let data = Self.withModels(Self.building, CompactModelTileFixture.tile)
        let store = try makeStore(sink: sink, discard: { tile in discarded.withLock { $0.append(tile) } }) { _ in .tile(data, fileURL: nil) }
        _ = store.contents(for: [Self.tile])
        try await wait(1, sink)
        XCTAssertTrue(store.contents(for: [Self.tile]).ready.isEmpty)
        XCTAssertEqual(discarded.withLock { $0 }, [Self.tile])
    }

    /// HTTP 204 and a tile with no buildings in it: nothing stands there,
    /// and nothing stands in.
    func testATileWithoutBuildingsIsKnownEmpty() async throws {
        for outcome in [VersionedTileSource.Outcome.missing, .tile(BuildingTileFixture.tileData([]), fileURL: nil)] {
            let sink = Sink()
            let store = try makeStore(sink: sink) { _ in outcome }
            _ = store.contents(for: [Self.tile])
            try await wait(1, sink)
            XCTAssertTrue(store.isKnownEmpty(Self.tile))
            XCTAssertTrue(store.contents(for: [Self.tile]).pending.isEmpty)
        }
    }

    func testBytesThatAreNoTileAreDiscarded() async throws {
        let sink = Sink()
        let discarded = Locked<[Tile]>([])
        let store = try makeStore(sink: sink, discard: { tile in discarded.withLock { $0.append(tile) } }) { _ in
            .tile(Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF]), fileURL: nil)
        }
        _ = store.contents(for: [Self.tile])
        try await wait(1, sink)
        XCTAssertEqual(discarded.withLock { $0 }, [Self.tile])
    }

    /// HTTP 429 with `Retry-After`: the host is not asked sooner, however
    /// long it says. An unreachable one is a try later and never an empty
    /// tile.
    func testAHostThatAsksToWaitIsNotAskedSooner() async throws {
        let sink = Sink()
        let clock = Locked<TimeInterval>(1_000)
        let loads = Locked(0)
        let store = try makeStore(sink: sink, now: { clock.withLock { $0 } }) { _ in
            if loads.withLock({ $0 += 1; return $0 }) == 1 {
                throw PMTilesArchiveClient.Failure.http(statusCode: 429, body: Data(), retryAfter: 300)
            }
            return .tile(Self.building, fileURL: nil)
        }
        _ = store.contents(for: [Self.tile])
        try await wait(1, sink)
        XCTAssertFalse(store.isKnownEmpty(Self.tile))
        clock.withLock { $0 += 299 }
        XCTAssertTrue(store.contents(for: [Self.tile]).pending.isEmpty)
        XCTAssertEqual(loads.withLock { $0 }, 1)
        clock.withLock { $0 += 2 }
        XCTAssertEqual(store.contents(for: [Self.tile]).pending, [Self.tile])
        try await wait(2, sink)
        XCTAssertEqual(store.contents(for: [Self.tile]).ready.count, 1)
    }

    /// Another style makes another store. The buildings of the first stand
    /// until the last one's are in, through a store that loaded nothing.
    func testTheBuildingsStandThroughStoresThatFollowEachOther() async throws {
        let sink = Sink()
        let first = try makeStore(sink: sink) { _ in .tile(Self.building, fileURL: nil) }
        _ = first.contents(for: [Self.tile])
        try await wait(1, sink)
        let standing = try XCTUnwrap(first.contents(for: [Self.tile]).ready.first)

        let second = try makeStore(sink: Sink(), predecessor: first) { _ in throw CancellationError() }
        let thirdSink = Sink()
        let third = try makeStore(sink: thirdSink, predecessor: second) { _ in .tile(Self.building, fileURL: nil) }
        let waiting = third.contents(for: [Self.tile])
        XCTAssertTrue(waiting.ready.first === standing)
        XCTAssertEqual(waiting.pending, [Self.tile], "Still on its way")
        try await wait(1, thirdSink)
        let own = third.contents(for: [Self.tile])
        XCTAssertFalse(own.ready.first === standing)
        XCTAssertEqual(own.ready.count, 1)
    }

    /// A tile kept on disk: asked with its ETag in a new session, served
    /// from the disk for 304 and without a network, and anew when changed.
    func testATileIsAskedAboutOncePerSession() async throws {
        let caches = FileManager.default.temporaryDirectory.appendingPathComponent("BuildingTileStoreTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: caches) }
        let served = Locked<(data: Data, etag: String)?>((Self.building, "\"b1\""))
        let asked = Locked<[String?]>([])
        func session() -> VersionedTileSource {
            VersionedTileSource(kind: .buildings,
                                addresses: TileURLClient(template: "https://tiles.example.com/b/{z}/{x}/{y}.mvt") { _, headers in
                                    let tag = headers["If-None-Match"]
                                    asked.withLock { $0.append(tag) }
                                    guard let answer = served.withLock({ $0 }) else {
                                        throw PMTilesArchiveClient.Failure.network("unreachable")
                                    }
                                    if tag == answer.etag { return .init(statusCode: 304, headers: ["ETag": answer.etag]) }
                                    return .init(statusCode: 200, headers: ["ETag": answer.etag], body: answer.data)
                                },
                                cacheKey: "buildings",
                                diskCacheSizeInBytes: 1 << 20,
                                clearsDiskCache: false,
                                baseCachesDirectory: caches)
        }
        func bytes(_ source: VersionedTileSource) async throws -> Data? {
            guard case .tile(let data, _) = try await source.tileBytes(Self.tile) else { return nil }
            return data
        }
        let first = session()
        _ = try await bytes(first)
        _ = try await bytes(first)
        XCTAssertEqual(asked.withLock { $0 }, [nil], "Once in a session")

        let unchanged = try await bytes(session())
        XCTAssertEqual(unchanged, Self.building)
        XCTAssertEqual(asked.withLock { $0 }, [nil, "\"b1\""])

        served.withLock { $0 = nil }
        let offline = try await bytes(session())
        XCTAssertEqual(offline, Self.building)

        let changed = BuildingTileFixture.tileData([BuildingTileFixture.building(id: 2)])
        served.withLock { $0 = (changed, "\"b2\"") }
        let anew = try await bytes(session())
        XCTAssertEqual(anew, changed)
    }
}
