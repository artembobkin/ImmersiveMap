// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The theme's extrusion switch (`ProtomapsBasemapTheme.features.buildingExtrusion`):
/// off, the built-in style answers a flat fill for every building, and the
/// building tiles lay theirs on the ground. The switch
/// is part of the theme, so it is prepared-cache identity and a heavy
/// settings change like any other theme change.
@MainActor
final class BuildingExtrusionToggleTests: XCTestCase {
    private static let tile = Tile(x: 19816, y: 10280, z: 15)

    private static func theme(extrusion: Bool) -> ProtomapsBasemapTheme {
        ProtomapsBasemapTheme.day.apply { theme in
            theme.features.buildingExtrusion = extrusion
        }
    }

    private func parse(extrusion: Bool, _ features: [VectorTileFixture.Feature]) throws -> ParsedBuildingTile? {
        try BuildingTileParser
            .forTests(settings: .dayWithoutRelief,
                      mapStyle: ProtomapsBasemapDefaultMapStyle(theme: Self.theme(extrusion: extrusion)))
            .parse(tile: Self.tile, mvtData: BuildingTileFixture.tileData(features))
    }

    /// Off, the buildings are laid flat: every footprint at one height, a
    /// part and the outline over it alike, and the tile says so.
    func testDisabledExtrusionLaysTheBuildingsFlat() throws {
        let features = [BuildingTileFixture.building(id: 1, height: 40),
                        BuildingTileFixture.building(id: 2, x: 2048, height: nil),
                        BuildingTileFixture.building(id: 3, x: 3072, kind: "building_part", height: 90, minHeight: 30)]
        let raised = try XCTUnwrap(parse(extrusion: true, features))
        XCTAssertFalse(raised.isFlat)
        XCTAssertGreaterThan(Set(raised.mesh.vertices.map(\.positionZ)).count, 2, "Each to its own height")

        let flat = try XCTUnwrap(parse(extrusion: false, features))
        XCTAssertTrue(flat.isFlat)
        XCTAssertEqual(flat.mesh.buildingAnchors.count, 3)
        XCTAssertEqual(Set(flat.mesh.vertices.map(\.positionZ)).count, 2, "The ground and one height")
    }

    func testTheSwitchIsPartOfTheThemeFingerprint() {
        XCTAssertNotEqual(Self.theme(extrusion: true).cacheFingerprint,
                          Self.theme(extrusion: false).cacheFingerprint,
                          "A tile prepared flat must not answer a map that wants its buildings raised")
    }

    func testExtrusionIsOnByDefault() {
        XCTAssertTrue(ProtomapsBasemapTheme.day.features.buildingExtrusion, "Buildings rise unless asked not to")
    }

    /// The tiles are prepared again behind the ones on screen: the
    /// renderer stays.
    func testTogglingTheSwitchPreparesTheTilesAgain() {
        let old = ImmersiveMapSettings.day
        let new = old.mapStyle(ProtomapsBasemapMapStyle(theme: Self.theme(extrusion: false)))
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: old, to: new)
        XCTAssertTrue(plan.actions.contains(.rebuildPreparedData),
                      "Extrusions are baked at parse time: the prepared tiles must rebuild")
        XCTAssertTrue(plan.actions.contains(.invalidateCaches))
        XCTAssertFalse(plan.requiresRendererRecreation)
    }
}

/// The rise out of the ground as the SwiftUI modifier sets it
/// (`ImmersiveMapSettings.buildingExtrusion(...)`).
final class ExtrusionRiseModifierTests: XCTestCase {
    func testTheModifierLeavesTheOtherValuesAsConfigured() {
        let settings = ImmersiveMapSettings.day
            .buildingExtrusion(buildingsMinimumZoom: 16, riseSeconds: 1)
            .buildingExtrusion(riseSeconds: 0.25)
        XCTAssertEqual(settings.scene.extrusion.buildingsMinimumZoom, 16)
        XCTAssertEqual(settings.scene.extrusion.riseSeconds, 0.25)
        XCTAssertEqual(settings.scene.extrusion.buildingsDistanceZoomDrop,
                       ImmersiveMapSettings.day.scene.extrusion.buildingsDistanceZoomDrop)
    }

    func testTheFallOfTheDetailIsHeldToItsRange() {
        XCTAssertEqual(ImmersiveMapSettings.day.buildingExtrusion(buildingsDistanceZoomDrop: -1).scene.extrusion.buildingsDistanceZoomDrop, 0)
        XCTAssertEqual(ImmersiveMapSettings.day.modelArchiveSettings(distanceZoomDrop: 99).modelArchive.distanceZoomDrop, 8)
    }

    func testARiseOfNoTimeStandsALayerUpAtOnce() {
        XCTAssertEqual(ImmersiveMapSettings.day.buildingExtrusion(riseSeconds: 0).scene.extrusion.riseSeconds, 0)
        XCTAssertEqual(ImmersiveMapSettings.day.buildingExtrusion(riseSeconds: -1).scene.extrusion.riseSeconds, 0,
                       "A negative time is zero")
        XCTAssertEqual(ImmersiveMapSettings.day.buildingExtrusion(buildingsMinimumZoom: 16).scene.extrusion.riseSeconds,
                       ImmersiveMapSettings.day.scene.extrusion.riseSeconds, "An omitted time is the file's")
    }
}
