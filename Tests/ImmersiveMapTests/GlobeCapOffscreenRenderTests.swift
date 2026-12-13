// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The polar caps paint constant style colours: the north cap the palette's
/// water, the south its polar ice. The harness sets both palette constants
/// and the fixture tiles to one magenta, so the disc over either pole (the
/// cap plus the last tile rows) must be that colour once the tiles are in.
/// Requires the compiled Metal library, so it skips under `swift test` and
/// runs in the xcodebuild workspace suite.
final class GlobeCapOffscreenRenderTests: XCTestCase {
    /// A colour that appears nowhere else in the map.
    private static let fixtureWater = SIMD4<Float>(1, 0, 1, 1)

    /// Looking at the north pole at zoom 2.5: the cap is the palette's
    /// water (set to magenta) and the tile rows around it are the magenta
    /// fixture ocean, so the whole disc is magenta once the tiles are in.
    /// Before they are, the cap alone cannot fill the disc.
    @MainActor
    func testNorthCapPaintsThePaletteWaterOverThePole() async throws {
        let harness = try makeHarness()
        // The camera centre cannot leave Mercator, so it sits on the last
        // tile row, a few pixels short of the cap; the disc checked below
        // reaches over the pole and down the far side.
        harness.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 85.0,
                                                              longitudeDegrees: 0,
                                                              zoom: 2.5))
        let baseline = try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))

        try await loadFixtureTiles(into: harness, maximumZoom: 3)
        let painted = try await harness.renderUntilSettled(changedFrom: baseline,
                                                            startingAt: OffscreenFrameHarness.frameTime(1))
        // The disc around the pole: the cap and the last tile rows. With
        // the placeholder grid gone nothing under-paints the seam, so the
        // gaps between the tile chords and the cap's inner edge show space:
        // a bounded sliver of the ring is allowed to be space-coloured, but
        // the palette's pole white and the placeholder blue may not show.
        let center = painted.size / 2
        let radius = painted.size / 10
        var offColour = 0
        var checked = 0
        for y in (center - radius) ... (center + radius) {
            for x in (center - radius) ... (center + radius) where (x - center) * (x - center) + (y - center) * (y - center) <= radius * radius {
                checked += 1
                let pixel = painted.pixel(x: x, y: y)
                if pixel.red < 240 || pixel.green > 15 || pixel.blue < 240 {
                    offColour += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 100)
        XCTAssertLessThan(offColour, checked / 6,
                          "\(offColour) of \(checked) pixels around the pole are not the tiles' colour")
    }

    /// The same disc check over the south pole, where the cap is the
    /// palette's polar ice (set to magenta). Both caps draw with back-face
    /// culling from one generator whose south fan is flipped to match the
    /// north's winding: getting the flip wrong culls the whole near side of
    /// one cap, which is exactly what this catches.
    @MainActor
    func testSouthCapPaintsThePalettePolarIceOverThePole() async throws {
        let harness = try makeHarness()
        harness.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: -85.0,
                                                              longitudeDegrees: 0,
                                                              zoom: 2.5))
        let baseline = try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        try await loadFixtureTiles(into: harness, maximumZoom: 3, southern: true)
        let painted = try await harness.renderUntilSettled(changedFrom: baseline,
                                                            startingAt: OffscreenFrameHarness.frameTime(1))
        let center = painted.size / 2
        let radius = painted.size / 10
        var offColour = 0
        var checked = 0
        for y in (center - radius) ... (center + radius) {
            for x in (center - radius) ... (center + radius) where (x - center) * (x - center) + (y - center) * (y - center) <= radius * radius {
                checked += 1
                let pixel = painted.pixel(x: x, y: y)
                if pixel.red < 240 || pixel.green > 15 || pixel.blue < 240 {
                    offColour += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 100)
        XCTAssertLessThan(offColour, checked / 6,
                          "\(offColour) of \(checked) pixels around the south pole are not the tiles' colour")
    }

    // MARK: - Helpers

    @MainActor
    private func makeHarness() throws -> OffscreenFrameHarness {
        let configuration = ProtomapsBasemapTheme.day
            .layers {
                $0.water = ImmersiveMapRGBACurve(Self.fixtureWater)
                $0.ice = ImmersiveMapRGBACurve(Self.fixtureWater)
            }
        var settings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: configuration))
        // The caps are the theme's water and ice: both poles are the fixture
        // magenta too, so the disc checks cover cap and tiles alike.
        // The stars twinkle with scene time; a settle loop needs a still sky.
        settings.scene.starfield.starCount = 0
        // The sun shades the globe and its caps by the subsolar point, which
        // puts one pole on the night side: the disc checks read the colour
        // the caps paint, so the light is off.
        settings.scene.globeLight.isEnabled = false
        return try OffscreenFrameHarness.makeOrSkip(settings: settings)
    }

    @MainActor
    private func loadFixtureTiles(into harness: OffscreenFrameHarness, maximumZoom: Int,
                                  southern: Bool = false) async throws {
        let data = VectorTileFixture.fullCoverageTile(layerName: "water", properties: ["kind": "ocean"])
        // Every tile of the pole rows down to `maximumZoom`, plus the
        // neighbourhood under the camera.
        var tiles = Set(WebMercatorTileScheme.neighbourhoodPyramid(latitude: southern ? -85.0 : 85.0,
                                                                   longitude: 0,
                                                                   maximumZoom: maximumZoom))
        for z in 0 ... maximumZoom {
            for x in 0 ..< (1 << z) {
                tiles.insert(Tile(x: x, y: southern ? (1 << z) - 1 : 0, z: z))
            }
        }
        for tile in tiles.sorted(by: { ($0.z, $0.x) < ($1.z, $1.x) }) {
            let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(didMaterialize, "Fixture tile \(tile.z)/\(tile.x)/\(tile.y) must parse")
        }
    }

    private func isFixtureWater(_ pixel: RenderedFrame.Pixel) -> Bool {
        pixel.red == 255 && pixel.green == 0 && pixel.blue == 255
    }
}
