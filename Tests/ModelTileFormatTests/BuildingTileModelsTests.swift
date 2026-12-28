// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ModelTileFormat
import ModelTileFormatTestSupport
import XCTest

/// The models a building tile carries are read as ImmersiveMapCore writes
/// them (`model_tile::building_tile`): the field 16 of the vector tile's
/// message, a model tile of version 7 whole.
final class BuildingTileModelsTests: XCTestCase {
    /// A vector tile of one layer, the field 3, and a field no reader knows.
    private let buildings = Data([0x1A, 0x03, 0x61, 0x62, 0x63, 0x28, 0xAC, 0x02])

    /// The core's `with_models`: the field's key, the length and the bytes.
    private func tile(with models: Data) -> Data {
        var length = models.count
        var prefix: [UInt8] = [0x82, 0x01]
        while length >= 0x80 {
            prefix.append(UInt8(length & 0x7F) | 0x80)
            length >>= 7
        }
        prefix.append(UInt8(length))
        return buildings + Data(prefix) + models
    }

    func testATileWithNoModelsHasNone() throws {
        XCTAssertNil(try BuildingTileModels.models(of: buildings))
        XCTAssertNil(try BuildingTileModels.models(of: Data()))
        XCTAssertNil(try BuildingTileModels.models(of: tile(with: Data())))
    }

    func testTheModelsAreTheFieldsBytes() throws {
        let whole = tile(with: CompactModelTileFixture.tile)
        let models = try XCTUnwrap(BuildingTileModels.models(of: whole))
        XCTAssertEqual(models, CompactModelTileFixture.tile)
        XCTAssertEqual(try CompactModelTile(decoding: models).models.map(\.id), ["west", "east"])
        // A slice of other data reads the same.
        let inside = (Data([9, 9]) + whole).dropFirst(2)
        XCTAssertEqual(try BuildingTileModels.models(of: inside), CompactModelTileFixture.tile)
        // The last field said is the one read.
        XCTAssertEqual(try BuildingTileModels.models(of: whole + Data([0x82, 0x01, 0x01, 0x07])), Data([0x07]))
    }

    func testNoBytesMakeItReadPastThem() {
        let whole = tile(with: CompactModelTileFixture.tile)
        for length in 0..<whole.count {
            XCTAssertNil(try? BuildingTileModels.models(of: whole.prefix(length)) ?? nil, "cut to \(length)")
        }
        XCTAssertThrowsError(try BuildingTileModels.models(of: Data([0x83, 0x01])), "a group is no field of a vector tile")
        XCTAssertThrowsError(try BuildingTileModels.models(of: Data([0x80, 0x01, 0x05])), "the models are bytes, not a number")
    }
}
