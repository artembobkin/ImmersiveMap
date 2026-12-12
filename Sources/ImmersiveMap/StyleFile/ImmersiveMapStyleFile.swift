// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// An .imstyle file: every setting of the map in one file, the same file
/// for every ImmersiveMap engine. The file is the one source of how the map
/// is drawn: the engine holds no setting of its own, so a map is always
/// made from a file. The engine ships two, the day and the night
/// (`ImmersiveMapStyleFile.day`, `.night`), and any other look is a file
/// made in the studio (immersivemap.dev/studio/):
///
/// ```swift
/// ImmersiveMapView(styleFile: .night)
///
/// let style = try ImmersiveMapStyleFile(contentsOf: url)
/// ImmersiveMapView(styleFile: style)
/// ```
///
/// A file holds every setting, and one that leaves a setting out is
/// refused. The modifiers of `ImmersiveMapView` change the file's values
/// from the app's code, and a modifier's value is the one the map draws by.
///
/// The file's layout is protobuf by the schema of ImmersiveMapCore
/// (`crates/map-style-file`), which every engine reads a file by, so a file
/// means the same map to each. Reading checks every value against its
/// range, so a file that holds one out of it is refused whole, with every
/// problem by its path.
///
/// Changing the file on an open map applies it as any change of settings:
/// a file that differs from the one before only in colours draws from the
/// tiles already prepared.
public struct ImmersiveMapStyleFile: Equatable, Sendable {
    /// The engine that wrote the file (`"0.5.0"`), for the record: it does
    /// not change how the file is read.
    public let engineVersion: String

    /// The file's settings, or why there are none: a file the engine ships
    /// whose resource could not be read. A file an app reads itself always
    /// has them, since reading throws otherwise.
    let contents: Result<ImmersiveMapSettings, ImmersiveMapStyleFileError>

    /// Reads a style file from its bytes. A file that carries data its
    /// settings name (an overview archive of its own) has that data
    /// written to the app's caches, where the map reads it from.
    ///
    /// - Parameters:
    ///   - data: The file: the four bytes `IMST`, then the settings.
    ///   - glyphs: The glyph sources of the app's own the file may name,
    ///     beyond the system's fonts, which every map has. A file that asks
    ///     for the baked glyphs (`labels.glyphs = baked`) is read only with
    ///     `.baked` here, since they live in the `ImmersiveMapBakedText`
    ///     product an app links when it wants them.
    /// - Throws: `ImmersiveMapStyleFileError` for bytes that are not a style
    ///   file, one of a later layout, a setting left out, a value out of
    ///   its range, or a value this engine cannot take (a pin's path that
    ///   does not parse, a glyph source the app did not hand over), each
    ///   problem with its path.
    public init(data: Data, glyphs: [ImmersiveMapTextGlyphs] = []) throws {
        let schema: StyleFileSchema
        do {
            schema = try StyleFileSchema.shared()
        } catch {
            throw ImmersiveMapStyleFileError(reason: .schemaUnavailable(String(describing: error)))
        }
        let contents = try StyleFileDecoder(schema: schema).decode([UInt8](data))
        let assets: [String: URL]
        do {
            assets = try contents.assets.mapValues { try StyleFileAssetStore.store($0.data) }
        } catch {
            throw ImmersiveMapStyleFileError(reason: .assetNotStored(String(describing: error)))
        }
        let built = StyleFileSettingsBuilder(schema: schema, glyphs: glyphs, assets: assets).build(contents.settings)
        guard let settings = built.settings else {
            throw ImmersiveMapStyleFileError(reason: .invalidValues, problems: built.problems)
        }
        engineVersion = contents.engineVersion
        self.contents = .success(settings)
    }

    /// Reads a style file from a file on disk.
    ///
    /// - Parameters:
    ///   - url: A file URL of the .imstyle file.
    ///   - glyphs: See `init(data:glyphs:)`.
    public init(contentsOf url: URL, glyphs: [ImmersiveMapTextGlyphs] = []) throws {
        try self.init(data: Data(contentsOf: url), glyphs: glyphs)
    }

    /// The map of a day, the look the engine ships: the same file in every
    /// engine (ImmersiveMapCore's `presets/day.imstyle`).
    ///
    ///     ImmersiveMapView(styleFile: .day)
    ///
    /// For a day of your own, change the settings with the modifiers, or
    /// make the file in the studio.
    public static let day = ImmersiveMapStyleFile(shipped: "day")

    /// The map of a night, the other look the engine ships: the dark map
    /// (the land a deep blue-grey, the water a navy, the labels a light
    /// grey) under a navy sky, the globe kept in the day's colours under
    /// its own sun. A style file like any other, the same one in every
    /// engine (ImmersiveMapCore's `presets/night.imstyle`). It differs from
    /// the day in colours alone, so changing one for the other on an open
    /// map draws from the tiles already prepared:
    ///
    ///     ImmersiveMapView(styleFile: isNight ? .night : .day)
    public static let night = ImmersiveMapStyleFile(shipped: "night")

    /// A file of the engine's resources. Without the engine's bundle, or
    /// with a file in it that does not read, there are no settings, and
    /// the map view says so in the map's place (`RendererUnavailableView`).
    private init(shipped name: String) {
        do {
            guard let url = try ImmersiveMapResourceBundle.bundle().url(forResource: name, withExtension: "imstyle") else {
                throw ImmersiveMapStyleFileError(reason: .resourceUnavailable("\(name).imstyle is not in the engine's resources"))
            }
            self = try ImmersiveMapStyleFile(contentsOf: url)
        } catch let error as ImmersiveMapStyleFileError {
            engineVersion = ""
            contents = .failure(error)
        } catch {
            engineVersion = ""
            contents = .failure(ImmersiveMapStyleFileError(reason: .resourceUnavailable(String(describing: error))))
        }
    }

    /// The file's settings, every one the map draws by.
    ///
    /// - Throws: `ImmersiveMapStyleFileError` for a file the engine ships
    ///   whose resource could not be read.
    public func settings() throws -> ImmersiveMapSettings {
        try contents.get()
    }
}

/// Why a style file could not be read.
public struct ImmersiveMapStyleFileError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Reason: Equatable, Sendable {
        /// The bytes do not start with `IMST`: not a style file.
        case notAStyleFile
        /// The protobuf after the magic does not decode.
        case damaged(String)
        /// A layout this engine does not know: a later one, or none.
        case unsupportedFormatVersion(UInt32)
        /// It decodes, but leaves settings out, holds values out of their
        /// range, or values this engine cannot take (`problems`).
        case invalidValues
        /// The engine's copy of the schema is not in its resources.
        case schemaUnavailable(String)
        /// A file the style file carries could not be written to the
        /// app's caches, where the map reads it from.
        case assetNotStored(String)
        /// A file the engine ships (the day, the night) is not in its
        /// resources, or the resources could not be found.
        case resourceUnavailable(String)
    }

    public let reason: Reason
    /// The values the file may not hold, by path, for `invalidValues`.
    public let problems: [ImmersiveMapStyleFileProblem]

    init(reason: Reason, problems: [ImmersiveMapStyleFileProblem] = []) {
        self.reason = reason
        self.problems = problems
    }

    public var description: String {
        switch reason {
        case .notAStyleFile:
            return "not an .imstyle file: it does not start with IMST"
        case .damaged(let why):
            return "the .imstyle file is damaged: \(why)"
        case .unsupportedFormatVersion(let version):
            return "the .imstyle file is of format \(version), this engine reads \(StyleFileDecoder.formatVersion)"
        case .invalidValues:
            return (["the .imstyle file holds values this engine cannot take:"] + problems.map { "  \($0)" })
                .joined(separator: "\n")
        case .schemaUnavailable(let why):
            return "the engine's .imstyle schema could not be read: \(why)"
        case .assetNotStored(let why):
            return "a file the .imstyle file carries could not be written to the caches: \(why)"
        case .resourceUnavailable(let why):
            return "the engine's .imstyle file could not be read: \(why)"
        }
    }
}

extension StyleFileDecoder {
    /// The layout this engine reads, `StyleFile.format_version`.
    static var formatVersion: UInt32 {
        (try? StyleFileSchema.shared().formatVersion) ?? 1
    }
}

public extension ImmersiveMapSettings {
    /// The settings of a style file: the one way settings come to be. The
    /// modifiers change them from there.
    ///
    /// - Throws: `ImmersiveMapStyleFileError` for a file the engine ships
    ///   whose resource could not be read.
    init(styleFile: ImmersiveMapStyleFile) throws {
        self = try styleFile.settings()
    }
}
