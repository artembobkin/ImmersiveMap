// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ImmersiveMapBakedText
import XCTest

/// The .imstyle file read as every engine reads it: the core's example file
/// to the core's settings, the settings built from them, the two files the
/// engine ships, and the files refused.
final class StyleFileTests: XCTestCase {
    // MARK: The core's files

    /// The example of ImmersiveMapCore's `crates/map-style-file`, which every
    /// port reads to the same settings.
    func testTheCoresExampleReadsToItsSettings() throws {
        let contents = try StyleFileDecoder(schema: StyleFileSchema.shared()).decode(Self.fixture("example.imstyle"))
        XCTAssertEqual(contents.engineVersion, "0.5.0")
        let expected = try JSONSerialization.jsonObject(with: Data(Self.fixture("example.json")))
        XCTAssertEqual(StyleFileValue.object(contents.settings), StyleFileValue(json: expected))
    }

    /// The example is the day with a few settings of its own, and each of
    /// them reaches the engine's settings.
    func testTheExampleBuildsItsSettings() throws {
        let file = try ImmersiveMapStyleFile(data: Data(Self.fixture("example.imstyle")))
        let settings = try ImmersiveMapSettings(styleFile: file)

        XCTAssertEqual(settings.scene.fog.skyColor, [0.2, 0.3, 0.9])
        XCTAssertEqual(settings.scene.fog.horizonColor, ImmersiveMapSettings.day.scene.fog.horizonColor)
        XCTAssertEqual(settings.scene.groundFog.color, [0.8, 0.85, 0.9])
        XCTAssertEqual(settings.tiles.groundRelief.exaggeration, 1.5)
        XCTAssertEqual(settings.tiles.network.tileSource, .archive(URL(string: "https://example.com/planet.pmtiles")!))
        XCTAssertNil(settings.camera.maximumAbsoluteBearing)
        let bounds = try XCTUnwrap(settings.camera.bounds)
        XCTAssertEqual(bounds.southWest, GeoCoordinate(latitude: 55.57, longitude: 37.36))
        XCTAssertEqual(bounds.northEast, GeoCoordinate(latitude: 55.92, longitude: 37.86))
        XCTAssertEqual(settings.pins.size, .px128)
        guard case .paths(let paths) = settings.pins.shape.outline else {
            return XCTFail("The pin's shape is the file's path")
        }
        XCTAssertEqual(paths.first?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(settings.pins.shape.anchor, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(settings.pins.shape.pictureArea, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(settings.attribution.position, .topLeading)
        XCTAssertNil(settings.modelArchive.archiveURL)
        XCTAssertNil(settings.modelArchive.tileURLTemplate)
        XCTAssertEqual(settings.scene.modelLighting,
                       ImmersiveMapSettings.ModelLightingSettings(
                           darkness: 0.4,
                           nightTint: [0.25, 0.25, 0.5],
                           lights: [ImmersiveMapSettings.ModelLight(on: 0.25, off: 0.75, color: nil, brightness: 0.5),
                                    ImmersiveMapSettings.ModelLight(on: 0.5, off: nil, color: [1, 0.5, 0.25], brightness: 1)],
                           glassReflection: 1))
    }

    // MARK: The files the engine ships

    /// The day and the night are files like any other: each holds every
    /// setting and loads, and they are two maps.
    func testTheDayAndTheNightAreWholeAndLoad() throws {
        let day = try ImmersiveMapStyleFile.day.settings()
        let night = try ImmersiveMapStyleFile.night.settings()
        XCTAssertNotEqual(day, night)
        XCTAssertTrue(day.postProcessing.fxaaEnabled)
        XCTAssertTrue(night.postProcessing.fxaaEnabled)
        XCTAssertEqual(try ImmersiveMapSettings(styleFile: .day), day)
        XCTAssertEqual(ImmersiveMapStyleFile.day.engineVersion.isEmpty, false)
        XCTAssertEqual(ImmersiveMapStyleFile.night.engineVersion.isEmpty, false)
    }

    /// The day in the engine's resources is the core's day, every setting
    /// of it, and the engine reads every one into its settings.
    func testTheDayIsTheCoresDayAndIsReadWhole() throws {
        let schema = try StyleFileSchema.shared()
        for name in ["day", "night"] {
            let url = try XCTUnwrap(ImmersiveMapResourceBundle.bundle().url(forResource: name, withExtension: "imstyle"))
            let contents = try StyleFileDecoder(schema: schema).decode([UInt8](Data(contentsOf: url)))
            if name == "day" {
                XCTAssertEqual(contents.settings, try Self.day())
            }
            let built = StyleFileSettingsBuilder(schema: schema, glyphs: [], assets: [:]).build(contents.settings)
            XCTAssertNotNil(built.settings, name)
            XCTAssertEqual(built.problems, [], name)
            XCTAssertEqual(built.unread, [], "\(name): settings of the file the engine does not read")
        }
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

    /// A file of the layout before this one is refused, not half read.
    func testAnEarlierLayoutIsRefused() {
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(StyleFileDecoder.magic + [0x08, 0x02]))) { error in
            XCTAssertEqual((error as? ImmersiveMapStyleFileError)?.reason, .unsupportedFormatVersion(2))
        }
    }

    func testALaterLayoutIsRefused() {
        // format_version = 4
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(StyleFileDecoder.magic + [0x08, 0x04]))) { error in
            XCTAssertEqual((error as? ImmersiveMapStyleFileError)?.reason, .unsupportedFormatVersion(4))
        }
    }

    /// A file holds every setting: one that holds a single group is
    /// refused whole, each setting it leaves out named by its path, and a
    /// value out of its range beside them.
    func testAFileThatIsNotWholeIsRefusedWithItsPaths() {
        // renderLoop.interactionFramesPerSecond = -1
        let renderLoop: [UInt8] = [0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF0, 0xBF]
        let settings: [UInt8] = [0x0A, UInt8(renderLoop.count)] + renderLoop
        let file = StyleFileDecoder.magic + [0x08, 0x03, 0x1A, UInt8(settings.count)] + settings
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Data(file))) { error in
            let error = error as? ImmersiveMapStyleFileError
            XCTAssertEqual(error?.reason, .invalidValues)
            let problems = error?.problems ?? []
            XCTAssertTrue(problems.contains(ImmersiveMapStyleFileProblem(path: "renderLoop.interactionFramesPerSecond",
                                                                         message: "-1 is out of its range: at least 0")))
            XCTAssertTrue(problems.contains(ImmersiveMapStyleFileProblem(path: "camera",
                                                                         message: "missing: a file holds every setting")))
            XCTAssertTrue(problems.contains(ImmersiveMapStyleFileProblem(path: "renderLoop.forceContinuousRendering",
                                                                         message: "missing: a file holds every setting")))
        }
    }

    // MARK: The settings built

    /// The engine has no value to put in a missing setting's place: the
    /// settings are not built, and the setting is named.
    func testSettingsAreNotBuiltOfAFileWithASettingLeftOut() throws {
        var values = try Self.day()
        Self.remove("scene.fog.skyColor", from: &values)
        let built = try Self.build(values)
        XCTAssertNil(built.settings)
        XCTAssertEqual(built.problems, [ImmersiveMapStyleFileProblem(path: "scene.fog.skyColor",
                                                                     message: "missing: a file holds every setting")])
    }

    /// The tile source is the schema's three values, the engine's one: the
    /// address with its deepest zoom, or the archive that takes its place.
    func testTheTileSourceFollowsTheAddressAndTheArchive() throws {
        var values = try Self.day()
        Self.set("tiles.network.tileURLTemplate", .string("https://tiles.example.com/{z}/{x}/{y}.mvt"), in: &values)
        Self.set("tiles.network.tileURLMaximumZoom", .number(14), in: &values)
        let address = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(address.tiles.network.tileSource,
                       .tileURLTemplate("https://tiles.example.com/{z}/{x}/{y}.mvt", maximumZoom: 14))

        Self.set("tiles.network.tileArchiveURL", .string("https://example.com/a.pmtiles"), in: &values)
        let archived = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(archived.tiles.network.tileSource, .archive(URL(string: "https://example.com/a.pmtiles")!))
    }

    /// The models' two sources are the file's, as written.
    func testTheModelSourcesAreTheFilesOwn() throws {
        var values = try Self.day()
        Self.set("modelArchive.tileURLTemplate", .string("https://tiles.example.com/models/{z}/{x}/{y}.tile"), in: &values)
        let address = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(address.modelArchive.tileURLTemplate, "https://tiles.example.com/models/{z}/{x}/{y}.tile")
        XCTAssertNil(address.modelArchive.archiveURL)

        Self.set("modelArchive.archiveURL", .string("https://example.com/models.pmtiles"), in: &values)
        let archived = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(archived.modelArchive.archiveURL, URL(string: "https://example.com/models.pmtiles"))
    }

    /// A file that differs from another in colours alone is the same map
    /// recoloured: it applies to an open map.
    func testARecolouringFileAppliesToAnOpenMap() throws {
        var values = try Self.day()
        Self.set("mapStyle.theme.layers.water", .array([.number(0.1), .number(0.2), .number(0.3), .number(1)]), in: &values)
        let recoloured = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(recoloured.mapStyle.basemapTheme?.layers.water, [0.1, 0.2, 0.3, 1])
        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: recoloured).actions, [.liveApply])
    }

    /// A curve of the file reaches the settings with its stops and the way
    /// it runs between them, a number's and a colour's alike.
    func testACurveReachesTheSettingsWithItsInterpolation() throws {
        var values = try Self.day()
        Self.set("mapStyle.theme.labels.city.fillColor",
                 .object(["0": .array([.number(0), .number(0), .number(0)]),
                          "5": .array([.number(1), .number(1), .number(1)]),
                          "interpolation": .string("step")]),
                 in: &values)
        Self.set("scene.groundFog.maximumOpacity",
                 .object(["10": .number(0), "14": .number(1), "interpolation": .string("linear")]),
                 in: &values)
        let settings = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertEqual(settings.mapStyle.basemapTheme?.labels.city.fillColor,
                       .init([0: [0, 0, 0], 5: [1, 1, 1]], interpolation: .step))
        XCTAssertEqual(settings.scene.groundFog.maximumOpacity, .init([10: 0, 14: 1], interpolation: .linear))

        Self.set("scene.groundFog.maximumOpacity", .object(["10": .number(0), "interpolation": .string("bouncy")]), in: &values)
        XCTAssertEqual(try Self.build(values).problems.map(\.path), ["scene.groundFog.maximumOpacity"])
    }

    /// The baked glyphs live in a product of their own: a file that names
    /// them is read only with them in hand.
    func testTheBakedGlyphsAreTakenOnlyFromTheApp() throws {
        var values = try Self.day()
        Self.set("labels.glyphs", .string("baked"), in: &values)
        let refused = try Self.build(values)
        XCTAssertNil(refused.settings)
        XCTAssertEqual(refused.problems.map(\.path), ["labels.glyphs"])
        let built = try Self.build(values, glyphs: [.baked])
        XCTAssertEqual(built.problems, [])
        XCTAssertEqual(built.settings?.labels.glyphs, .baked)
    }

    /// The names are shown in the language the file states, and in the
    /// language of the person using the map where it states none, as the
    /// day's file does.
    func testTheLanguageIsTheFilesOrTheSystems() throws {
        var values = try Self.day()
        XCTAssertEqual(ImmersiveMapSettings.day.labels.language, .system)
        Self.set("labels.language", .object(["code": .string("de")]), in: &values)
        XCTAssertEqual(try Self.build(values).settings!.labels.language, ImmersiveMapSettings.LabelLanguage("de"))
    }

    /// The buildings paint over the road names from the file's zoom, or
    /// never where the file states none.
    func testTheRoadNamesHideBehindBuildingsFromTheFilesZoomOrNever() throws {
        var values = try Self.day()
        Self.set("labels.road.hidesBehindBuildingsFromZoom", .number(15), in: &values)
        XCTAssertEqual(try Self.build(values).settings!.labels.road.hidesBehindBuildingsFromZoom, 15)
        Self.set("labels.road.hidesBehindBuildingsFromZoom", .null, in: &values)
        let never = try XCTUnwrap(try Self.build(values).settings)
        XCTAssertNil(never.labels.road.hidesBehindBuildingsFromZoom)
    }

    /// The camera's padding is the file's.
    func testTheCameraPaddingIsTheFiles() throws {
        var values = try Self.day()
        Self.set("camera.padding", .object(["top": .number(1), "left": .number(2), "bottom": .number(3), "right": .number(4)]),
                 in: &values)
        XCTAssertEqual(try Self.build(values).settings!.camera.padding,
                       ImmersiveMapCameraPadding(top: 1, left: 2, bottom: 3, right: 4))
    }

    func testAWholeNumberSettingTakesTheNearestWholeNumber() throws {
        var values = try Self.day()
        Self.set("renderLoop.interactionFramesPerSecond", .number(29.6), in: &values)
        XCTAssertEqual(try Self.build(values).settings!.renderLoop.interactionFramesPerSecond, 30)
    }

    // MARK: Support

    /// The settings of the core's day in the engines' shared shape
    /// (`Fixtures/day.json`), for a test to change one of and build.
    static func day() throws -> [String: StyleFileValue] {
        let json = try JSONSerialization.jsonObject(with: Data(fixture("day.json")))
        guard case .object(let values)? = StyleFileValue(json: json) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return values
    }

    static func build(_ values: [String: StyleFileValue],
                      glyphs: [ImmersiveMapTextGlyphs] = []) throws -> StyleFileSettingsBuilder.Result {
        StyleFileSettingsBuilder(schema: try StyleFileSchema.shared(), glyphs: glyphs, assets: [:]).build(values)
    }

    /// Sets the value at a dotted path of groups.
    static func set(_ path: String, _ value: StyleFileValue?, in values: inout [String: StyleFileValue]) {
        let keys = path.split(separator: ".").map(String.init)
        func change(_ object: [String: StyleFileValue], _ keys: ArraySlice<String>) -> [String: StyleFileValue] {
            var object = object
            guard let key = keys.first else { return object }
            if keys.count == 1 {
                object[key] = value
            } else {
                object[key] = .object(change(object[key]?.object ?? [:], keys.dropFirst()))
            }
            return object
        }
        values = change(values, keys[...])
    }

    static func remove(_ path: String, from values: inout [String: StyleFileValue]) {
        set(path, nil, in: &values)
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
    /// A value of `JSONSerialization`, as the core's example settings are written.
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
