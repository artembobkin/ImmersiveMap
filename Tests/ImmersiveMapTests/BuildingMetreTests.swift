// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// A metre of a building: as long as a metre of the ground under it, and
/// the same for the matrix that raises the packed heights and for the value
/// the shader and the labels read them back by.
final class BuildingMetreTests: XCTestCase {
    private static let renderMapSize = 1000.0

    private func tile(latitudeDegrees: Double, z: Int) -> Tile {
        let y = ImmersiveMapProjection.worldMercator(latitude: latitudeDegrees * .pi / 180, longitude: 0).y
        return Tile(x: 0, y: Int(y * Double(1 << z)), z: z)
    }

    func testAMetreOfABuildingIsAMetreOfTheGroundUnderIt() {
        for latitude in [-54.8, 0, 13.75, 48.86, 55.75, 69.6] {
            for z in [11, 13, 14, 15, 16] {
                let ground = ImmersiveMapProjection.worldUnitsPerMeter(latitudeRadians: latitude * .pi / 180,
                                                                       renderMapSize: Self.renderMapSize)
                let building = BuildingLook.worldUnitsPerMetre(tile: tile(latitudeDegrees: latitude, z: z),
                                                               renderMapSize: Self.renderMapSize)
                // Within the height of a tile, whose centre speaks for all of it.
                XCTAssertEqual(Double(building) / ground, 1, accuracy: 0.005, "latitude \(latitude), zoom \(z)")
            }
        }
    }

    /// From the parser's packed height through the matrix the walls and the
    /// casters draw by, and back by the metre the shader divides by.
    func testAPackedHeightComesBackInItsMetres() throws {
        let style = ExtrusionStyle(key: 40,
                                   color: .transparent,
                                   heightScale: BuildingLook.extrusionUnitsPerMetre,
                                   anchorZoom: 16)
        for latitude in [-54.8, 0, 13.75, 55.75, 69.6] {
            for z in [13, 14, 15, 16] {
                let tile = tile(latitudeDegrees: latitude, z: z)
                let packed = try XCTUnwrap(BuildingFeatureReader().extrusionHeights(
                    building: ImmersiveMapBuildingExtrusion(heightMetres: 90), tileZoom: z, style: style)).top
                let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                                 y: tile.y,
                                                                                 z: tile.z,
                                                                                 worldWrap: 0,
                                                                                 flatRenderPan: .zero,
                                                                                 renderMapSize: Self.renderMapSize)
                let metre = BuildingLook.worldUnitsPerMetre(tile: tile, renderMapSize: Self.renderMapSize)
                for rise in [Float(1), 0.5] {
                    let matrix = BuildingExtrusionDrawer.modelMatrix(tile: tile, originAndSize: originAndSize, heightScale: rise)
                    let top = matrix * SIMD4<Float>(0, 0, packed, 1)
                    XCTAssertEqual(top.z / metre, 90 * rise, accuracy: 0.01, "latitude \(latitude), zoom \(z)")
                }
            }
        }
    }
}
