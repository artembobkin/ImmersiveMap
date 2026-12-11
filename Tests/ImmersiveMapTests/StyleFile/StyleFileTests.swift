// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ImmersiveMapBakedText
import XCTest

/// The .imstyle file read as every engine reads it: the core's example file
/// to the core's patch, the patch laid over the settings, and the files
/// refused.
final class StyleFileTests: XCTestCase {
    // MARK: The core's example

    /// The example of ImmersiveMapCore's `crates/map-style-file`, which every
    /// port reads to the same patch.
    func testTheCoresExampleReadsToItsPatch() throws {
        let contents = try StyleFileDecoder(schema: StyleFileSchema.shared()).decode(Self.fixture("example.imstyle"))
        XCTAssertEqual(contents.engineVersion, "0.5.0")
        let expected = try JSONSerialization.jsonObject(with: Data(Self.fixture("example.json")))
        XCTAssertEqual(StyleFileValue.object(contents.patch), StyleFileValue(json: expected))
    }

    func testTheExampleLaysItsSettingsOverTheDefaults() throws {
        let file = try ImmersiveMapStyleFile(data: Data(Self.fixture("example.imstyle")))
        let settings = ImmersiveMapSettings(styleFile: file)

        XCTAssertEqual(settings.scene.fog.skyColor, SIMD3<Float>(0.2, 0.3, 0.9))
        XCTAssertEqual(settings.scene.fog.horizonColor, ImmersiveMapSettings.default.scene.fog.horizonColor,
                       "A setting the file does not hold keeps its value")
        XCTAssertEqual(settings.scene.groundFog.color, SIMD3<Float>(0.8, 0.85, 0.9))
        XCTAssertEqual(settings.scene.groundFog.maximumOpacity, [8: 0, 10: 0.7])
        XCTAssertEqual(settings.scene.shadows.strength, [14: 0, 15.5: 0.4])
        XCTAssertEqual(settings.tiles.groundRelief.exaggeration, 1.5)
        XCTAssertEqual(settings.tiles.network.tileSource, .archive(URL(string: "https://example.com/planet.pmtiles")!))
        XCTAssertNil(settings.camera.maximumAbsoluteBearing)
        let bounds = try XCTUnwrap(settings.camera.bounds, "Bounds the defaults have none of are taken whole")
        XCTAssertEqual(bounds.southWest, GeoCoordinate(latitude: 55.57, longitude: 37.36))
        XCTAssertEqual(bounds.northEast, GeoCoordinate(latitude: 55.92, longitude: 37.86))
        XCTAssertEqual(bounds.pullZoomRange, 1...2)
        XCTAssertEqual(bounds.pullCurve, .easeInOut)
        XCTAssertEqual(bounds.edgeBehavior, .elastic(maximumStretch: 120, pullHalfLife: 0.25, pullProgression: 2))
        XCTAssertEqual(settings.pins.size, .px128)
        guard case .paths(let paths) = settings.pins.shape.outline else {
            return XCTFail("The pin's shape is the file's path")
        }
        XCTAssertEqual(paths.first?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(settings.pins.shape.anchor, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(settings.pins.shape.pictureArea, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(settings.attribution.position, .topLeading)
        XCTAssertNil(settings.modelArchive.archiveURL)
    }

    // MARK: Files refused

    func testBytesThatAreNotAStyleFileAreRefused() {
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data("{}".utf8))) { error in
            XCTAssertEqual((error as? ImmersiveMapStyleFileError)?.reason, .notAStyleFile)
        }
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(StyleFileDecoder.magic + [0x1A, 0x05, 0x0A]))) { error in
            guard case .damaged? = (error as? ImmersiveMapStyleFileError)?.reason else {
                return XCTFail("A length past the end is damage, not \(error)")
            }
        }
    }

    func testALaterLayoutIsRefused() {
        // format_version = 2
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(StyleFileDecoder.magic + [0x08, 0x02]))) { error in
            XCTAssertEqual((error as? ImmersiveMapStyleFileError)?.reason, .unsupportedFormatVersion(2))
        }
    }

    /// A value out of its range is found by its path and refuses the file
    /// whole.
    func testAValueOutOfItsRangeIsRefusedWithItsPath() {
        // renderLoop.interactionFramesPerSecond = -1
        let renderLoop: [UInt8] = [0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF0, 0xBF]
        let settings: [UInt8] = [0x0A, UInt8(renderLoop.count)] + renderLoop
        let file = StyleFileDecoder.magic + [0x08, 0x01, 0x1A, UInt8(settings.count)] + settings
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(file))) { error in
            let error = error as? ImmersiveMapStyleFileError
            XCTAssertEqual(error?.reason, .invalidValues)
            XCTAssertEqual(error?.problems, [ImmersiveMapStyleFileProblem(path: "renderLoop.interactionFramesPerSecond",
                                                                          message: "-1 is out of its range: at least 0")])
        }
    }

    // MARK: The merge

    /// A group the settings have none of is taken only whole, as every
    /// engine merges it.
    func testAGroupTheSettingsHaveNoneOfMustBeWhole() throws {
        let (problems, _) = try Self.apply(["camera": .object(["globeBearingLimit": .object(["unlockZoom": .number(4)])])])
        XCTAssertEqual(problems, [ImmersiveMapStyleFileProblem(path: "camera.globeBearingLimit.minimumAbsoluteBearing",
                                                               message: "missing: it is written whole")])
    }

    /// A pin of another kind than the settings' is taken only whole: its
    /// paths alone say nothing of where it stands.
    func testAShapeOfAnotherKindMustBeWhole() throws {
        let (problems, _) = try Self.apply(["pins": .object(["shape": .object([
            "kind": .string("paths"), "paths": .array([.string("M0 0H1V1H0Z")]),
        ])])])
        XCTAssertEqual(problems.map(\.path), ["pins.shape.anchor", "pins.shape.pictureArea"])
    }

    /// A union of the kind the settings have is merged, another kind is
    /// taken whole.
    func testAUnionMergesIntoItsOwnKindOnly() throws {
        var base = ImmersiveMapSettings.default
        base.camera.bounds = .init(southWest: GeoCoordinate(latitude: 1, longitude: 2),
                                   northEast: GeoCoordinate(latitude: 3, longitude: 4),
                                   edgeBehavior: .elastic(maximumStretch: 50, pullHalfLife: 0.5, pullProgression: 3))
        let stretch: [String: StyleFileValue] = ["camera": .object(["bounds": .object([
            "edgeBehavior": .object(["kind": .string("elastic"), "maximumStretch": .number(80)]),
        ])])]
        let (problems, settings) = try Self.apply(stretch, over: base)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(settings.camera.bounds?.edgeBehavior, .elastic(maximumStretch: 80, pullHalfLife: 0.5, pullProgression: 3))

        base.camera.bounds?.edgeBehavior = .hard
        let (refused, _) = try Self.apply(stretch, over: base)
        XCTAssertEqual(refused.map(\.path), ["camera.bounds.edgeBehavior.pullHalfLife", "camera.bounds.edgeBehavior.pullProgression"])
    }

    /// The tile source is the schema's three values, laid over the one the
    /// engine holds.
    func testTheTileSourceFollowsTheAddressAndTheArchive() throws {
        let (_, address) = try Self.apply(["tiles": .object(["network": .object([
            "tileURLTemplate": .string("https://tiles.example.com/{z}/{x}/{y}.mvt"),
            "tileURLMaximumZoom": .number(14),
        ])])])
        XCTAssertEqual(address.tiles.network.tileSource,
                       .tileURLTemplate("https://tiles.example.com/{z}/{x}/{y}.mvt", maximumZoom: 14))
        var archived = ImmersiveMapSettings.default
        archived.tiles.network.tileArchiveURL = URL(string: "https://example.com/a.pmtiles")
        let (_, back) = try Self.apply(["tiles": .object(["network": .object(["tileArchiveURL": .null])])], over: archived)
        XCTAssertEqual(back.tiles.network.tileSource, .hosted, "No archive is the address again, the hosted one")
    }

    /// The theme of the built-in style is laid over the settings' theme, so
    /// a file that changes colours is the same map recoloured.
    func testARecolouringFileAppliesToAnOpenMap() throws {
        let (problems, recoloured) = try Self.apply(["mapStyle": .object(["theme": .object(["layers": .object([
            "water": .array([.number(0.1), .number(0.2), .number(0.3), .number(1)]),
        ])])])])
        XCTAssertEqual(problems, [])
        XCTAssertEqual(recoloured.mapStyle.basemapTheme?.layers.water, SIMD4<Float>(0.1, 0.2, 0.3, 1))
        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: .default, to: recoloured).actions, [.liveApply])
    }

    /// The baked glyphs live in a product of their own: a file that names
    /// them is read only with them in hand.
    func testTheBakedGlyphsAreTakenOnlyFromTheApp() throws {
        let baked: [String: StyleFileValue] = ["labels": .object(["glyphs": .string("baked")])]
        let (refused, _) = try Self.apply(baked)
        XCTAssertEqual(refused.map(\.path), ["labels.glyphs"])
        let (problems, settings) = try Self.apply(baked, glyphs: [.baked])
        XCTAssertEqual(problems, [])
        XCTAssertEqual(settings.labels.glyphs, .baked)
    }

    func testAWholeNumberSettingTakesTheNearestWholeNumber() throws {
        let (_, settings) = try Self.apply(["renderLoop": .object(["interactionFramesPerSecond": .number(29.6)])])
        XCTAssertEqual(settings.renderLoop.interactionFramesPerSecond, 30)
    }

    // MARK: Support

    static func apply(_ patch: [String: StyleFileValue],
                      over settings: ImmersiveMapSettings = .default,
                      glyphs: [ImmersiveMapTextGlyphs] = []) throws -> ([ImmersiveMapStyleFileProblem], ImmersiveMapSettings) {
        var applied = settings
        let problems = StyleFileSettingsPatch(schema: try StyleFileSchema.shared(), glyphs: glyphs).apply(patch, to: &applied)
        return (problems, applied)
    }

    static func fixture(_ name: String) throws -> [UInt8] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(name)
        return try [UInt8](Data(contentsOf: url))
    }
}

extension StyleFileValue {
    /// A value of `JSONSerialization`, as the core's example patch is written.
    init?(json: Any) {
        switch json {
        case is NSNull:
            self = .null
        case let number as NSNumber:
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            let items = array.compactMap(StyleFileValue.init(json:))
            guard items.count == array.count else { return nil }
            self = .array(items)
        case let object as [String: Any]:
            var out: [String: StyleFileValue] = [:]
            for (key, value) in object {
                guard let item = StyleFileValue(json: value) else { return nil }
                out[key] = item
            }
            self = .object(out)
        default:
            return nil
        }
    }
}
