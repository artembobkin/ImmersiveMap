// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The engine's defaults are the standard's: the default of every setting
/// as ImmersiveMapCore states it (`crates/map-style-file/defaults`), laid
/// over `ImmersiveMapSettings.default`, changes nothing. So a style file,
/// which holds only what differs from the defaults, draws the same map in
/// every engine. A default is changed in the core first, then here.
final class StyleFileDefaultsTests: XCTestCase {
    func testTheEnginesDefaultsAreTheStandards() throws {
        let schema = try StyleFileSchema.shared()
        let json = try JSONSerialization.jsonObject(with: Data(StyleFileTests.fixture("defaults.json")))
        guard case .object(let defaults)? = StyleFileValue(json: json) else {
            return XCTFail("The defaults are a group")
        }
        let patch = StyleFileSettingsPatch(schema: schema, glyphs: [])

        var whole = ImmersiveMapSettings.default
        XCTAssertEqual(patch.apply(defaults, to: &whole), [])
        guard whole != .default else { return }

        // Name the groups that part, one top-level group at a time.
        var parted: [String] = []
        for (key, value) in defaults {
            var applied = ImmersiveMapSettings.default
            _ = patch.apply([key: value], to: &applied)
            if applied != .default {
                parted.append(key)
            }
        }
        XCTFail("The engine's defaults part from the standard's in: \(parted.sorted().joined(separator: ", "))")
    }
}
