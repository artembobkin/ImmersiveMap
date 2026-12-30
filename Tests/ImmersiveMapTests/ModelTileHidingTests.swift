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

    /// A model with no triangle is no draw and parts no run.
    func testAModelWithNoTriangleIsNoRun() {
        let models = ModelTileMesh.modelRanges(of: [("a", 0, 30), ("b", 30, 0), ("c", 30, 30)], indexCount: 60)
        XCTAssertEqual(ModelTileCut.runs(of: models, without: []), [ModelTileRun(indices: 0..<60)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a"]), [ModelTileRun(indices: 30..<60)])
    }

    /// The cells one after another on the curve are one draw, an empty
    /// cell between them parts nothing, and a tile whose every cell with a
    /// model is in view draws whole.
    func testTheCellsInViewAreRunsOfTheTilesIndices() {
        let cell = { (indices: Range<Int>, x: Float) in
            ModelTileCell(indices: indices, minimum: SIMD3(x, 0, 0), maximum: SIMD3(x + 1, 1, 1))
        }
        let cells = [cell(0..<30, 0), cell(30..<30, 1), cell(30..<60, 2), cell(60..<90, 3), cell(90..<120, 4)]
        XCTAssertNil(ModelTileCells.visibleRuns(of: cells, isVisible: { _ in true }))
        XCTAssertNil(ModelTileCells.visibleRuns(of: cells, isVisible: { $0.minimum.x != 1 }),
                     "a cell with no model is not asked for")
        XCTAssertEqual(ModelTileCells.visibleRuns(of: cells, isVisible: { $0.minimum.x != 3 }),
                       [ModelTileRun(indices: 0..<60), ModelTileRun(indices: 90..<120)])
        XCTAssertEqual(ModelTileCells.visibleRuns(of: cells, isVisible: { _ in false }), [])
        XCTAssertNil(ModelTileCells.visibleRuns(of: [], isVisible: { _ in false }), "a tile of version 6 draws whole")
    }

    /// A tile with finer ones in it draws the models that stand in the
    /// cells still its own.
    func testATileDrawsTheModelsOfItsCells() {
        let places = [ModelTilePlace(indices: 0..<30, cell: 0), ModelTilePlace(indices: 30..<60, cell: 1),
                      ModelTilePlace(indices: 60..<90, cell: 63)]
        XCTAssertNil(ModelTileCells.runs(of: places, in: BuildingTileCells.all))
        XCTAssertEqual(ModelTileCells.runs(of: places, in: 0b11), [ModelTileRun(indices: 0..<60)])
        XCTAssertEqual(ModelTileCells.runs(of: places, in: 1 | 1 << 63), [ModelTileRun(indices: 0..<30), ModelTileRun(indices: 60..<90)])
        XCTAssertEqual(ModelTileCells.runs(of: places, in: 0b100), [])
        XCTAssertNil(ModelTileCells.runs(of: [], in: 1), "a tile of version 6 draws whole")
    }

    /// What is left of a tile with a hidden model, in the cells in view.
    func testTheCellsInViewOfATileWithHiddenModels() {
        let run = { (indices: Range<Int>) in ModelTileRun(indices: indices) }
        XCTAssertEqual(ModelTileCells.intersection(of: [run(0..<30), run(60..<120)], and: [run(15..<90)]),
                       [run(15..<30), run(60..<90)])
        XCTAssertEqual(ModelTileCells.intersection(of: [run(0..<30)], and: [run(30..<60)]), [])
        XCTAssertEqual(ModelTileCells.intersection(of: [run(0..<120)], and: [run(0..<30), run(90..<120)]),
                       [run(0..<30), run(90..<120)])
    }

    func testEveryModelOfAnIdGoesAndATileOfHiddenModelsAloneDrawsNothing() {
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a"]), [ModelTileRun(indices: 30..<90)])
        XCTAssertEqual(ModelTileCut.runs(of: models, without: ["a", "b", "c"]), [])
    }

    func testTheModelsAreRangesInTheOrderOfTheIndexBuffer() {
        let ranges = ModelTileMesh.modelRanges(of: [("b", 30, 60), ("a", 0, 30)], indexCount: 90)
        XCTAssertEqual(ranges, [ModelTileModelRange(id: "a", indices: 0..<30),
                                ModelTileModelRange(id: "b", indices: 30..<90)])
    }

    /// The format does not promise whole triangles: such a tile draws whole.
    func testATableThatCutsATriangleOrLeavesTheBufferGivesNoRanges() {
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 0, 31)], indexCount: 90), [])
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 1, 30)], indexCount: 90), [])
        XCTAssertEqual(ModelTileMesh.modelRanges(of: [("a", 60, 60)], indexCount: 90), [])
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
