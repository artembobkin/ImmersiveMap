// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A colour follows the zoom on either surface: an ocean that is a magenta
/// over a country and a navy past it shows the magenta at a country's zoom
/// whether the map there is a globe or a plane. No other colour of the
/// frame comes near the magenta.
final class ColourByZoomOffscreenRenderTests: XCTestCase {
    private static let countryWater = SIMD4<Float>(1, 0, 1, 1)
    private static let streetWater = SIMD4<Float>(0.05, 0.1, 0.3, 1)

    @MainActor
    func testTheGlobeWearsTheColourOfItsZoom() async throws {
        try await assertTheOceanIsTheCountrys(globe: true)
    }

    @MainActor
    func testThePlaneWearsTheColourOfItsZoom() async throws {
        try await assertTheOceanIsTheCountrys(globe: false)
    }

    @MainActor
    private func assertTheOceanIsTheCountrys(globe: Bool) async throws {
        let painted = try await paintedFrame(try makeHarness(globe: globe))
        let (magenta, checked) = Self.count(painted, where: Self.isCountryWater)
        XCTAssertGreaterThan(checked, 100)
        XCTAssertGreaterThan(magenta, checked * 9 / 10,
                             "\(checked - magenta) of \(checked) pixels at the centre are not the water of the zoom")
    }

    @MainActor
    private func makeHarness(globe: Bool) throws -> OffscreenFrameHarness {
        let night = ImmersiveMapSettings.night.mapStyle.basemapTheme ?? .day
        let theme = night.layers {
            $0.water = ImmersiveMapRGBACurve([0: Self.countryWater, 5: Self.streetWater], interpolation: .step)
        }
        var settings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: theme))
        settings.presentation.isGlobeEnabled = globe
        // The sun shades the globe by the subsolar point and the stars
        // twinkle with scene time: the pixels are read for the water's own
        // colour, so both are off, and the plane's air with them.
        settings.scene.starfield.starCount = 0
        settings.scene.globeLight.isEnabled = false
        settings.scene.atmosphere.isEnabled = false
        settings.scene.fog.isEnabled = false
        settings.labels.isEnabled = false
        return try OffscreenFrameHarness.makeOrSkip(settings: settings)
    }

    /// The frame once the fixture ocean is in under a camera over the
    /// equator at a globe zoom.
    @MainActor
    private func paintedFrame(_ harness: OffscreenFrameHarness) async throws -> RenderedFrame {
        harness.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 0, longitudeDegrees: 0, zoom: 2.5))
        let baseline = try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        let data = VectorTileFixture.fullCoverageTile(layerName: "water", properties: ["kind": "ocean"])
        let tiles = Set(WebMercatorTileScheme.neighbourhoodPyramid(latitude: 0, longitude: 0, maximumZoom: 3, radius: 2))
        for tile in tiles.sorted(by: { ($0.z, $0.x, $0.y) < ($1.z, $1.x, $1.y) }) {
            let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(didMaterialize, "Fixture tile \(tile.z)/\(tile.x)/\(tile.y) must parse")
        }
        return try await harness.renderUntilSettled(changedFrom: baseline,
                                                    startingAt: OffscreenFrameHarness.frameTime(1))
    }

    /// The pixels of the disc at the frame's centre, a tenth of the frame
    /// across, that satisfy `test`, and how many were read.
    private static func count(_ frame: RenderedFrame, where test: (RenderedFrame.Pixel) -> Bool) -> (Int, Int) {
        let center = frame.size / 2
        let radius = frame.size / 10
        var matching = 0
        var checked = 0
        for y in (center - radius) ... (center + radius) {
            for x in (center - radius) ... (center + radius)
            where (x - center) * (x - center) + (y - center) * (y - center) <= radius * radius {
                checked += 1
                if test(frame.pixel(x: x, y: y)) {
                    matching += 1
                }
            }
        }
        return (matching, checked)
    }

    private static func isCountryWater(_ pixel: RenderedFrame.Pixel) -> Bool {
        pixel.red > 240 && pixel.green < 15 && pixel.blue > 240
    }
}
