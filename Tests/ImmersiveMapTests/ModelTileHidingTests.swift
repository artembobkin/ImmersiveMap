// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The models of the model tiles the app hides by their ids: what is left
/// of a tile's indices, which tiles can be cut at all, and the frames the
/// controller asks for.
@MainActor
final class ModelTileHidingTests: XCTestCase {
    private final class Counter {
        var count = 0
    }

    private let models = [ModelTileModelRange(id: "a", indices: 0..<30),
                          ModelTileModelRange(id: "b", indices: 30..<60),
                          ModelTileModelRange(id: "c", indices: 60..<90),
                          ModelTileModelRange(id: "a", indices: 90..<120)]

    func testAHiddenModelLeavesTheRunsOfTheOthers() {
        XCTAssertEqual(ModelTileCut.runs(of: models, without: []), [ModelTileRun(indices: 0..<120)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["b"]), [ModelTileRun(indices: 0..<30), ModelTileRun(indices: 60..<120)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["c", "elsewhere"]), [ModelTileRun(indices: 0..<60), ModelTileRun(indices: 90..<120)])
    }

    /// The models of a tile of version 7 count from a vertex each, so each
    /// is a draw, one with no triangle none.
    func testModelsThatCountFromTheirOwnVerticesAreRunsApart() {
        let models = ModelTileMesh.modelRanges(of: [("a", 0, 30, 0), ("b", 30, 0, 20), ("c", 30, 30, 24)], indexCount: 60)
        XCTAssertEqual(ModelTileCut.runs(of: models, without: []),
                       [ModelTileRun(indices: 0..<30), ModelTileRun(indices: 30..<60, firstVertex: 24)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a"]), [ModelTileRun(indices: 30..<60, firstVertex: 24)])
    }

    func testEveryModelOfAnIdGoesAndATileOfHiddenModelsAloneDrawsNothing() {
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a"]), [ModelTileRun(indices: 30..<90)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a", "b", "c"]), [])
    }

    func testTheModelsAreRangesInTheOrderOfTheIndexBuffer() {
        let ranges = ModelTileMesh.modelRanges(of: [("b", 30, 60, 0), ("a", 0, 30, 0)], indexCount: 90)
        XCTAssertEqual(ranges, [ModelTileModelRange(id: "a", indices: 0..<30),
                                ModelTileModelRange(id: "b", indices: 30..<90)])
    }

    /// The format does not promise whole triangles: such a tile draws whole.
    func testATableThatCutsATriangleOrLeavesTheBufferGivesNoRanges() {
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 0, 31, 0)], indexCount: 90), [])
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 1, 30, 0)], indexCount: 90), [])
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 60, 60, 0)], indexCount: 90), [])
    }

    func testOnlyAnotherSetAsksForAFrame() {
        let controller = ImmersiveMapModelTilesController()
        let frames = Counter()
        let owner = NSObject()
        controller.setChangeHandler({ frames.count += 1 }, owner: owner)
        controller.setHiddenModelIDs(["way/1", "way/2"])
        controller.setHiddenModelIDs(["way/2", "way/1", "way/1"])
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(controller.hiddenModelIDs, ["way/1", "way/2"])
        controller.setHiddenModelIDs([String]())
        XCTAssertEqual(frames.count, 2)

        controller.clearChangeHandler(ownedBy: NSObject())
        controller.setHiddenModelIDs(["way/3"])
        XCTAssertEqual(frames.count, 3, "Another view's teardown does not detach this one")
        controller.clearChangeHandler(ownedBy: owner)
        controller.setHiddenModelIDs(["way/4"])
        XCTAssertEqual(frames.count, 3)
    }

    func testTheRuntimeHandsTheAttachedControllersIdsToTheFrame() {
        let runtime = ImmersiveMapModelTilesRuntime()
        let renderRuntime = ImmersiveMapRenderRuntime(configuration: ImmersiveMapSettings.day.renderLoop)
        XCTAssertEqual(runtime.hiddenModelIDs, [])
        let controller = ImmersiveMapModelTilesController()
        controller.setHiddenModelIDs(["way/1"])
        runtime.attachController(controller, renderRuntime: renderRuntime)
        XCTAssertEqual(runtime.hiddenModelIDs, ["way/1"])
        runtime.detachController()
        XCTAssertEqual(runtime.hiddenModelIDs, [])
    }
}
