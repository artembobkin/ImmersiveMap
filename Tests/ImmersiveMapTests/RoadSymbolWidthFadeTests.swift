// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Mvt
import XCTest
import simd

/// A contract of the street-level road picture: a road is a symbol of a
/// width in points, frozen on the ground from the theme's world lock zoom.
final class RoadSymbolWidthFadeTests: XCTestCase {
    // MARK: - The symbol

    func testRoadsAreSymbolsOfAFixedWidthOnScreen() {
        let style = ProtomapsBasemapDefaultMapStyle(theme: .day)
        let primary = style.makeStyle(data: DetFeatureStyleData(layerName: "roads",
                                                                properties: ProtomapsRoadSpelling.values(forClass: "primary"),
                                                                tile: Tile(x: 19807, y: 10243, z: 15)))
        let fill = primary.resolvedLineRenderPasses.first { $0.roadPassRole == .fill }!
        XCTAssertEqual(fill.lineWidthPoints,
                       ProtomapsBasemapTheme.day.roadMetrics.symbolWidthPoints.primary,
                       "a primary is the theme's symbol in points at every zoom")
        XCTAssertNil(primary.resolvedLineRenderPasses.first { $0.roadPassRole == .casing },
                     "the symbol draws kerbless like the rest of the automobile tier")
        XCTAssertGreaterThan(fill.lineGeometry.lineWidth, 0, "the ribbon hosts the point width")
    }

    func testTheThemeStatesTheSymbolWidthTheWorldLockAndTheFirstZoomOfAClass() {
        func fill(_ theme: ProtomapsBasemapTheme, cls: String, z: Int) -> TestRoadPass? {
            ProtomapsBasemapDefaultMapStyle(theme: theme)
                .makeStyle(data: DetFeatureStyleData(layerName: "roads",
                                                     properties: ProtomapsRoadSpelling.values(forClass: cls),
                                                     tile: Tile(x: 0, y: 0, z: z)))
                .resolvedLineRenderPasses.first { $0.roadPassRole == .fill }
        }
        let standard = ProtomapsBasemapTheme.day
        XCTAssertEqual(fill(standard, cls: "minor", z: 14)?.pointWidthWorldLockZoom, 15,
                       "a road keeps its width on the ground from camera zoom 15")
        XCTAssertNotNil(fill(standard, cls: "minor", z: 12), "the small network draws from the tile that ships it")

        let changed = standard.roadMetrics { metrics in
            metrics.worldLockZoom = 15.5
            metrics.symbolWidthPoints.minor = 3
            metrics.minimumTileZoom.minor = 14
        }
        XCTAssertEqual(fill(changed, cls: "minor", z: 14)?.pointWidthWorldLockZoom, 15.5)
        XCTAssertEqual(fill(changed, cls: "minor", z: 14)?.lineWidthPoints, 3)
        XCTAssertNil(fill(changed, cls: "minor", z: 13), "a theme can still hold a class back")
        XCTAssertNotEqual(changed.cacheFingerprint, standard.cacheFingerprint,
                          "the metrics are baked into the tiles, so they are part of the cache identity")
    }

    func testTheWorldLockZoomReachesTheShaderStyle() {
        let pass = LinePass(key: 1, color: .testColor, lineWidthPoints: 4, pointWidthWorldLockZoom: 14,
                            lineGeometry: LineGeometryStyle(lineWidth: 48))
        XCTAssertEqual(TileUnificationStage.makeTileLineStyle(from: pass).worldLockZoom, 14)
    }

    /// The style table's entry names the colour's place in the palette and
    /// carries what the passes are chosen by: whether it is opaque at every
    /// zoom.
    func testTheTableEntryCarriesThePaletteFlags() {
        var palette = ImmersiveMapPalette()
        let plain = palette.add(ImmersiveMapPaletteColor([0.5, 0.6, 0.7, 1]))
        let veiledBelow = palette.add(ImmersiveMapPaletteColor([6: [0.5, 0.6, 0.7, 0.4], 7: [0.5, 0.6, 0.7, 1]]))
        let geometry = LineGeometryStyle(lineWidth: 8)

        let plainEntry = BakedStyle(pass: LinePass(key: 1, color: plain, lineGeometry: geometry), palette: palette).tableEntry
        XCTAssertEqual(plainEntry.paletteIndex, UInt32(plain.index))
        XCTAssertTrue(plainEntry.isOpaque)

        let veiledEntry = BakedStyle(pass: LinePass(key: 2, color: veiledBelow, lineGeometry: geometry), palette: palette).tableEntry
        XCTAssertFalse(veiledEntry.isOpaque, "translucent at one zoom is translucent")

        let fillEntry = BakedStyle(fill: FillStyle(key: 3, color: veiledBelow), palette: palette).tableEntry
        XCTAssertEqual(fillEntry.paletteIndex, UInt32(veiledBelow.index))
        XCTAssertFalse(fillEntry.isOpaque)
    }

    /// The stops of a road's colour below the street zooms are the country
    /// view's: the strokes of its tiles wear them and are translucent, and
    /// from the road path's first tile the road is opaque.
    func testTheCountryViewsVeilStaysOffTheStreets() throws {
        func fill(_ theme: ProtomapsBasemapTheme, cls: String, z: Int) throws -> ImmersiveMapPaletteColor {
            let style = ProtomapsBasemapDefaultMapStyle(theme: theme)
            let made = style.makeStyle(data: DetFeatureStyleData(layerName: "roads",
                                                                 properties: ProtomapsRoadSpelling.values(forClass: cls),
                                                                 tile: Tile(x: 0, y: 0, z: z)))
            let pass = try XCTUnwrap(made.resolvedLineRenderPasses.first { $0.roadPassRole == .fill })
            return style.palette[pass.color]
        }
        let day = ProtomapsBasemapTheme.day
        let country = try fill(day, cls: "motorway", z: 7)
        XCTAssertFalse(country.isOpaque)
        XCTAssertEqual(country.resolved(atZoom: 6.9).w, 0.6, accuracy: 1e-6)
        XCTAssertEqual(country.resolved(atZoom: 7), day.layers.roads.motorway.streets, "asphalt at once")
        let street = try fill(day, cls: "motorway", z: 8)
        XCTAssertTrue(street.isOpaque)
        XCTAssertEqual(street.resolved(atZoom: 8), day.layers.roads.motorway.streets)

        // A road with no stop in the country view is opaque there too, so
        // the tiles are prepared again for it.
        let lifted = day.layers { $0.roads.motorway = [0.5, 0.5, 0.5, 1] }
        XCTAssertTrue(try fill(lifted, cls: "motorway", z: 7).isOpaque)
        XCTAssertNotEqual(ProtomapsBasemapDefaultMapStyle(theme: lifted).palette.layoutFingerprint,
                          ProtomapsBasemapDefaultMapStyle(theme: day).palette.layoutFingerprint,
                          "opacity decides how the tiles are drawn, so it is part of the cache identity")
    }

    func testRoadMarkingsShowWhereverTheTileStatesThem() {
        let paint = ProtomapsBasemapDefaultMapStyle.roadMarkingZoomFade
        for zoom in [12.0, 13.0, 14.9, 15.0, 16.0] {
            XCTAssertEqual(paint.alpha(atZoom: zoom), 1, "z\(zoom)")
        }
    }

    func testClassFadeComesInOverTheZoomLevelAfterItsStart() {
        // A casing comes in over the one zoom level after its start, smooth.
        let motorway = ProtomapsBasemapDefaultMapStyle.classZoomFade(startZoom: 5)
        XCTAssertEqual(motorway, .fadeIn(from: 5, to: 6))
        XCTAssertEqual(motorway.alpha(atZoom: 4.9), 0)
        XCTAssertEqual(motorway.alpha(atZoom: 5.0), 0)
        XCTAssertEqual(motorway.alpha(atZoom: 5.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(motorway.alpha(atZoom: 6.0), 1)
        XCTAssertEqual(motorway.alpha(atZoom: 9.0), 1)
        XCTAssertEqual(ProtomapsBasemapDefaultMapStyle.classZoomFade(startZoom: 7).alpha(atZoom: 7.25),
                       motorway.alpha(atZoom: 5.25))
    }
}
